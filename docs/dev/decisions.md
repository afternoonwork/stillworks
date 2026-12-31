# How it works and why

What is true today, by topic.

## The project
- **Free and open source,** under the GNU General Public License 3 or later. The copyright line says "The Stillworks authors", because this repository names nobody.
- **Film first, prints too.** Prints are for people without film, or with a scanner without a light for film. There is no PDF and no text recognition, so Stillworks is not called a document scanner.
- **No signature from Apple.** It costs money each year, also for free programs. So the first start needs "Open Anyway", which the guide explains. Homebrew's own list takes no unsigned apps.
- **macOS 12 or newer, one app for all systems.** Old scanners often stand beside old Macs. Only the panel at the side and the look of its groups differ, see `OlderSystems.swift` in the app. `STILLWORKS_OLD=1` shows the older window on a newer Mac, also with `Scripts/look.sh`. For the older systems the app uses `ObservableObject`, takes keys, double clicks and the place of the mouse from AppKit, and uses `NSRegularExpression`.
- **Two words for scanners in public.** *Tested:* somebody has scanned with this model and Stillworks (`tested` and `confirmed` in the code). *Supported:* Stillworks has a driver for it (`expected` and `limited`). The definitions stand above the list of scanners.

## Drivers
- **They are separate programs and are never linked.** SANE's `epson2` and `coolscan3` allow only version 2 of the GPL, which does not go together with version 3 in one program. It is also practical: a driver that crashes does not take the app along. Every release comes with the licence texts and the complete source of the drivers.
- **One driver at a time.** `scanimage -d <driver>` opens the first scanner of that driver and starts no other one. Of two scanners with the same driver only the first is found.
- **Scanners are asked for raw light:** no colour correction, no brightness curve, positive film, highest depth. `straight` says whether a driver is known to deliver light without a curve.
- **The area is what arrived, not what was asked.** The 8800F's driver promises 297 mm of film and lights 250.6 mm.
- **After a crash** `scanimage` goes on and blocks the scanner. The lock file holds its number, and the next scan ends it with one signal and waits. A second signal cuts a scan off hard, and the 8800F then has to be switched off and on. A closed pipe counts as a signal too, so messages go into a file.
- **No scan above 4 GB.** `scanimage` writes TIFF files, whose sizes have 32 bits. Such a scan is refused before it starts.

### SANE
- `build_sane.sh` takes one fixed commit after 1.4.0, because no release yet has the Minolta Dual IV, the second Plustek OpticFilm 8200i, the Canon LiDE 500F and a repair for infrared on the Nikon LS-50. The next release should replace it.
- Three patches: infrared for the CanoScan 8800F, a clear message when a Canon scanner sees no light for film, and infrared for the Epson 4990, V700, V750, V800 and V850. SANE has the last one, but leaves it out of every build. Its authors tried it on the 4990 only.
- Some models share one USB number, for example the slide scanners of the driver `pieusb`. The list names every model that SANE calls at least basic, with the weakest level of them. The Reflecta RPS 10M is not in SANE's list of models, so it stays out until there is proof that it works.
- Drivers that mostly serve document feeders stay out. So does `artec_eplus48u`, which needs a firmware file from the maker.
- `hp3900` names film sources for nearly every model, with or without a light for film. They are not used until somebody with such a scanner has tried.
- `epsonds` is kept from searching the network. `make_scanner_list.py` names the models that have a glass.
- The Dual IV focuses only when asked, so Stillworks asks each time. Its automatic exposure stays off, because it would take out the orange mask.
- 8x10 inch film uses the second film area of the large Epsons, which has its own lens and starts elsewhere. Changing to it needs a new preview, and there is no infrared.

### Epson's own driver
- Some Epsons need a program from Epson inside the scanner, which we may not give away. Epson's ICA driver for macOS brings it and offers the light for film to every app through Apple's ImageCaptureCore. The user installs it from Epson.
- Film is asked for as positive, and the maker's filters are switched off. There is no infrared, so no dust removal. The brightness curve is unknown.
- The driver is asked which lights exist, so a model without a light for film only offers the glass.
- **Rosetta.** The driver (5.8.23) has only Intel code. From macOS 28 on it will not run on Apple silicon. What is known about ways out, from looking into Epson's packages:
  - V550: Epson Scan 2 brings an ICA driver for both processors.
  - V600: plenka scans film without Rosetta. Only the glass needs Epson's driver.
  - 2480: SANE's driver `snapscan` with the file `Esfw41.bin`, once somebody can try it. The 3490 needs a file that Epson's Mac package does not have.
  - F-3200: takes Epson's usual commands, so `epson2` may be able to drive it.
  - The others need a new driver, made from recordings of a real scanner.

