# Design

**The strip stays a strip.** Film lies on the screen as it lies in the holder. A frame turns from negative to positive in its place once it is scanned. There is no wizard and there are no picture cards.

## Window
```
┌ Next Scans  [Preview | Scans]  Make Preview  Scan 7 Pictures ┬ Settings ┐
│                                                              │ scanner  │
│   Preview:   the holder with frames to move                  │ film     │
│   Scans:     one picture large, the strip below              │ sliders  │
└──────────────────────────────────────────────────────────────┴──────────┘
```
- **No questions at the start.** The app opens ready for Preview. Only exporting asks for a folder and, if wanted, a name. The files are numbered through the roll: `Holiday 01`, or just `01`. If the folder already holds pictures with this name, the next batch goes on after the highest number.
- **Scans are a working copy.** They lie in `~/Library/Application Support/Stillworks/Roll` until the next roll begins or the app closes, then they are deleted. There is no library. If a picture is not exported as it looks now, the app asks first. After a crash the roll is there again.
- The scanner shows at the top of the film settings. How well it is tested is not said; a scanner that is not supported gives a message.
- While a scan runs, the picture builds up from left to right as its rows arrive. Nothing else is drawn around it; the only progress bar is in the status bar, the same in Preview and Scans.
- A frame cannot leave the film it lies on. Its small picture always shows the film in that place and is never stretched.
- Pictures zoom with two fingers, Command and the wheel, a double click or Command + and −, also while they are cropped. A click outside the crop ends cropping.
- Picking grey shows a loupe with the measured piece and its colour.
- One main button, named after the next step: Make Preview, Scan 7 Pictures, Export.

## Look
- System font, system controls, light and dark. Nothing around a picture has a colour: grey `#7A7A7A` in light, `#262626` in dark.
- One accent, `#0F7C8F` (`#3FB4C8` in dark): what the orange of a negative becomes when it is turned around.
- Logo: a strip of film lit from behind, one frame glows. Drawn in code (`Scripts/make_icon.swift`).

## Words
- Short and plain, English and German. A button says what happens. An error has a title that says what is wrong and a line that says what to do.
- One word for one thing: *remove* dust, *drag* sides, *pick* a place in the picture, *include in* or *leave out of* the next scan, *reset* a picture. Buttons and menus in title case, switches and notes in sentence case. German puts the names of buttons in „quotes“.
- Nobody is asked for what the app can find out: film openings, format, clear film.

## Keys and access
- All actions are in the menus. Arrow keys choose a frame or picture, Option and arrows move a frame, Delete removes it. All of it can be undone.
- Every frame and slider has a name for VoiceOver. No state is shown by colour alone.
