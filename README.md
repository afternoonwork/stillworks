# Stillworks

A Mac app that brings old film scanners back to work: it finds the scanner, scans 35mm, medium format and sheet film, and turns negatives into finished pictures. It also scans prints from the glass, with scanners that have no light for film too.

**State:** in development, nothing to download yet. The app runs from the preview to finished pictures and was used with one real scanner. What is tested and what is not: `docs/status.md`. Our targets for speed, usability and compliance: `docs/quality.md`.

## Build

Needs macOS 14 or newer and Apple's command line tools. Xcode is not needed.

```
Scripts/build_sane.sh      # once: builds the scanner drivers for Intel and Apple silicon
Scripts/build_plenka.sh    # once: builds the film driver for the Epson V600
Scripts/build_nikon.sh     # once: builds the driver for Nikon's film scanners
Scripts/build_minolta.sh   # once: fetches the driver for the Minolta Elite 5400 and 5400 II, and a small Python for it
swift test -c release -Xswiftc -enable-testing      # no scanner needed, uses SANE's pretend scanner
Scripts/build_app.sh       # dist/Stillworks.app for both processors
```

## Languages

English and German. The translations are in [`Localization`](Localization/README.md).

## Which scanners

The list is `Sources/ScanKit/Resources/scanners.json`, made from the data of SANE by `Scripts/make_scanner_list.py`. "tested" and "confirmed" come only from `Scripts/confirmed.json`, never from a guess. Tested so far: Canon CanoScan 8800F.

These Epsons are not in SANE: Perfection 2480, 2580, 3170, 3490, 3590, 4180, 4490, V100, V200, V300, V330, V350, V370, V500, V550, V600 and the film scanner F-3200. Stillworks uses them through Epson's own ICA scanner driver for macOS, which must be installed. Without dust removal, because that driver offers no infrared picture. Not tried with a real scanner yet.

The V600 scans film through the open program [plenka](https://github.com/mathgl67/plenka) instead, with dust removal and on Apple silicon without Rosetta. Epson's driver must still be installed, because plenka needs a file from it that we may not give away. Prints on the V600 go through Epson's driver. plenka's author calls the V600 experimental; Stillworks has not been tried with one.

Nikon's LS-40 (Coolscan IV), LS-50 (Coolscan V) and LS-5000 scan through the open library [nkscan](https://github.com/activexray/nkscan), with all pictures of a strip and dust removal. SANE's driver takes over for the LS-40 and LS-50 if that fails. nkscan's authors have used it with these scanners; Stillworks has not been tried with one.

The Minolta DiMAGE Scan Elite 5400 and 5400 II scan through the open driver [dimage5400](https://github.com/verysimples/dimage5400), with all pictures of the holder and dust removal. Switch the scanner on and connect it without the film holder: it measures its light first. SANE's driver takes over for the older 5400 if that fails. The driver's author has used it with one of each; Stillworks has not been tried with either.

Slide scanners from Pacific Image and Reflecta share USB numbers: PowerSlide 3650 and 5000 are the DigitDia 4000 and 6000. Stillworks scans one slide at a time and does not move the magazine. Not tried with a real scanner yet.

Epson's ICA driver 5.8.23 is made for Intel processors. A Mac with Apple silicon needs Rosetta for it, and Apple ends Rosetta for such programs with macOS 28. Only the V550 has a newer driver from Epson for both processors: it comes with Epson Scan 2.

## Rights

The code of Stillworks can be read here, but it has no open licence yet: all rights reserved. Please do not send code for now; reports are welcome.

This does not cover SANE. The scanner drivers are SANE, at one fixed state of its main version after 1.4.0 (2026-12-27), under the GNU General Public License version 2 (some parts also allow later versions), run as a separate program. `Scripts/build_sane.sh` fetches their complete source and builds it. `Scripts/8800f-infrared.patch` and `Scripts/epson2-infrared.patch` are our only changes to them and are under the same licence.

It does not cover plenka 0.5.0 either, which is under the GNU Lesser General Public License 2.1 or later and also runs as a separate program. `Scripts/build_plenka.sh` builds it from its source with one change of ours, `Scripts/plenka-cancel.patch`. The app carries the licences, the script and the change.

Nor does it cover nkscan 0.24.1, under the MIT License or the Apache License 2.0. Our program in `Scripts/nikon` uses it and is under the same licences. `Scripts/build_nikon.sh` builds both, and `Scripts/nkscan-without-nikon.patch` takes out data that belong to Nikon. The app carries the licences of all parts.

Nor does it cover dimage5400, which is under the GNU General Public License 3 or later and runs as a separate program. Our program in `Scripts/minolta` uses it and is under the same licence. `Scripts/build_minolta.sh` puts both together with Python, numpy, pyusb and libusb. The app carries the source and the licences of all parts.
