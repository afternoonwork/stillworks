# Status

## Done
- Step 0, project. Step 1, scanner layer.
- Step 2, first real scans, on the 8800F (Intel Mac, macOS 15.8.1): abilities; the whole film area at 300 dpi (19 s); glass at 150 dpi; one 6x6 frame at 600 and 2400 dpi (20 and 90 s) and in infrared at 600 dpi (29 s); cancelling while the lamp warms up and scanning again; killing the app during a scan and scanning again.
- Tested with SANE's pretend scanner, on Intel and on GitHub's Apple silicon Macs: scan, never overwrite, cancel, second scan refused, driver error, leftover of a crash.

- Step 3, the film engine (`FilmKit`): openings of the holder, clear film, frames, colours, slides, black and white, medium format, dust, reading and writing.
  - Compared with ArgyScan on real scans (not in this repository): 36 of 41 frames of five 35mm films, all within 0.3 mm; the other 5 see below. A 6x6 strip with a light leak is read as three pictures, ArgyScan sees two of 6x12.
  - Colours of four frames (colour, black and white, slide, 6x6) differ by less than 0.2 of 255 steps. Black and white is since then written with a gamma of 2.2 instead of the sRGB curve, same light.
  - Dust: all 12 colour negatives lined up without knowing the stretch, 1 to 4 s each. Night slides mostly cannot be lined up, as in ArgyScan, and stay as they are.
  - Drawn film for what we have no scans of: previews of 100 to 200 dpi, film without a holder, holders with bars, mounted slides, half frames, 6x4.5 to 6x12.

## Known limits
- An opening filled with night slides from end to end shows no edges and is not found. Its frames must be drawn by hand.
- Film must run along the long side of the glass. Bare film finds its frames only with its sprocket holes at the sides.
- Panoramas of 65 mm are drawn from data sheets only and never tested.

## Not tested
- Any other scanner. A real scanner on Apple silicon. The words of the drivers other than pixma.
- Unplugging during a scan.

## Next
- Step 4, the app.
