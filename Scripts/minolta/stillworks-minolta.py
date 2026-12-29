# SPDX-License-Identifier: GPL-3.0-or-later
"""Scans film with Minolta's DiMAGE Scan Elite 5400 and 5400 II for Stillworks, on top of the driver dimage5400.

stillworks-minolta.py info --usb 0012
stillworks-minolta.py scan --usb 0012 --film negative --dpi 2700 [--area x,y,width,height] --output FILE [--infrared FILE]

The slots of the film holder lie one below the other on one long film area, with a dark bar between them, so that Stillworks treats
the holder as it would on a flatbed. Without an area all slots are scanned: that preview also says how much light the film needs.
All values are linear light compared with no film, whatever the exposure was.
"""

import json
import signal
import struct
import sys
import threading
from dataclasses import replace
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np
import usb.core
from dimage5400.paths import data_dir
from dimage5400.process import correct
from dimage5400.protocol import OPTICAL_DPI
from dimage5400.scanner import SUPPORTED_DPI, Exposure, HolderRequired, Scanner, ScanStopped
from dimage5400.transport import ScannerError, find_device
from dimage5400.workflow import METER_TARGET, _exposure_for_gain

BAR = 5.0  # mm between two slots: more than Stillworks takes for a hole in one picture
SLOTS = 6  # of the strip holder; the slide holder has fewer
NO_FILM = 57000  # the value for light without film, which Stillworks expects when none is in view
LONGEST = 300  # exposure; the 5400 can do more, but some changed lamps fail there. The driver's own limit for the 5400 II is lower
UNIT = OPTICAL_DPI / 25.4  # the scanner's units in a mm

stop = threading.Event()


class Failure(Exception):
    """A word for Stillworks, and a sentence."""


def slot_step(scanner):
    return scanner.max_lines / UNIT + BAR


def strip_file():
    return data_dir() / "strip.json"


def info(scanner):
    print("resolutions", ",".join(map(str, SUPPORTED_DPI)))
    print(f"width {scanner.sensor_pixels / UNIT:.2f}")
    print(f"height {SLOTS * slot_step(scanner) - BAR:.2f}")


