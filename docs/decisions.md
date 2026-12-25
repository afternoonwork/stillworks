# Decisions

- **2026-12-26, name, scope and money.** Stillworks; Mac only; film only; only scanners SANE supports; free with donations first, charging later must stay possible. Therefore all rights reserved until the first public version.
- **2026-12-26, public repository.** So that the tests on GitHub's Apple silicon Macs cost nothing.
- **2026-12-26, one driver at a time.** All film drivers are built into one `scanimage`. `-d <driver>` opens the first scanner of that driver and starts no other one. Known limit: of two scanners with the same driver only the first is found.
- **2026-12-26, one patched SANE build.** The infrared change touches only the 8800F's line in the pixma driver.
- **2026-12-26, scanners are asked for raw light:** no colour correction, no brightness curve, positive film, highest depth. The words for this come from the drivers' source code and are tested only for pixma. `straight` says whether the driver is known to deliver light without a curve.
- **2026-12-26, the area is what arrived, not what was asked.** The 8800F's driver promises 297 mm of film and lights 250.6 mm.
- **2026-12-26, leftovers of a crash.** `scanimage` goes on when its parent dies and blocks the scanner. The lock file holds its number, the next scan ends it with one signal and waits. A second signal cuts a scan off hard; the 8800F then answers with I/O errors until it is switched off and on (a USB reset does not help). A closed pipe counts as a signal too, so its messages go into a file.
