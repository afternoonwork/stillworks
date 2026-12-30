---
title: Stillworks, scan film on the Mac
description: "A free Mac app for old film scanners. It finds the scanner, scans 35mm, medium format and sheet film, and turns negatives into finished pictures."
---

# Stillworks

Stillworks is a free Mac app that gets old film scanners working again. It scans 35mm, medium format and sheet film, and it turns your negatives into finished pictures. You can use it for slides and prints too.

![Stillworks with a scanned colour negative: a village by a lake](images/en/picture.webp)

**[Download Stillworks](https://github.com/afternoonwork/stillworks/releases/latest)** · for macOS 14 or newer, Intel and Apple silicon · [Is my scanner supported?](scanners.md)

Put your film in the holder and press Make Preview, and Stillworks finds the pictures and draws a frame around each one. You don’t have to choose a film profile, because it works out the colours from the bare film between your pictures. If your scanner has infrared light, Stillworks can also use it to remove dust and scratches.

Your corrections never change the raw scan. When you’re happy with a picture, export it as a JPEG or TIFF. You can also export the raw scan and carry on in another film app.

Stillworks is open source under the GNU General Public License. You don’t need an account, nothing is tracked, and the app never uses the internet.

## Install

1. [Download](https://github.com/afternoonwork/stillworks/releases/latest) the file that ends in `.dmg`.
2. Open it and drag Stillworks to **Applications**.

## The first start

The first time you open Stillworks, macOS will block it. Apple charges 99 dollars a year for the signature that would prevent this, and since Stillworks is free, it doesn’t have one. You can allow the app yourself:

1. Open Stillworks. When the message appears, click **Done**, not “Move to Trash”.
2. Open **System Settings › Privacy & Security** and scroll down until you see “Stillworks was blocked”. Click **Open Anyway** next to it.
3. Confirm with your password or Touch ID, then click **Open Anyway** once more.

You only need to do this once for each version.

If you want to be sure that you have the real file, run `shasum -a 256 ~/Downloads/Stillworks-*.dmg` in Terminal and compare the result with `checksums.txt` on the download page.

**Next:** [Your first roll](first-roll.md)
