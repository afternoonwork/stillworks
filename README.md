# Stillworks

A Mac app that brings old film scanners back to work: it finds the scanner, scans 35mm, medium format and sheet film, and turns negatives into finished pictures. It also scans prints from the glass, with scanners that have no light for film too.

**State:** in development, nothing to download yet. The app runs from the preview to finished pictures and was used with one real scanner. What is tested and what is not: `docs/status.md`. Our targets for speed, usability and compliance: `docs/quality.md`.

## Build

Needs macOS 14 or newer and Apple's command line tools. Xcode is not needed.

```
Scripts/build_sane.sh      # once: builds the scanner drivers for Intel and Apple silicon
swift test -c release -Xswiftc -enable-testing      # no scanner needed, uses SANE's pretend scanner
Scripts/build_app.sh       # dist/Stillworks.app for both processors
```

## Languages

English and German. The translations are in [`Localization`](Localization/README.md).

## Which scanners

The list is `Sources/ScanKit/Resources/scanners.json`, made from the data of SANE 1.4.0 by `Scripts/make_scanner_list.py`. "tested" and "confirmed" come only from `Scripts/confirmed.json`, never from a guess. Tested so far: Canon CanoScan 8800F.

The Epson Perfection V500, V550 and V600 are not in SANE. Stillworks uses them through Epson's own ICA scanner driver for macOS, which must be installed. Film in 16 bits, without dust removal, because that driver offers no infrared picture. Not tried with a real scanner yet.

## Rights

The code of Stillworks can be read here, but it has no open licence yet: all rights reserved. Please do not send code for now; reports are welcome.

This does not cover SANE. The scanner drivers are SANE 1.4.0, under the GNU General Public License version 2 (some parts also allow later versions), run as a separate program. `Scripts/build_sane.sh` fetches their complete source and builds it. `Scripts/8800f-infrared.patch` and `Scripts/epson2-infrared.patch` are our only changes to them and are under the same licence.
