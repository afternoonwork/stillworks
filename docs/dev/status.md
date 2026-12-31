# Status

Stillworks scans film and prints, on Intel and Apple silicon. The targets for speed and quality are in `quality.md`, the reasons in `decisions.md`.

## Tried on a real scanner
CanoScan 8800F on an Intel Mac: preview, film from 35mm to 6x6, prints, 600 to 4800 dpi, dust removal, stopping a scan and scanning again, scanning again after a crash.

Everything else is checked with SANE's pretend scanner, pretend scanners of our own, recordings and drawn film. Only somebody who owns another scanner can say that it works, see [CONTRIBUTING.md](../../CONTRIBUTING.md).

## Known limits

**Film and prints**
- Film must run along the long side of the glass. Bare film finds its frames only with its sprocket holes at the sides.
- An opening filled with night slides from end to end shows no edges and is not found. Draw its frames by hand.
- Two 4x5 slides one behind the other in a holder count as one picture. Draw their frames by hand.
- Dust and picture mostly cannot be lined up on night slides. They stay as they are.
- White paper on a white lid may show no edge, then the whole glass is scanned. A crooked page is framed but not straightened.
- Scans above 4 GB are refused. Large ones below that need much memory: about twice the size of the file.

**Drivers**
- A driver that cannot switch its brightness curve off makes slides too light. The file `ScanRecord` says which it was (`straight`).
- Epson's own driver: no dust removal, and slides may be too light. If it sets the exposure anew for each scan, the colours of a roll may differ from picture to picture. On Apple silicon it needs Rosetta, which ends with macOS 28.
- Epson V600: film needs plenka and Epson's installed driver, and has dust removal. A frame that begins in the first 4.6 mm of the film area is cut there. With dust removal it always scans at 3200 dpi or finer. Stopping waits until the scanner has measured itself.
- Nikon LS-40, LS-50 and LS-5000: the preview takes some seconds for each picture and is not focused, the scans are. Medium format and half frames are not asked for. A whole strip above about 2000 dpi in one file is refused.
- Minolta 5400 and 5400 II: connecting takes longer, because the scanner measures its light first. The preview is not focused, the scans are. Stopping waits for the end of the picture, and then the holder comes out. Faint stripes may show. The Grain Dissolver and the APS holder are not used.
- Other film scanners see one picture at a time. Their film view shows a flat picture on its side, the picture view shows it upright.

**Not built:** scans with 8 bits and odd resolutions, dust removal with Reflecta, choosing another frame with the Dual IV, measuring uneven light without film, several pages in one file, text recognition.

## Looking after the project
- **A report about a scanner:** each good one goes into `Scripts/confirmed.json` as `"vendor:product": {"level": "confirmed"}`. Then `python3 -I Scripts/make_scanner_list.py <unpacked sane-backends folder>` makes the list anew, and `python3 -I Scripts/make_scanner_page.py` the scanner page of the guide. Nothing else may call a scanner tested.
- **A new release:** `git tag v0.9.1`, push the tag, look at the draft on GitHub, press Publish. `Scripts/build_release.sh 0.9.1` does the same on any Mac.
- **A new SANE:** when 1.5 is out, take it instead of the fixed commit in `Scripts/build_sane.sh`, and see whether the three patches are still needed. Build, run the tests, make the scanner list anew, and scan with a real 8800F.
- **Owners wanted:** Plustek OpticFilm 135 and 135i, PrimeFilm 1800 AFL (an open driver exists, `Pr0fB0ff/primefilm-1800afl`, but a mistake may damage the scanner), and Nikon's scanners with FireWire or SCSI. These need somebody who has one and wants to help.
