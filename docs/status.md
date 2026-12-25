# Status

## Done
- Step 0, project. Step 1, scanner layer.
- Tested on the 8800F (Intel Mac, macOS 15.8.1): abilities, the whole film area at 300 dpi, glass at 150 dpi.
- Tested with SANE's pretend scanner: scan, never overwrite, cancel, second scan refused, driver error, leftover of a crash.

## Open bug
- After an orphaned scan was interrupted and the next film scan was cancelled about ten seconds after its start, the 8800F refused all scans with an I/O error. A USB reset did not help. Not yet known: which of the two did it, and whether cancelling while the lamp warms up is safe. Find out before the app gets a Cancel button.

## Not tested
- On the 8800F: high resolution, infrared and one frame with this program; a scan after a cancelled one.
- Any other scanner. A real scanner on Apple silicon. The words of the drivers other than pixma.

## Next
- Finish step 2 with the 8800F. Then step 3, the film engine (`FilmKit`).
