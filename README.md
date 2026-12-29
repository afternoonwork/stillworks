<p align="center"><img src="docs/images/icon.png" width="112" alt=""></p>
<h1 align="center">Stillworks</h1>
<p align="center">A free Mac app that gets old film scanners working again.</p>
<p align="center">
<a href="https://github.com/afternoonwork/stillworks/releases/latest"><b>Download</b></a> ·
<a href="https://afternoonwork.github.io/stillworks/">User guide</a> ·
<a href="https://afternoonwork.github.io/stillworks/scanners">Scanners</a>
</p>

![Stillworks with a scanned colour negative: a village by a lake](docs/images/en/picture.jpg)

Many good film scanners stopped working because their maker stopped updating the software. Stillworks comes with its own drivers, so you can use them again. It finds the pictures on your film and turns negatives into finished pictures.

It scans 35mm, medium format, sheet film, slides and prints, in colour and in black and white. You don’t need film profiles, because Stillworks works out the colours from the clear film between your pictures. If your scanner has infrared light, it can remove dust and scratches as well.

Raw scans are never changed. You can export JPEG, 16-bit TIFF, or the raw scan for other film apps.

Stillworks is free, with no account and no tracking, and it never uses the internet. It runs on macOS 14 or newer, on Intel and Apple silicon, in English and German.

| ![Preview: every picture has its frame](docs/images/en/preview.jpg) | ![Dust removal: before and after](docs/images/dust.jpg) |
| --- | --- |
| Preview: every picture has its frame | Dust removal: before and after |

## Scanners

Stillworks has drivers for scanners from the Canon CanoScan, Epson Perfection and Expression, Nikon Coolscan, Minolta DiMAGE Scan, Plustek OpticFilm and Reflecta ranges, among others. To see if yours is one of them, look at **[the full list](https://afternoonwork.github.io/stillworks/scanners)**.

- **Tested:** somebody has scanned with this model and Stillworks. So far that is only the Canon CanoScan 8800F.
- **Supported:** Stillworks has a driver for this model.

If yours is only Supported so far, [tell us how it went](https://github.com/afternoonwork/stillworks/issues/new?template=scanner.yml) and we can move it to Tested.

## Install

1. Download the `.dmg` from the [latest release](https://github.com/afternoonwork/stillworks/releases/latest), open it and drag Stillworks to Applications.
2. Open Stillworks. macOS blocks it, because it has no paid signature from Apple. Click **Done**.
3. Go to **System Settings › Privacy & Security**, scroll down and click **Open Anyway**. You need to do this once for each version.

Once it opens, the guide takes you through [your first roll, step by step](https://afternoonwork.github.io/stillworks/first-roll).

## Build it yourself

You need Apple's command line tools and, for SANE, `brew install autoconf automake libtool autoconf-archive`.

```
Scripts/build_sane.sh && Scripts/build_plenka.sh && Scripts/build_film.sh    # the drivers, once
Scripts/build_app.sh                                                         # dist/Stillworks.app
```

There is more in [CONTRIBUTING.md](CONTRIBUTING.md), and [docs/dev](docs/dev/decisions.md) explains why things are the way they are.

## Licence and thanks

Stillworks is free software under the [GNU General Public License 3 or later](LICENSE).

It depends on the work of others. [SANE](http://www.sane-project.org) drives most scanners, [plenka](https://github.com/mathgl67/plenka) runs the film side of the Epson V600, and [nkscan](https://github.com/activexray/nkscan) runs the Nikon Coolscans. Our Minolta driver follows [dimage5400](https://github.com/verysimples/dimage5400). Versions and licences are listed in [THIRD-PARTY.md](THIRD-PARTY.md).
