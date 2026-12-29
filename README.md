<p align="center"><img src="docs/images/icon.png" width="112" alt=""></p>
<h1 align="center">Stillworks</h1>
<p align="center">A free Mac app that brings old film scanners back to work.</p>
<p align="center">
<a href="https://github.com/afternoonwork/stillworks/releases/latest"><b>Download</b></a> ·
<a href="https://afternoonwork.github.io/stillworks/">User guide</a> ·
<a href="https://afternoonwork.github.io/stillworks/scanners">Scanners</a> ·
<a href="https://afternoonwork.github.io/stillworks/de/">Deutsch</a>
</p>

![Stillworks with a scanned colour negative: a village by a lake](docs/images/en/picture.jpg)

Many good film scanners stopped working because their maker stopped updating the software. Stillworks brings its own drivers, finds the pictures on your film and turns negatives into finished pictures.

- **35mm, medium format, sheet film, slides and prints.** Colour and black and white.
- **Colours without film profiles.** They come from the clear film between your pictures.
- **Removes dust and scratches** with infrared light, if the scanner has it.
- **Raw scans are never changed.** Export JPEG, 16-bit TIFF, or the raw scan for other film apps.
- **Private and free.** No account, no tracking, no trial. The app never uses the internet.
- English and German. macOS 14 or newer, Intel and Apple silicon.

| ![Preview: every picture has its frame](docs/images/en/preview.jpg) | ![Dust removal: before and after](docs/images/dust.jpg) |
| --- | --- |
| Preview: every picture has its frame | Dust removal: before and after |

## Scanners

Canon CanoScan, Epson Perfection and Expression, Nikon Coolscan, Minolta DiMAGE Scan, Plustek OpticFilm, Reflecta and others: **[the full list](https://afternoonwork.github.io/stillworks/scanners)**.

- **Tested:** somebody has scanned with this model and Stillworks. So far: Canon CanoScan 8800F.
- **Supported:** Stillworks has a driver for this model.

Yours is supported? [Tell us how it went](https://github.com/afternoonwork/stillworks/issues/new?template=scanner.yml), and it moves to Tested.

## Install

1. Download the `.dmg` from the [latest release](https://github.com/afternoonwork/stillworks/releases/latest), open it and drag Stillworks to Applications.
2. Open Stillworks. macOS stops it, because it has no paid signature from Apple. Click **Done**.
3. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. You need to do this once for each version.

Then: [your first roll, step by step](https://afternoonwork.github.io/stillworks/first-roll).

## Build it yourself

You need Apple's command line tools and, for SANE, `brew install autoconf automake libtool autoconf-archive`.

```
Scripts/build_sane.sh && Scripts/build_plenka.sh && Scripts/build_film.sh    # the drivers, once
Scripts/build_app.sh                                                         # dist/Stillworks.app
```

More in [CONTRIBUTING.md](CONTRIBUTING.md). Why things are as they are: [docs/dev](docs/dev/decisions.md).

## Licence and thanks

Stillworks is free software under the [GNU General Public License 3 or later](LICENSE).

It stands on the work of others: [SANE](http://www.sane-project.org) drives most scanners, [plenka](https://github.com/mathgl67/plenka) the film side of the Epson V600, [nkscan](https://github.com/activexray/nkscan) the Nikon Coolscans, and our Minolta driver follows [dimage5400](https://github.com/verysimples/dimage5400). Versions and licences: [THIRD-PARTY.md](THIRD-PARTY.md).
