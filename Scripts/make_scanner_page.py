"""Writes docs/scanners.md and docs/de/scanners.md, the lists of scanners in the user guide, from scanners.json.
Usage: python3 -I Scripts/make_scanner_page.py [--check]   --check only says whether the pages are up to date"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
# Dust removal needs an infrared picture. These drivers and models offer one, by their source code.
INFRARED_DRIVERS = {"nkscan", "dimage5400", "plenka"}
INFRARED = {"04a9:1901", "04a9:1908", "04a9:190d", "04a9:221e", "04a9:2229",  # CanoScan 8800F, 9000F, 9000F Mark II, 8400F, 8600F
            "07b3:0c04", "07b3:0c13", "07b3:0c3b", "07b3:130d",  # OpticFilm 7200i, 7500i, 7600i, 8200i
            "04b8:0128", "04b8:012a", "04b8:012c", "04b8:0151"}  # Perfection 4870, 4990, V700 and V750, V800 and V850
# Names that people use and SANE does not
ALSO = {"04b0:4000": ["Nikon Coolscan IV ED"], "04b0:4002": ["Nikon Super Coolscan 5000 ED"],
        "132b:0012": ["Minolta DiMAGE Scan Elite 5400 II"], "07b3:1825": ["Plustek OpticFilm 8200i (USB 07b3:1825)"]}
MAGAZINE = {"05e3:0142"}

TEXT = {
    "en": {
        "file": "docs/scanners.md", "title": "Which scanners work?",
        "about": "Film scanners and flatbeds that work with Stillworks on the Mac: Canon CanoScan, Epson Perfection, Nikon Coolscan, Minolta DiMAGE, Plustek OpticFilm, Reflecta and more.",
        "intro": """Stillworks brings its own scanner drivers. Most scanners need nothing else.

- **Tested:** somebody has scanned with this model and Stillworks.
- **Supported:** Stillworks has a driver for this model.

Yours is supported? [Tell us how it went](your-scanner.md), and it moves to Tested.

**Search this page** with Command-F. If you are not sure which model you have, look at the label below the scanner.""",
        "film": "Scanners for film", "head": "| Scanner | State | Dust removal | Good to know |",
        "level": {"tested": "**Tested**", "confirmed": "**Tested**", "expected": "Supported", "limited": "Supported"}, "yes": "yes", "no": "no",
        "epson": "Needs [Epson’s driver](#epsons-driver).", "v600": "Needs [Epson’s driver](#epsons-driver) to be installed. Film works without Rosetta.", "v550": "Needs [Epson’s driver](#epsons-driver), or Epson Scan 2.",
        "strip": "Scans all pictures of a strip.", "holder": "Connect it without the film holder: it measures its light first.",
        "magazine": "One slide at a time. The magazine does not move by itself.", "single": "Sees one picture at a time.",
        "epsontext": """## Epson’s driver

Some Epsons need a file or a program that only Epson may give away. Install the **ICA scanner driver** from Epson’s support page for your model, then plug the scanner in again.

