# SPDX-License-Identifier: GPL-3.0-or-later
"""dimage5400 asks a module of this name for libusb. Ours lies beside Python."""

import sys
from pathlib import Path

import usb.backend.libusb1


def get_libusb1_backend():
    return usb.backend.libusb1.get_backend(find_library=lambda _: str(Path(sys.prefix) / "lib/libusb-1.0.dylib"))
