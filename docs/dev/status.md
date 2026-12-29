# Status

## Done
- Step 0, project. Step 1, scanner layer.
- Step 2, first real scans, on the 8800F (Intel Mac, macOS 15.8.1): abilities; the whole film area at 300 dpi (19 s); glass at 150 dpi; one 6x6 frame at 600 and 2400 dpi (20 and 90 s) and in infrared at 600 dpi (29 s); cancelling while the lamp warms up and scanning again; killing the app during a scan and scanning again.
- The newer SANE (2026-12-29) on the 8800F, compared with 1.4.0: same abilities, 8 frames found in each of four previews, clear film and film base within 0.1%, same times; infrared works; a cancelled scan and a normal one after it. The scanners that are new with it (Dual IV, 8200i SE, LiDE 500F) were not tried.
- Tested with SANE's pretend scanner, on Intel and on GitHub's Apple silicon Macs: scan, never overwrite, cancel, second scan refused, driver error, leftover of a crash.

- Step 3, the film engine (`FilmKit`): openings of the holder, clear film, frames, colours, slides, black and white, medium format, dust, reading and writing.
  - Compared with ArgyScan on real scans (not in this repository): 36 of 41 frames of five 35mm films, all within 0.3 mm; the other 5 see below. A 6x6 strip with a light leak is read as three pictures, ArgyScan sees two of 6x12.
  - Colours of four frames (colour, black and white, slide, 6x6) differ by less than 0.2 of 255 steps. Black and white is since then written with a gamma of 2.2 instead of the sRGB curve, same light.
  - Dust: all 12 colour negatives lined up without knowing the stretch, 1 to 4 s each. Night slides mostly cannot be lined up, as in ArgyScan, and stay as they are.
  - Drawn film for what we have no scans of: previews of 100 to 200 dpi, film without a holder, holders with bars, mounted slides, half frames, 6x4.5 to 6x12.

- Step 4, the app: one roll at a time without any questions at the start, preview, frames, scanning, settings, dust, crop, export, undo, menus, light and dark, English and German.
  - A test opens the real window and goes from an empty start to exported files, with a drawn film or a recorded scan. `STILLWORKS_SHOTS=<folder>` keeps its pictures.
  - `Scripts/check_languages.sh` finds texts that are missing in a language or no longer used.
  - `Scripts/build_app.sh` makes one app for both processors. Started on Intel in English, German, French and Japanese.
  - The packed app was used with the 8800F: found it, made the preview, scanned three 6x6 pictures with dust removal. Results and targets: `quality.md`.

- Prints: one at a time from the glass, 300 or 600 dpi, also with scanners that have no light for film. Tried with one real page on the 8800F, everything else is drawn: white, grey and black lids, a page in the corner or free on the glass, A4 over nearly all of it.

- The drivers with the second patch, on the 8800F (2026-12-28): the whole film area at 300 dpi (19 s), 8 frames of 35mm colour negatives found; infrared at 600 dpi, 80 x 80 mm (35 s). No missing lines.
- Sheet film (4x5 and 8x10 inch), infrared for the large Epsons, and the Epson V500, V550 and V600 through Epson's own driver. All of it drawn or worked out from the drivers only.

## Known limits
- Epson's ICA driver needs Rosetta on Apple silicon, which ends with macOS 28. The ways out are in `decisions.md`.
- V600: film needs plenka and Epson's installed driver. A frame that begins in the first 4.6 mm of the film area is cut there, because plenka goes only where Epson's own programs were seen to go. With dust removal it always scans at 3200 dpi or finer, so low resolutions take as long. Cancelling waits until the scanner has measured itself.
- Minolta 5400 and 5400 II: connecting takes longer, because the scanner measures its light first. The preview shows every slot of the holder and is not focused, the scans are. Cancelling waits for the end of the picture, and then the holder comes out. Faint stripes may show, see the film profile in `decisions.md`. The Grain Dissolver of the 5400 is not used. The APS holder was not looked at.
- The Epsons that need Epson's own driver have no dust removal in Stillworks. Slides may be too light, because their driver's brightness curve is unknown. If that driver sets the exposure anew for each scan, the colours of a roll may differ from picture to picture.
- Two 4x5 slides one behind the other in a holder count as one picture. Draw their frames by hand.
- Scans above 4 GB are refused. Large ones below that need much memory: about twice the size of the file.
- White paper on a white lid may show no edge, then the whole glass is scanned. A crooked page is framed but not straightened.
- An opening filled with night slides from end to end shows no edges and is not found. Its frames must be drawn by hand.
- Film must run along the long side of the glass. Bare film finds its frames only with its sprocket holes at the sides.
- Panoramas of 65 mm are drawn from data sheets only and never tested.

