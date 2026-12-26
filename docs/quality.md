# Quality: what we measure and the targets

Each round: measure, set a target, improve, measure again. Times on an Intel Mac with 4 cores and 8 GB from 2020.

## 1. Speed and memory
`STILLWORKS_SPEED=1 swift test -c release -Xswiftc -enable-testing --filter SpeedTests`, with nothing else running. Drawn film.

| What the user waits for | First | Now | Target |
|---|---|---|---|
| Preview read, frames found, small pictures shown | 319 ms | 219 ms | 400 ms, 100 MB |
| Open a roll of 36 at 2400 dpi, first picture | 234 ms | 46 ms | 150 ms, 100 MB |
| Open a roll of 36 at 2400 dpi, all pictures | 15.8 s, 1220 MB | 2.9 s, 305 MB | 4 s, 450 MB |
| One step of a slider | 33 ms | 9 ms | 16 ms, one frame of the screen |
| 6x6 at 2400 dpi in actual size | 584 ms, 343 MB | 205 ms, 254 MB | 400 ms, 350 MB |
| 6x6 at 2400 dpi as JPEG | 759 ms | 380 ms | 700 ms, 350 MB |
| 6x6 at 2400 dpi as TIFF | 1015 ms | 615 ms | 1100 ms, 500 MB |
| App at rest | 0% of a core | 0% | 0% |

What helped: raw files are read straight from the disk (`RawFile`); developing has one entry per number type, so that the compiler makes a fast version; fewer copies are kept in memory.
