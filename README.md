# Stillworks

A Mac app that brings old film scanners back to work: it finds the scanner, scans 35mm and medium format film, and turns negatives into finished pictures.

**State:** in development, nothing to download yet. The scanner layer exists, the app itself does not.

## Build

Needs macOS 14 or newer and Apple's command line tools. Xcode is not needed.

```
Scripts/build_sane.sh      # once: builds the scanner drivers for Intel and Apple silicon
swift build
swift test                 # no scanner needed, uses SANE's pretend scanner
.build/debug/stillworks-cli abilities
```

## Which scanners

The list is `Sources/ScanKit/Resources/scanners.json`, made from the data of SANE 1.4.0 by `Scripts/make_scanner_list.py`. "tested" and "confirmed" come only from `Scripts/confirmed.json`, never from a guess. Tested so far: Canon CanoScan 8800F.

Not supported, although common: Epson Perfection V500, V550 and V600.

## Rights

The code of Stillworks can be read here, but it has no open licence yet: all rights reserved. Please do not send code for now; reports are welcome.

This does not cover SANE. The scanner drivers are SANE 1.4.0, under the GNU General Public License version 2 (some parts also allow later versions), run as a separate program. `Scripts/build_sane.sh` fetches their complete source and builds it. `Scripts/8800f-infrared.patch` is our only change to them and is under the same licence.
