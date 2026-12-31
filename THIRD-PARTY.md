# Parts by others

Stillworks is under the GNU General Public License 3 or later, see [LICENSE](LICENSE). It starts the scanner drivers as separate programs and never links them. Each part keeps its own licence. The licence texts are inside the app, under **Help › Licences**.

| Part | Version | Licence | What it does |
| --- | --- | --- | --- |
| [SANE](http://www.sane-project.org) | main version of 2026-12-27, `fb4f3693` | GPL 2, some drivers GPL 2 or later, some with an exception for linking | drives most scanners |
| [plenka](https://github.com/mathgl67/plenka) | 0.5.0 | LGPL 2.1 or later | film with the Epson V600 |
| [nkscan](https://github.com/activexray/nkscan) | 0.24.1 | MIT or Apache 2.0 | Nikon LS-40, LS-50 and LS-5000 |
| [dimage5400](https://github.com/verysimples/dimage5400) by verysimples | 0.1.1 | GPL 3 or later | the model for our Minolta driver in `Scripts/film/src/minolta.rs` |
| [libusb](https://libusb.info) | 1.0.30 | LGPL 2.1 or later | USB, inside SANE's program |
| [Independent JPEG Group's library](https://www.ijg.org) | 10 | IJG licence | inside SANE's program |

plenka and our program for film scanners also contain Rust libraries. Their names and licences are in `Parts of plenka.txt` and `Parts of stillworks-film.txt` inside the app.

This software is based in part on the work of the Independent JPEG Group.

## Our changes

Each change has the licence of the part it changes.

- `Scripts/8800f-infrared.patch`: SANE, infrared for the CanoScan 8800F.
- `Scripts/epson2-infrared.patch`: SANE, infrared for large Epsons.
- `Scripts/pixma-no-light.patch`: SANE, says when a Canon scanner sees no light for film.
- `Scripts/plenka-cancel.patch`: plenka, stops a scan properly.
- `Scripts/nkscan-without-nikon.patch`: nkscan, takes out data that belong to Nikon.

## Source code

Each release has an archive with the complete source of the drivers, beside the app. `Scripts/build_sane.sh`, `build_plenka.sh` and `build_film.sh` build them.

## Not included

Epson's own scanner driver for macOS. Some Epsons need it, and it must be installed from Epson.
