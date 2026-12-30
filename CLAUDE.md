# Stillworks

Film scanning app for the Mac, for people with old scanners. The maintainer owns a CanoScan 8800F and no other scanner: everything else can only be checked by volunteers.

- `ScanKit` drives scanners, `FilmKit` works on pictures, `RollKit` holds the roll, `Stillworks` is the window. FilmKit knows no scanner.
- Free and open: GPL 3 or later. Code by others is welcome if its licence fits; name it in `THIRD-PARTY.md`.
- The scanner drivers stay separate programs and are never linked: parts of SANE allow only GPL 2.
- Never start a scanner that `scanners.json` calls unsupported. Never call a scanner tested without a real test.
- In public a scanner is "Tested" (somebody scanned with it) or "Supported" (there is a driver). Never "untested".
- Nothing measured on the 8800F may be a fixed number in the code.
- Raw scans are never changed or overwritten.
- Never use `scanimage -L`: it starts all drivers. `-d <driver>` starts only one.
- Texts are plain and short. The app is in English and German, the user guide in English only.
- `swift test -c release -Xswiftc -enable-testing` before each commit. Work on branches with draft pull requests, never push to `main`.
- This repository is public: no names, mail addresses or serial numbers, no raw scans, no pictures that show people. Scans stay in `scans/`, which git ignores.
- Why things are as they are: `docs/dev/decisions.md`. Known limits and how to make a release: `docs/dev/status.md`. The rest of `docs/` is the user guide.
