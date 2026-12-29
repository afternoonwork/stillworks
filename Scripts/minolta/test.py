# SPDX-License-Identifier: GPL-3.0-or-later
"""Runs our program against a pretend scanner that answers the driver's commands. Usage: stillworks-python -I test.py <folder with the program>"""

import importlib.util
import os
import struct
import sys
import tempfile
from pathlib import Path

folder = Path(sys.argv[1]).resolve()
home = tempfile.TemporaryDirectory()
os.environ["HOME"] = home.name
spec = importlib.util.spec_from_file_location("program", folder / "stillworks-minolta.py")
program = importlib.util.module_from_spec(spec)
spec.loader.exec_module(program)

import numpy as np
from dimage5400 import protocol as p
from dimage5400 import scanner as driver
from dimage5400.models import ELITE_5400, ELITE_5400_II
from dimage5400.process import applied_exposure, exposure_gain
from dimage5400.transport import ScannerError

driver.time.sleep = lambda _: None
BASE = np.array([0.15, 0.06, 0.03])  # clear colour negative film


class Pretend:
    """Film in slots 1 to 5, slot 6 is empty. Each slot has one bright mark, 10 mm from the left and 20 mm from the top."""

    def __init__(self, model, holder=True):
        self.model, self.loaded, self.slot, self.window, self.line = model, holder, 1, None, 0
        self.log, self.exposures, self.takes_holder, self.stop_at = [], [], True, None
        n = model.sensor_pixels
        self.white = np.linspace(50000, 62000, n)[:, None] * [1, 0.95, 0.9]
        self.dark = np.full((n, 3), 300.0)

    def close(self):
        self.log.append("close")

    def command(self, cdb, data_out=b"", data_in=0, **_):
        op, dtc = cdb[0], cdb[2] if len(cdb) > 2 else 0
        if op == p.OP_SET_WINDOW:
            u = lambda a, n: int.from_bytes(data_out[a : a + n], "big")
            assert len(data_out) == 72
            self.window = dict(dpi=u(10, 2), x=u(14, 4), y=u(18, 4), width=u(22, 4), length=u(26, 4), exposure=(u(59, 2), u(61, 2), u(63, 2)))
            assert max(self.window["exposure"]) <= self.model.exposure_ceiling
        elif op == p.OP_SCAN:
            self.line = 0
            if self.window["length"] > 1:
                assert self.loaded
                self.exposures.append(self.window["exposure"])
        elif op == p.OP_READ and dtc == p.DTC_FILM_HOLDER:
            if not self.loaded and self.takes_holder and "calibrated" in self.log:
                self.loaded = True
                return bytes([p.HOLDER_EMPTY, 0, 0, 0, 0, 0, 0, 0])
            return bytes([2, self.slot, 6] if self.loaded else [p.HOLDER_EMPTY, 0, 0]) + bytes(5)
        elif op == p.OP_SEND and dtc == p.DTC_FILM_HOLDER:
            assert self.loaded
            if data_out[1] == 0xFF:
                self.loaded, self.takes_holder = False, False
                self.log.append("out")
            else:
                self.slot = data_out[1]
        elif op == p.OP_READ and dtc in (p.DTC_WHITE_CALIB, p.DTC_DARK_CALIB):
            assert not self.loaded
            self.log.append("calibrated")
            one = (self.white if dtc == p.DTC_WHITE_CALIB else self.dark).astype("<u2").tobytes()
            return one * (data_in // len(one))
        elif op == p.OP_READ and dtc == p.DTC_IMAGE:
            return self.image(data_in)
        elif op == p.OP_READ and dtc == p.DTC_SCAN_INFO:
            return bytes.fromhex("00fc000100008556003252d0005800180002000000000000")
        return bytes(data_in)

    def image(self, count):
        w, m = self.window, self.model
        step = 5400 // w["dpi"]
        pixels = w["width"] // step
        if w["length"] <= 1:  # focus
            return np.random.default_rng(self.line).integers(1000, 20000, count // 2, dtype="<u2").tobytes()
        if self.stop_at is not None and len(self.exposures) == self.stop_at:
            program.stop.set()
        lines = count // (pixels * 12)
        at = w["x"] + np.arange(pixels) * step
        x = (m.sensor_pixels - 1 - at if m.mirrored else at) / program.UNIT
        y = (w["y"] + (self.line + np.arange(lines)) * step) / program.UNIT
        self.line += lines
        light = np.ones((lines, pixels, 3))
        if self.slot < 6:
            light *= BASE * 0.5
            light[y > 34] = BASE
            light[np.ix_(abs(y - 20) < 1, abs(x - 10) < 1)] = BASE * 0.9
        e = driver.Exposure(*w["exposure"])
        gain = np.array([exposure_gain(v, m) for v in applied_exposure(e, m).rgb])
        near = np.clip(at, 0, m.sensor_pixels - 1)
        signal = self.white[near] - self.dark[near]
        rgb = np.clip(self.dark[near] + signal * light * gain, 0, 65535)
        infrared = np.broadcast_to(self.dark[near] + signal * 0.8, rgb.shape)
        return np.stack([infrared, rgb], axis=1).astype("<u2").tobytes()


def call(scanner, *arguments):
    program.stop.clear()
    program.find_device = lambda: (None, scanner.model)
    driver.Transport.open = classmethod(lambda cls, reset=False: scanner)
    kept, sys.stderr = sys.stderr, open(Path(home.name) / "said", "w+")
    try:
        code = program.main(list(arguments))
        sys.stderr.seek(0)
        return code, sys.stderr.read().splitlines()
    finally:
        sys.stderr.close()
        sys.stderr = kept


def read(path):
    b = Path(path).read_bytes()
    tags = {t: v for t, _, _, v in struct.iter_unpack("<HHII", b[10 : 10 + 144])}
    assert len(b) == tags[273] + tags[279]
    return np.frombuffer(b, "<u2", offset=tags[273]).reshape(tags[257], tags[256], -1)


def close(a, b, within=0.01):
    assert np.allclose(np.array(a) / 57000, b, rtol=within, atol=1e-4), (np.array(a) / 57000, b)


def middle(picture, x, y, dpi):
    return picture[round(y * dpi / 25.4), round(x * dpi / 25.4)]


for model in (ELITE_5400_II, ELITE_5400):
    usb = ["--usb", f"{model.product_id:04x}"]
    out = Path(home.name) / model.name
    out.mkdir()
    # connecting with the holder in, but nothing measured yet: the holder comes out and the scanner measures itself
    s = Pretend(model)
    assert call(s, "info", *usb)[0] == 0 and s.log.count("out") == 1 and "calibrated" in s.log and s.log[-1] == "close"
    # no holder comes
    s = Pretend(model, holder=False)
    s.takes_holder = False
    clock = iter(range(0, 10**6, 5))
    real, driver.time.monotonic = driver.time.monotonic, lambda: next(clock)
    code, said = call(s, "scan", *usb, "--film", "negative", "--dpi", "675", "--output", str(out / "none.tif"))
    driver.time.monotonic = real
    assert code == 1 and said[-1].startswith("no-film:") and not (out / "none.tif").exists()
    # the preview; the scanner pulls the holder in when it is asked
    s = Pretend(model, holder=False)
    code, said = call(s, "scan", *usb, "--film", "negative", "--dpi", "675", "--output", str(out / "preview.tif"))
    assert code == 0 and said[-1] == "100.0%", said[-1]
    preview, step = read(out / "preview.tif"), model.max_lines / program.UNIT + 5
    assert set(s.exposures) == {(100, 100, 100)} and "out" not in s.log
    for n in range(5):
        close(middle(preview, 10, n * step + 20, 675), BASE * 0.9)
        close(middle(preview, 15, n * step + 20, 675), BASE * 0.5)
        assert not middle(preview, 12, n * step + step - 2.5, 675).any()
    close(middle(preview, 10, 5 * step + 20, 675), [1, 1, 1])
    # one picture of the third slot, with more light, the same values, and infrared
    area = [5, 2 * step + 10, 12, 18]
    more = ["--area", ",".join(f"{v:.3f}" for v in area), "--output", str(out / "a.tif"), "--infrared", str(out / "a-ir.tif")]
    code, said = call(s, "scan", *usb, "--film", "negative", "--dpi", "2700", *more)
    assert code == 0, said[-1]
    picture, infrared = read(out / "a.tif"), read(out / "a-ir.tif")
    assert picture.shape == (round(18 * 2700 / 25.4), round(12 * 2700 / 25.4), 3) and infrared.shape == (*picture.shape[:2], 1)
    assert s.slot == 3 and min(s.exposures[-1]) > 150, s.exposures[-1]
    close(middle(picture, 5, 10, 2700), BASE * 0.9)
    close(middle(picture, 9, 10, 2700), BASE * 0.5)
    close(infrared[5:-5, 5:-5], 0.8)
    mark = picture[..., 0] > 57000 * BASE[0] * 0.7
    edges = [np.where(mark.any(axis=1))[0][[0, -1]], np.where(mark.any(axis=0))[0][[0, -1]]]
    assert np.allclose(np.array(edges) / 2700 * 25.4, [[9, 11], [4, 6]], atol=0.03), edges
    # nothing is replaced
    assert call(s, "scan", *usb, "--film", "negative", "--dpi", "2700", *more)[1][-1].startswith("other: FileExistsError")
    # slides are bright, so they get the usual light
    call(s, "scan", *usb, "--film", "positive", "--dpi", "1350", "--area", "0,0,24,36", "--output", str(out / "slide.tif"))
    assert s.exposures[-1] == (100, 100, 100) and read(out / "slide.tif").shape == (1913, 1276, 3)
    # stopping: the pass is read to its end, the holder comes out, and the scanner measures itself again
    s = Pretend(model)
    s.stop_at = 2
    code, said = call(s, "scan", *usb, "--film", "negative", "--dpi", "675", "--output", str(out / "stopped.tif"))
    assert code == 1 and said[-1] == "cancelled: stopped" and not (out / "stopped.tif").exists()
    assert len(s.exposures) == 2 and s.log[0] == "out" and "calibrated" in s.log
    print(model.name, "passed")