- **Apple silicon:** the driver was made for Intel. macOS offers to install Rosetta for it. Apple ends Rosetta for such programs with macOS 28.
- **V600:** film goes through the open driver plenka, with dust removal and without Rosetta. Prints go through Epson’s driver.
- **V550:** Epson Scan 2 brings a newer driver that needs no Rosetta.""",
        "nottitle": "Not supported", "not": "Stillworks never starts these, to protect the scanner.",
        "reason": {"damage": "With its driver it can overheat and be damaged, SANE’s developers report.", "": "There is no free driver that works with it."},
        "wantedtitle": "Owners wanted", "wanted": """These could work, but only somebody who has one can find out. [Write to us](https://github.com/afternoonwork/stillworks/issues) if you want to help.

- **Plustek OpticFilm 135 and 135i**
- **PrimeFilm 1800 AFL:** an [open driver](https://github.com/Pr0fB0ff/primefilm-1800afl) exists. A mistake may damage the scanner.
- **Nikon scanners with FireWire or SCSI:** LS-4000, LS-8000, LS-9000 and older ones.""",
        "glasstitle": "Scanners for prints", "glass": "These have no light for film. Stillworks scans prints with them, one at a time.",
    },
    "de": {
        "file": "docs/de/scanners.md", "title": "Welche Scanner funktionieren?",
        "about": "Filmscanner und Flachbettscanner, die mit Stillworks am Mac funktionieren: Canon CanoScan, Epson Perfection, Nikon Coolscan, Minolta DiMAGE, Plustek OpticFilm, Reflecta und mehr.",
        "intro": """Stillworks bringt die Scannertreiber mit. Die meisten Scanner brauchen sonst nichts.

- **Getestet:** Jemand hat mit diesem Modell und Stillworks gescannt.
- **Unterstützt:** Stillworks hat einen Treiber für dieses Modell.

Deiner ist unterstützt? [Erzähl uns, wie es lief](your-scanner.md), dann rückt er zu „Getestet“ auf.

**Durchsuche diese Seite** mit Befehl-F. Wenn du dein Modell nicht genau kennst, hilft das Schild unter dem Scanner.""",
        "film": "Scanner für Film", "head": "| Scanner | Stand | Staub entfernen | Gut zu wissen |",
        "level": {"tested": "**Getestet**", "confirmed": "**Getestet**", "expected": "Unterstützt", "limited": "Unterstützt"}, "yes": "ja", "no": "nein",
        "epson": "Braucht [Epsons Treiber](#epsons-treiber).", "v600": "[Epsons Treiber](#epsons-treiber) muss installiert sein. Film geht ohne Rosetta.", "v550": "Braucht [Epsons Treiber](#epsons-treiber) oder Epson Scan 2.",
        "strip": "Scannt alle Bilder eines Streifens.", "holder": "Ohne Filmhalter anschließen: Er misst zuerst sein Licht.",
        "magazine": "Ein Dia nach dem anderen. Das Magazin bewegt sich nicht von selbst.", "single": "Erfasst immer nur ein Bild.",
        "epsontext": """## Epsons Treiber

Einige Epsons brauchen eine Datei oder ein Programm, das nur Epson weitergeben darf. Installiere den **ICA-Scannertreiber** von Epsons Support-Seite für dein Modell und schließ den Scanner dann neu an.

- **Apple-Chips:** Der Treiber ist für Intel gemacht. macOS bietet an, dafür Rosetta zu installieren. Mit macOS 28 beendet Apple Rosetta für solche Programme.
- **V600:** Film läuft über den offenen Treiber plenka, mit Staubentfernung und ohne Rosetta. Abzüge laufen über Epsons Treiber.
- **V550:** Epson Scan 2 bringt einen neueren Treiber mit, der kein Rosetta braucht.""",
        "nottitle": "Nicht unterstützt", "not": "Diese startet Stillworks nie, um den Scanner zu schützen.",
        "reason": {"damage": "Laut den Entwicklern von SANE kann er mit seinem Treiber überhitzen und beschädigt werden.", "": "Es gibt keinen freien Treiber für diesen Scanner."},
        "wantedtitle": "Besitzer gesucht", "wanted": """Diese könnten funktionieren, aber das kann nur jemand herausfinden, der einen hat. [Schreib uns](https://github.com/afternoonwork/stillworks/issues), wenn du helfen möchtest.

- **Plustek OpticFilm 135 und 135i**
- **PrimeFilm 1800 AFL:** Es gibt einen [offenen Treiber](https://github.com/Pr0fB0ff/primefilm-1800afl). Ein Fehler kann den Scanner beschädigen.
- **Nikon-Scanner mit FireWire oder SCSI:** LS-4000, LS-8000, LS-9000 und ältere.""",
        "glasstitle": "Scanner für Abzüge", "glass": "Diese haben kein Licht für Film. Stillworks scannt damit Abzüge, einen nach dem anderen.",
    },
}


def usb(s):
    return f"{s['vendor']:04x}:{s['product']:04x}"


def names(s):
    """The names people know first, and none whose words are all in another."""
    all = list(dict.fromkeys(ALSO.get(usb(s), []) + s["names"]))
    all = [n for n in all if not any(set(n.split()) < set(m.replace("Photo", " Photo").split()) for m in all if m != n)]
    return sorted(all, key=lambda n: not re.search("Perfection|Expression|Coolscan|DiMAGE|F-3200", n))


def split(name):
    maker = next((m for m in ("Hewlett-Packard", "Packard Bell", "Portable Peripheral Co., Ltd.") if name.startswith(m)), name.split()[0])
    return "UMAX" if maker == "Umax" else maker, name[len(maker):].strip()


def note(s, t):
    if usb(s) in ("04b8:013a", "04b8:013b"):
        return t["v600"] if usb(s) == "04b8:013a" else t["v550"]
    if s["driver"] == "imagecapture":
        return t["epson"]
    if s["driver"] == "nkscan":
        return t["strip"]
    if s["driver"] == "dimage5400":
        return t["holder"]
    if usb(s) in MAGAZINE:
        return t["magazine"]
    return t["single"] if s["driver"] in ("pieusb", "avision") or names(s)[0].startswith("Plustek OpticFilm") else ""


def page(scanners, t):
    works = sorted((s for s in scanners if s["level"] != "unsupported"), key=lambda s: [int(p) if p.isdigit() else p for p in re.split(r"(\d+)", names(s)[0].lower())])  # 1600 before 10000
    film = [s for s in works if s["film"]]
    out = f"---\ntitle: {t['title']}\ndescription: \"{t['about']}\"\n---\n\n# {t['title']}\n\n<!-- Made by Scripts/make_scanner_page.py. Do not edit. -->\n\n{t['intro']}\n\n## {t['film']}\n\n{t['head']}\n| --- | --- | --- | --- |\n"
    for s in sorted(film, key=lambda s: s["level"] not in ("tested", "confirmed")):
        dust = s["driver"] in INFRARED_DRIVERS or usb(s) in INFRARED
        out += f"| {', '.join(names(s))} | {t['level'][s['level']]} | {t['yes'] if dust else t['no']} | {note(s, t)} |\n"
    out += f"\n{t['epsontext']}\n\n## {t['nottitle']}\n\n{t['not']}\n\n"
    for s in (s for s in scanners if s["level"] == "unsupported" and s["film"]):
        out += f"- **{', '.join(names(s))}:** {t['reason'].get(s['reason'], t['reason'][''])}\n"
    out += f"\n## {t['wantedtitle']}\n\n{t['wanted']}\n\n## {t['glasstitle']}\n\n{t['glass']}\n"
    makers = {}
    for s in works:
        if not s["film"]:
            for n in names(s):
                maker, model = split(n)
                makers.setdefault(maker, set()).add(model)
    for maker in sorted(makers, key=str.lower):
        out += f"\n**{maker}:** {', '.join(sorted(makers[maker], key=str.lower))}\n"
    return out


scanners = json.loads((ROOT / "Sources/ScanKit/Resources/scanners.json").read_text())
old = False
for t in TEXT.values():
    file, text = ROOT / t["file"], page(scanners, t)
    if "--check" in sys.argv:
        old |= not file.exists() or file.read_text() != text
    else:
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text(text)
if old:
    sys.exit("The scanner pages are out of date. Run python3 -I Scripts/make_scanner_page.py")
