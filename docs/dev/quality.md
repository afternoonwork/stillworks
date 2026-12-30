# Quality: targets and how to measure

## Speed and memory
`STILLWORKS_SPEED=1 swift test -c release -Xswiftc -enable-testing --filter SpeedTests`, with nothing else running. It uses drawn film. The targets are for an Intel Mac from 2020 with 4 cores and 8 GB.

| What the user waits for | Target |
|---|---|
| Preview read, frames found, small pictures shown | 400 ms, 100 MB |
| Open a roll of 36 at 2400 dpi, first picture | 150 ms, 100 MB |
| Open a roll of 36 at 2400 dpi, all pictures | 4 s, 450 MB |
| One step of a slider | 16 ms, one frame of the screen |
| 6x6 at 2400 dpi in actual size | 400 ms, 350 MB |
| 6x6 at 2400 dpi as JPEG | 700 ms, 350 MB |
| 6x6 at 2400 dpi as TIFF | 1100 ms, 500 MB |
| Longest time the window stands still, in any step | 50 ms |
| More memory after 180 pictures | 30 MB |
| Start of the app, until the window shows | 1 s |
| App at rest | 0% of a core |

## Trouble
No crash, no lost scan, always a message. `TroubleTests`, `NonsenseTests` and `RawFileTests` try damaged and cut off files, numbers that make no sense, a missing scan, a write-protected folder, a full disk, and pictures of nothing and of odd sizes.

## Usability and access
- Nothing is hidden or cut off in any language at the smallest size. `Scripts/look.sh <folder> de small` makes a picture of every state of the window.
- Every control has a name for VoiceOver, and everything works with the keys. Still open: pointing at clear film or at a grey place needs a mouse, and no VoiceOver user has tried the app.
- Contrast by WCAG 2.1 AA, held by `ContrastTests`.

## Privacy and licences
- The app never talks to the network and collects nothing. `scanimage` could reach network scanners, but its settings, which the app writes, switch that off.
- `build_app.sh` stops if the app contains the home folder of whoever builds it.
- Licence texts, build scripts and changes of the drivers travel with the app. Each release has the complete source of the drivers beside it.
- Every finished picture names its colour profile.

## Real scanner
`STILLWORKS_SCANNER=<new folder> swift test -c release -Xswiftc -enable-testing --filter RealScannerTests`

- The app needs less than 5% of the time of a scan for itself.
- Repaired dust spots keep 90% to 110% of the grain of the film around them, at every resolution.

## Scanners we do not have
`OtherDrivers` answers the app's questions as the drivers of Plustek, Epson, Nikon and Reflecta film scanners would, written from their source code. Target: film source, finest resolution, 16 bits and no change of colours by the driver. This is no proof that these scanners work.
