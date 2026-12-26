# Design

**The strip stays a strip.** Film lies on the screen as it lies in the holder. A frame turns from negative to positive in its place once it is scanned. There is no wizard and there are no picture cards.

## Window
```
┌ New Roll   toolbar: [Film | Pictures]   Preview   Scan 7 ┬ Settings ┐
│                                                          │ scanner  │
│   Film:      the holder with frames to move              │ film     │
│   Pictures:  one picture large, the strip below          │ sliders  │
└──────────────────────────────────────────────────────────┴──────────┘
```
- **No questions at the start.** The app opens ready for Preview. Only exporting asks for a name and a folder.
- **Scans are a working copy.** They lie in `~/Library/Application Support/Stillworks/Roll` until the next roll begins or the app closes, then they are deleted. There is no library. If a picture is not exported as it looks now, the app asks first. After a crash the roll is there again.
- The scanner, and how well it is tested, shows at the top of the film settings.
- One main button, named after the next step: Preview, Scan 7 frames, Export.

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
