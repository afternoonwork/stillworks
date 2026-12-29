# Helping with Stillworks

## Tell us about your scanner

This helps most. The maintainer owns one scanner, a CanoScan 8800F. Every other model can only be tried by somebody who has one. In the app choose **Help › Report a Scanner…**, or [fill in the form](https://github.com/afternoonwork/stillworks/issues/new?template=scanner.yml). It does not matter whether the scan went well.

## Build it

Needs macOS 14 or newer and Apple's command line tools (`xcode-select --install`). Xcode is not needed. The driver for SANE needs four tools from [Homebrew](https://brew.sh): `brew install autoconf automake libtool autoconf-archive`.

```
Scripts/build_sane.sh      # once: most scanners
Scripts/build_plenka.sh    # once: film with the Epson V600
Scripts/build_film.sh      # once: Nikon and Minolta film scanners
Scripts/build_app.sh       # dist/Stillworks.app, for Intel and Apple silicon
```

## Test it

```
swift test -c release -Xswiftc -enable-testing     # no scanner needed
Scripts/check_languages.sh                         # texts that are missing in a language
Scripts/build_film.sh test                         # only after changes in Scripts/film
```

## Send a change

- Make a pull request. For something big, please open an issue first.
- `ScanKit` drives scanners, `FilmKit` works on pictures, `RollKit` holds the roll, `Stillworks` is the window. `docs/dev/` says why things are as they are.
- Keep texts plain and short, in English and German.
- **Protect people's scanners.** Never start a scanner that the list calls unsupported. Never call one tested without a real scan. Never change a raw scan.
- **No private data:** no names, mail addresses, serial numbers or scans that show people.
- Code by others is welcome if its licence fits the GPL 3. Name it in [THIRD-PARTY.md](THIRD-PARTY.md).
- Your change comes under the same licence as Stillworks, the GPL 3 or later.

## Translate

See [Localization](Localization/README.md).