### Epson V600: plenka
- [plenka](https://github.com/mathgl67/plenka) drives the film side with infrared. It reads the scanner's firmware from Epson's installed driver at each start. It is never kept or given away.
- Our one change: Ctrl+C ends a scan properly. Without it the V600 has to be switched off and on.
- Colour and infrared come from one scan (`Abilities.together`), so the infrared picture lies exactly over the colours.
- Negatives are lit neutrally, as slides are. All scanners deliver the same kind of picture that way.
- Epson's driver does the glass, and everything if plenka or the file is missing or macOS holds the scanner.

### Nikon LS-40, LS-50 and LS-5000: nkscan
- [nkscan](https://github.com/activexray/nkscan) (MIT or Apache 2.0) finds the pictures of a strip and scans infrared together with the colours. Our small program in `Scripts/film` uses this library.
- Nikon's own data, colour profiles and one table, are taken out before building, and three straight lines replace the table. The build looks for the removed data in the finished program.
- The pictures of a strip lie one below the other on one long film area, with dark bars of 5 mm between them. The app needs no idea of a picture number that way.
- The preview looks for the pictures and writes their places to a file. Later scans use the same places, and are refused if the scanner says that the film was moved since.
- Exposure: 90% of what the scanner measured when it was switched on, for all pictures. Nothing is clipped, and the strip keeps one light.
- Each scan takes the whole picture and cuts the wanted part out.
- SANE's `coolscan3` does the LS-40 and LS-50 if our program is missing or does not get along with the scanner.

### Minolta 5400 and 5400 II: after dimage5400
- Our program in `Scripts/film` follows [dimage5400](https://github.com/verysimples/dimage5400) (GPL 3 or later), a driver in Python whose author used it with one of each. Written again in Rust, it needs no Python inside the app.
- A wrong command can lock the 5400 II up. So the commands of the original are kept in `Scripts/film/src/minolta/commands`, and `build_film.sh test` compares ours with them on a pretend scanner: same bytes, same order, same waiting times. This proves that both do the same, not that a real scanner likes it.
- The slots of the holder lie one below the other, as Nikon's pictures do.
- The scanner measures its light only while the holder is out, so it may push the holder out. After a cancelled scan it does so too: that is the driver's way to get the scanner ready again.
- Exposure: longer for negatives, the same for the whole strip and measured in the preview. The limits are 300 for the 5400, because some changed lamps fail above it, and 200 for the 5400 II.
- Not used: the driver's film profile. It takes out faint stripes, but needs two scans of a clear piece of film.
- SANE's `avision` does the 5400 if a part is missing or our program reports an error of its own.

## Pictures
- **Nothing measured on one scanner is fixed.** Openings of the holder are found by their brightest 15 mm, empty light by the brightest pixels, the stretch between infrared and colour by the dust itself. Without a match a picture stays as it is.
- **Colours by table.** Every step works on one channel, so 65536 values per channel are worked out once and looked up. No graphics card is needed.
- **Haze correction** works at half strength, because it was tuned on few pictures.
- **A dust match above 0.7 counts at once.** Of 214 wrong pairs of real scans none came above 0.63, and 13 right ones reached 0.80 or more. Weaker matches are compared with places beside them.
- **Silver is recognised.** In infrared, the silver of black and white film looks like dust all over. It differs about as much there as in visible light, dyes hardly at all. Such a scan stays as it is, and the app says why.
- **The picture follows a slider.** A drawing is finished first, then only the last setting is drawn next.
- **A print is found by its edge,** not by its brightness: lids are white, grey or black, and none is evenly lit. If in doubt the frame is the whole glass, because too much lid can be cropped and a missing margin cannot be brought back.
- **White is the scanner's own white.** Prints are not stretched. If a driver is not known to deliver plain light, its scan is taken as already brightened for the screen.
- **Sheet film only on request,** because a 4x5 sheet is as long as a 6x12 picture.