def span(start, length, most, grain):
    """The part of 0..<most that holds this one and that the scanner accepts: it starts at a multiple of 16 and has whole grains."""
    start = max(0, int(start)) // 16 * 16
    length = min(-(-int(length + 16) // grain) * grain, most // grain * grain)
    return min(start, (most - length) // 16 * 16), length


def light_for(scanner, seen):
    """One exposure for the whole strip, so that its thinnest film comes just below the brightest value."""
    white = scanner.calibration.white.max(axis=0)
    gains = METER_TARGET / np.maximum(np.max(seen, axis=0) * white, 1)
    return [max(100, min(LONGEST, _exposure_for_gain(float(g), scanner.model))) for g in gains]


def scan(scanner, film, dpi, area, output, infrared, say):
    whole = area is None
    pitch, scale, step = OPTICAL_DPI // dpi, dpi / 25.4, slot_step(scanner)
    x, y, width, height = area or (0, 0, scanner.sensor_pixels / UNIT, SLOTS * step - BAR)
    left, top, columns, rows = (round(v * scale) for v in (x, y, width, height))
    if columns < 1 or rows < 1 or columns * rows * 6 > 2**32 - 4096:
        raise Failure("other", "this size cannot be scanned")

    if whole:
        strip_file().unlink(missing_ok=True)
    if not scanner.holder().loaded:
        scanner.wait_for_holder(timeout_s=60, progress=lambda *_: say(0), cancel=stop)
    slots = min(scanner.holder().frames, SLOTS)
    slot_height = scanner.max_lines / UNIT
    wanted = [n for n in range(slots) if n * step < y + height and n * step + slot_height > y]
    if not wanted:
        raise Failure("other", "there is no picture at this place")

    exposure = Exposure()
    if not whole and film != "positive" and strip_file().is_file():
        exposure = Exposure(*json.loads(strip_file().read_text()))

    colour = np.zeros((rows, columns, 3), "<u2")
    dark = np.zeros((rows, columns), "<u2") if infrared else None
    seen = []
    for i, n in enumerate(wanted):
        def part(share, _="", start=0.0, end=1.0):
            say((i + start + (end - start) * share) / len(wanted))

        if stop.is_set():
            raise ScanStopped
        from_y = max(0, y - n * step) * UNIT
        to_y = min(scanner.max_lines, (y + height - n * step) * UNIT)
        wy, length = span(from_y, to_y - from_y, scanner.max_lines, 16 * pitch)
        # the 5400 reads from right to left
        from_x = scanner.sensor_pixels - (x + width) * UNIT if scanner.model.mirrored else x * UNIT
        wx, across = span(from_x, width * UNIT, scanner.sensor_pixels, 16 * pitch)

        scanner.select_frame(n + 1)
        focus = None
        if not whole:  # a preview need not be sharp
            focus, _ = scanner.autofocus(x=wx + across // 2, y=wy + length // 2, exposure=exposure, cancel=stop,
                                         progress=lambda f, m="": part(f, end=0.2))
        window = scanner.frame_window(dpi, x=wx, y=wy, width=across, length=length, exposure=exposure)
        raw = scanner.scan(window, focus=focus, cancel=stop, progress=lambda f, m="": part(f, start=0.0 if whole else 0.2))

        # where the window lies in the picture
        at_x = scanner.sensor_pixels - window.x - window.width if scanner.model.mirrored else window.x
        at_x, at_y = round(at_x / pitch) - left, round(window.y / pitch + n * step * scale) - top
        a, b = max(0, -at_x), min(window.pixels, columns - at_x)
        for first in range(0, window.lines, 256):  # in pieces: whole pictures would need several GB
            piece = replace(raw, rgb=raw.rgb[first : first + 256], ir=raw.ir[first : first + 256])
            rgb, ir = correct(piece, scanner.calibration)
            if scanner.model.mirrored:
                rgb, ir = rgb[:, ::-1], ir[:, ::-1]
            if whole:
                inner = rgb[:, window.pixels // 20 : -window.pixels // 20]
                inner = inner[np.median(inner[..., 1], axis=1) < 0.85]  # rows with film
                if len(inner):
                    seen.append(np.percentile(inner.reshape(-1, 3), 99.5, axis=0))
            c, d = max(0, -(at_y + first)), min(len(rgb), rows - at_y - first)
            if a < b and c < d:
                to = slice(at_y + first + c, at_y + first + d), slice(at_x + a, at_x + b)
                colour[to] = values(rgb[c:d, a:b])
                if infrared:
                    dark[to] = values(ir[c:d, a:b])
    if whole and seen:
        strip_file().write_text(json.dumps(light_for(scanner, seen)))
    # the infrared picture first: a colour picture that is there is complete
    if infrared:
        write_tiff(infrared, dark, dpi)
    write_tiff(output, colour, dpi)


def values(light):
    return np.clip(np.rint(light * NO_FILM), 0, 65535).astype("<u2")


def write_tiff(path, picture, dpi):
    """An uncompressed TIFF with 16 bits, one block for the whole picture."""
    height, width = picture.shape[:2]
    channels = picture.size // (width * height)
    extra = 8 + 2 + 12 * 12 + 4  # behind the directory: the bits of each channel, then the resolution
    data = extra + 16
    entries = [
        (256, 4, 1, width), (257, 4, 1, height), (258, 3, channels, 16 if channels == 1 else extra), (259, 3, 1, 1),
        (262, 3, 1, 1 if channels == 1 else 2), (273, 4, 1, data), (277, 3, 1, channels), (278, 4, 1, height),
        (279, 4, 1, picture.nbytes), (282, 5, 1, extra + 8), (283, 5, 1, extra + 8), (296, 3, 1, 2),
    ]
    with open(path, "xb") as f:
        f.write(b"II*\0" + struct.pack("<IH", 8, len(entries)))
        for e in entries:
            f.write(struct.pack("<HHII", *e))
        f.write(struct.pack("<I4H2I", 0, 16, 16, 16, 0, dpi, 1))
        f.write(memoryview(picture).cast("B"))


def ready(scanner):
    """Without a measurement of its light the scanner cannot be used. That needs the holder out, so it is pushed out."""
    if scanner.calibration is None:
        scanner.recover_after_stop()


def run(arguments):
    command, options = arguments[0], dict(zip(arguments[1::2], arguments[2::2], strict=True))
    found = find_device()
    if found is None or found[1].product_id != int(options["--usb"], 16):
        raise Failure("not-found", "no such scanner")
    data_dir().mkdir(parents=True, exist_ok=True)
    last = None

    def say(share):
        nonlocal last
        now = f"{100 * share:.1f}%"
        if now != last:
            print(now, file=sys.stderr, flush=True)
        last = now

    with Scanner.open() as scanner:
        ready(scanner)
        if command == "info":
            return info(scanner)
        area = tuple(map(float, options["--area"].split(","))) if "--area" in options else None
        try:
            scan(scanner, options["--film"], int(options["--dpi"]), area, options["--output"], options.get("--infrared"), say)
        except ScanStopped:
            scanner.recover_after_stop()  # the driver's way: only then does the scanner take the holder again
            raise


def main(arguments):
    # only a scan can be stopped; it looks at the flag itself
    signal.signal(signal.SIGINT, (lambda *_: stop.set()) if arguments[:1] == ["scan"] else signal.SIG_IGN)
    try:
        run(arguments)
        return 0
    except Failure as e:
        word, text = e.args
    except InterruptedError:
        word, text = "cancelled", "stopped"
    except HolderRequired as e:
        word, text = "no-film", e
    except ScannerError as e:
        word, text = "other", e
    except usb.core.USBError as e:
        word, text = "busy" if e.errno in (13, 16) else "connection", e
    except Exception as e:
        word, text = "other", f"{type(e).__name__}: {e}"
    print(f"{word}: {' '.join(str(text).split())}", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
