# Stillworks

Film scanning app for the Mac, for people with old scanners. The maintainer owns a CanoScan 8800F and no other scanner: everything else can only be checked by volunteers.

- `ScanKit` drives scanners, `FilmKit` works on pictures, the app (to come) shows them. FilmKit knows no scanner.
- No outside Swift libraries. SANE stays a separate program, never linked, and no code or text is copied from it (GPL).
- Never start a scanner that `scanners.json` calls unsupported. Never call a scanner tested without a real test.
- Nothing measured on the 8800F may be a fixed number in the code.
- Raw scans are never changed or overwritten.
- Never use `scanimage -L`: it starts all drivers. `-d <driver>` starts only one.
- Texts are plain and short; English and German.
- `swift test -c release -Xswiftc -enable-testing` before each commit. Work on branches with draft pull requests, never push to `main`.
- This repository is public: no names, mail addresses, serial numbers or real scans. Scans stay in `scans/`, which git ignores.
- Why things are as they are: `docs/decisions.md`. Where the project stands: `docs/status.md`.
