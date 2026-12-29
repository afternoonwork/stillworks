---
title: Stillworks, scan film on the Mac
description: "A free Mac app for old film scanners. It finds the scanner, scans 35mm, medium format and sheet film, and turns negatives into finished pictures."
---

# Stillworks

Stillworks is a free Mac app that brings old film scanners back to work. It finds your scanner, scans 35mm, medium format and sheet film, and turns negatives into finished pictures. It scans prints too.

![Stillworks with a scanned colour negative: a village by a lake](images/en/picture.jpg)

**[Download Stillworks](https://github.com/afternoonwork/stillworks/releases/latest)** · for macOS 14 or newer, Intel and Apple silicon · [Is my scanner supported?](scanners.md)

- **Negatives, slides, black and white.** The colours come from the clear film between your pictures, so there is no film profile to choose.
- **Finds the pictures by itself.** Put the film into the holder, press Preview, and every picture has its frame.
- **Removes dust and scratches** with infrared light, if your scanner has it.
- **Keeps your scans.** The raw scan is never changed. Export finished JPEG or TIFF files, or the raw scan for other film apps.
- **Private.** No account, no tracking. The app never uses the internet.
- **Free and open.** GNU General Public License. No trial, no payment.

## Install

1. [Download](https://github.com/afternoonwork/stillworks/releases/latest) the file that ends in `.dmg`.
2. Open it and drag Stillworks to **Applications**.

## The first start

macOS stops the app the first time. Apple asks 99 dollars a year for a signature, and Stillworks is free, so it has none.

1. Open Stillworks. In the message, click **Done**, not “Move to Trash”.
2. Open **System Settings › Privacy & Security** and scroll down. Next to “Stillworks was blocked”, click **Open Anyway**.
3. Confirm with your password or Touch ID, and click **Open Anyway** once more.

You need to do this only once for each version. If you want to be sure that the file is the real one, compare it with `checksums.txt` on the download page: `shasum -a 256 ~/Downloads/Stillworks-*.dmg`.

**Next:** [Your first roll](first-roll.md)
