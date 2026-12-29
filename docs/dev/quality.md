# Quality: what we measure and the targets

Each round: measure, set a target, improve, measure again. Times on an Intel Mac with 4 cores and 8 GB from 2020.

## 1. Speed and memory
`STILLWORKS_SPEED=1 swift test -c release -Xswiftc -enable-testing --filter SpeedTests`, with nothing else running. Drawn film.

| What the user waits for | First | Now | Target |
|---|---|---|---|
| Preview read, frames found, small pictures shown | 319 ms | 201 ms | 400 ms, 100 MB |
| Open a roll of 36 at 2400 dpi, first picture | 234 ms | 43 ms | 150 ms, 100 MB |
| Open a roll of 36 at 2400 dpi, all pictures | 15.8 s, 1220 MB | 1.2 to 2.9 s, 212 to 305 MB | 4 s, 450 MB |
| One step of a slider | 33 ms | 9 ms | 16 ms, one frame of the screen |
| 6x6 at 2400 dpi in actual size | 584 ms, 343 MB | 200 ms, 253 MB | 400 ms, 350 MB |
| 6x6 at 2400 dpi as JPEG | 759 ms | 372 ms | 700 ms, 350 MB |
| 6x6 at 2400 dpi as TIFF | 1015 ms | 565 ms | 1100 ms, 500 MB |
| Longest time the window stands still, in any step | not measured | 22 ms | 50 ms |
| More memory after 180 pictures | not measured | 0 MB | 30 MB |
| Start of the app, until the window shows | not measured | 0.5 s | 1 s |
| App at rest | 0% of a core | 0% | 0% |

What helped: raw files are read straight from the disk (`RawFile`); developing has one entry per number type, so that the compiler makes a fast version; fewer copies are kept in memory.

## 2. Trouble
`TroubleTests`, `NonsenseTests`, `RawFileTests`. Target: no crash, no lost scan, always a message.

Damaged and cut off `roll.json`, numbers in it that make no sense, a missing scan, a write-protected folder, a full disk, 1500 damaged TIFFs, pictures of nothing and of odd sizes. Four faults were found and fixed.

## 3. Usability
`Scripts/look.sh <folder> de small` makes a picture of every state of the window. Target: nothing hidden or cut off in any language at the smallest size, every control has a name for VoiceOver, everything works with the keys.

Found and fixed: the button for scanning vanished in a small window; two German texts were cut off; the Mac could fall asleep during a scan; long scans did not tell the time left; after scanning the pictures had to be looked for; cropping, adding a frame and changing its size needed a mouse; one missing scan stopped the whole export.

Still open: pointing at clear film or at a grey place needs a mouse. A real VoiceOver user has not tried it.

## 4. Accessibility, privacy, licences
- Contrast by WCAG 2.1 AA, held by `ContrastTests`: 5 of 10 pairs were too weak at first, none now.
- Every finished file names its colour profile. JPEGs did not at first.
- The app never talks to the network and collects nothing. `scanimage` could reach network scanners, but its settings, which the app writes, switch that off.
- `build_app.sh` stops if the app contains the home folder of whoever builds it.
- Licence texts, build scripts and changes of the drivers travel with the app. Each release has the complete source of the drivers beside it.
- No signature from Apple: it costs money each year. The guide explains the first start.

## 5. Real scanner
`STILLWORKS_SCANNER=<new folder> swift test … --filter RealScannerTests`, CanoScan 8800F, 6x6 colour negatives.

| | |
|---|---|
| Three pictures at 2400 dpi with dust removal | 8.3 min, of which the app needs 11 s (target under 5%) |
| One picture at 4800 dpi with dust removal | 4.3 min, at most 1.5 GB of memory for a file of 0.7 GB |
| Grain in repaired dust spots compared with the film around, 2400 dpi | 82%, now 96% (target 90% to 110%) |
| The same at 4800 dpi | 38%, now 101% |
| Same frames and colours as ArgyScan after all this | frames as before, colours within 0.2 of 255 steps |

The packed app did the same by its own buttons: preview, three pictures at 1200 dpi with dust removal in 5.5 minutes.

## 6. Scanners we do not have
`OtherDrivers` answers the app's questions as the drivers of Plustek, Epson, Nikon and Reflecta film scanners would, written from their source code. Target: film source, finest resolution, 16 bits and no change of colours by the driver.

Found and fixed: Nikon scanners would have scanned without focusing; Reflecta scanners with 3600 dpi stopped at 3200. This is no proof that these scanners work. Only somebody who owns one can give that.

Strips and dust removal with Nikon's LS-40, LS-50 and LS-5000 now go through nkscan. Still open: dust removal with Reflecta.
