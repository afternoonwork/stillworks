"""Turns SANE's own scanner data into the list Stillworks shows and trusts.
Usage: python3 -I Scripts/make_scanner_list.py <unpacked sane-backends folder>
Only USB scanners with a known USB number. Nothing here is guessed: what SANE does not call working is 'unsupported'.
Only facts are taken over. SANE's comments are read, but not copied: they are text under the GPL."""
import json
import re
import sys
from pathlib import Path

DRIVERS = ["pixma", "genesys", "epson2", "epson", "plustek", "avision", "coolscan3", "coolscan2", "pieusb", "hp5590", "gt68xx", "xerox_mfp", "hp3900", "niash", "hp", "mustek_usb", "umax1220u", "rts8891", "sm3840", "sm3600", "epsonds"]  # best one first
# Epson flatbeds with a film light and the film scanner F-3200: SANE cannot drive them, Epson's own driver for macOS lists them with a film light. Never tried, so 'limited'
MAKER = {(0x04B8, p) for p in (0x0116, 0x0118, 0x0119, 0x0121, 0x0122, 0x012D, 0x012E, 0x012F, 0x0130, 0x0131, 0x013A, 0x013B, 0x0142, 0x014A, 0x080A)}
PLENKA = (0x04B8, 0x013A)  # V600: its film goes through the open program plenka, see Plenka.swift
NIKON = {(0x04B0, p) for p in (0x4000, 0x4001, 0x4002)}  # LS-40, LS-50, LS-5000: our program on the open library nkscan, see FilmProgram.swift. SANE's driver stays as the second choice for the first two
DIMAGE = {(0x0686, 0x400E), (0x132B, 0x0012)}  # Minolta Elite 5400 and 5400 II, our program after the open driver dimage5400, see FilmProgram.swift
NOT_OPENED = {"PowerSlide 4000", "CrystalScan 7250"}  # pieusb opens only models whose own number is in its settings, and these are missing there
LEVEL = {"complete": "expected", "good": "expected", "basic": "limited", "minimal": "limited"}
GLASS = re.compile(r"DS-16\d\d|EW-052|ET-|L3150|XP-2")  # the scanners of epsonds with a glass; all its others only feed sheets, which Stillworks cannot use
ORDER = ["tested", "confirmed", "expected", "limited", "unsupported"]
FILM = re.compile(r"transparen|\btpu\b|\btpa\b|\btma\b|slides?\b|negatives?\b|infrared", re.I)
NO_FILM = re.compile(r"(uta|tpu|tpa|tma|transparen\w*|film|slides?)[^.;]*not (yet )?support", re.I)
FILM_NAMES = re.compile(r"opticfilm|coolscan|^ls[ -]|dimage scan|crystalscan|proscan|primefilm|digitdia|powerslide|elite 5400|perfection .*photo\b|perfection (v[1-8]\d\d|4870|4990|4490|3200|2450|2400|1650|1660)|gt-x[79]|expression 1", re.I)


def read(folder):
    for file in sorted(folder.glob("*.desc")):
        kind = maker = entry = None
        for line in file.read_text(errors="replace").splitlines():
            m = re.match(r"\s*:(\w+)\s*(.*)", line)
            if not m:
                continue
            key, rest = m[1], m[2]
            texts = re.findall(r'"([^"]*)"', rest)
            value = texts[0] if texts else rest.split(";")[0].strip(" :")
            if key == "devicetype":
                kind = value
            elif key == "mfg":
                if entry:
                    yield entry
                maker, entry = value, None
            elif key == "model":
                if entry:
                    yield entry
                entry = {"driver": file.stem, "kind": kind, "maker": maker, "model": value, "status": "", "usb": [], "note": "", "interface": ""}
            elif entry and key in ("status", "interface"):
                entry[key] = value
            elif entry and key == "usbid":
                entry["usb"] = re.findall(r"0x[0-9a-fA-F]{4}", rest)  # one entry has no quotes
            elif entry and key == "comment":
                entry["note"] = re.sub(r"<br>", " ", " ".join(texts))
        if entry:
            yield entry


def usable(e):
    return e["driver"] in DRIVERS and (e["driver"] != "epsonds" or bool(GLASS.search(e["model"])))


def clean(e):
    name = e["model"]
    for maker in (e["maker"], "Reflecta"):
        name = re.sub(rf"^{re.escape(maker)}\s+", "", name, flags=re.I)
    return re.sub(r"\bPHOTO\b", "Photo", name).replace("Coolspan", "Coolscan")


def main(source):
    all_entries = []
    for e in read(source / "doc/descriptions"):
        if e["kind"] == "scanner" and "USB" in e["interface"] and len(e["usb"]) == 2 and all(re.fullmatch(r"0x[0-9a-fA-F]{4}", u) for u in e["usb"]):
            all_entries.append(e)
    by_usb = {}
    for e in all_entries:
        by_usb.setdefault(tuple(int(u, 16) for u in e["usb"]), []).append(e)
    confirmed = json.loads((Path(__file__).parent / "confirmed.json").read_text())
    out = []
    for (vendor, product), entries in sorted(by_usb.items()):
        def rank(e):
            level = LEVEL.get(e["status"], "unsupported") if usable(e) else "unsupported"
            return ORDER.index(level), DRIVERS.index(e["driver"]) if e["driver"] in DRIVERS else 99
        best = min(entries, key=rank)
        level = ORDER[rank(best)[0]]
        same = [e for e in entries if rank(e)[0] == rank(best)[0]]
        if best["driver"] == "pieusb" and level != "unsupported":  # one USB number for scanners that differ: name them all, with the weakest level
            same = sorted((e for e in entries if e["driver"] == "pieusb" and e["status"] in LEVEL and clean(e) not in NOT_OPENED), key=rank)  # the app shows the first name
            level = ORDER[max(rank(e)[0] for e in same)]
        names = list(dict.fromkeys(f"{e['maker']} {clean(e)}" for e in same))
        text = " ".join(e["note"] for e in same)
        reason = ""
        if level == "unsupported":
            if any("damage" in e["note"].lower() for e in entries):
                reason = "damage"
            elif not usable(best) and best["status"] in LEVEL:
                reason = "noDriver"
            else:
                reason = "untested" if any(e["status"] == "untested" for e in entries) else "unsupported"
        film = bool((FILM.search(text) and not NO_FILM.search(text)) or any(FILM_NAMES.search(clean(e)) for e in same))
        item = {"vendor": vendor, "product": product, "names": names, "driver": best["driver"] if level != "unsupported" else "", "level": level,
                "reason": reason, "film": film}
        if (vendor, product) in MAKER:
            item.update(driver="plenka" if (vendor, product) == PLENKA else "imagecapture", level="limited", reason="", film=True)
        if (vendor, product) in NIKON:
            item.update(driver="nkscan", level="limited", reason="", film=True)
        if (vendor, product) in DIMAGE:
            item.update(driver="dimage5400", level="limited", reason="", film=True)
        seen = confirmed.get(f"{vendor:04x}:{product:04x}")
        if seen:
            assert item["level"] != "unsupported", f"{names} is confirmed, but SANE does not support it"
            item.update(seen)
        out.append(item)
    target = Path(__file__).parent.parent / "Sources/ScanKit/Resources/scanners.json"
    target.write_text("[\n" + ",\n".join(json.dumps(i, ensure_ascii=False) for i in out) + "\n]\n")
    for level in ORDER:
        some = [i for i in out if i["level"] == level]
        print(f"{level:12} {len(some):5}   with film {sum(i['film'] for i in some)}")


main(Path(sys.argv[1]))
