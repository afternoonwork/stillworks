# Status

## Done
- Step 0, project. Step 1, scanner layer.
- Step 2, first real scans, on the 8800F (Intel Mac, macOS 15.8.1): abilities; the whole film area at 300 dpi (19 s); glass at 150 dpi; one 6x6 frame at 600 and 2400 dpi (20 and 90 s) and in infrared at 600 dpi (29 s); cancelling while the lamp warms up and scanning again; killing the app during a scan and scanning again.
- Tested with SANE's pretend scanner, on Intel and on GitHub's Apple silicon Macs: scan, never overwrite, cancel, second scan refused, driver error, leftover of a crash.

## Not tested
- Any other scanner. A real scanner on Apple silicon. The words of the drivers other than pixma.
- Unplugging during a scan.

## Next
- Step 3, the film engine (`FilmKit`).