- Nikon LS-40, LS-50, LS-5000: a preview shows each picture of a strip on its own, so it takes some seconds for each. It is not focused, the scans are. Film for which nkscan needs to know the format (medium format, half frames) is not asked for. A whole strip above about 2000 dpi in one file is refused.
- Film scanners other than Nikon's see one picture at a time. Their film view shows a flat picture on its side; the picture view shows it upright.
- A driver that cannot switch its brightness curve off stretches a negative evenly, which the colour balance takes back. Slides from such a driver would be too light. The file `ScanRecord` says which it was (`straight`).

## Not tested
- The Epsons that need Epson's own driver (17 models, see the scanner page of the guide): whether macOS and Epson's driver do what their descriptions say. Infrared and 8x10 on a real V700, V750, V800 or V850. Real sheet film.
- The V600 through plenka: only plenka's simulated scanner and a stand-in program were used. Slides, 1600 and 6400 dpi were not tried on a real one by plenka's author either. Whether macOS lets go of the scanner after Epson's driver scanned a print.
- Nikon's film scanners through nkscan: only a pretend LS-50 made from recordings, a stand-in program and drawn film were used. nkscan's authors report tests on real ones: LS-50 with all holders, LS-40 and LS-5000 with some. Our own program has never met one. Not tried either: whether the start-up exposure is right, and whether looking for the pictures works when SANE's driver was used in between.
- The Minolta 5400 and 5400 II: only a pretend scanner of ours and a stand-in program were used. Whether the holder comes in as the app expects, and the levels with longer exposures, are open.
- Other film scanners: only a drawn picture was used.
- Any other scanner, so also none without a film light. A real scanner on Apple silicon. The words of the drivers other than pixma.
- Unplugging during a scan.
- The waiting for a scanner that was just switched on.
- A real VoiceOver user, and somebody who works with the keys only.

## If you take this over
- **Reports come first.** Each good one goes into `Scripts/confirmed.json` as `"vendor:product": {"level": "confirmed"}`. Then `python3 -I Scripts/make_scanner_list.py <unpacked sane-backends folder>` makes the list anew, and `python3 -I Scripts/make_scanner_page.py` the scanner pages of the guide. Nothing else may call a scanner tested.
- **A new release:** `git tag v0.9.1`, push the tag, look at the draft on GitHub, press Publish. `Scripts/build_release.sh 0.9.1` does the same on any Mac.
- **A new SANE:** when 1.5 is out, take it instead of the fixed commit in `Scripts/build_sane.sh`, and see whether the two patches are still needed. Build, run the tests, make the scanner list anew, and scan with a real 8800F.
- **Rosetta ends with macOS 28.** From then on the Epsons that need Epson's own driver do not work on Apple silicon, except the V550 and the film side of the V600. The ways out are in `decisions.md`.
- **Owners wanted:** Plustek OpticFilm 135 and 135i, PrimeFilm 1800 AFL (an open driver exists, `Pr0fB0ff/primefilm-1800afl`, but a mistake may damage the scanner), and Nikon's scanners with FireWire or SCSI. These need somebody who has one and wants to help.
- **Known gaps:** scans with 8 bits and odd resolutions, dust removal with Reflecta, choosing another frame with the Dual IV, and measuring uneven light without film.

## To consider, not decided
- Real document scanning: PDF, several pages in one file, text recognition, straightening. Only then would "Document" be the right name.
