# Localization

The texts of Stillworks in other languages. English is written in the code, every other language has a folder here.

| Language | File |
| --- | --- |
| German | [de.lproj/Localizable.strings](de.lproj/Localizable.strings) |

**Correct a text:** each line is `"English" = "translation";`. Change only the right side. Keep `%lld` (a number) and `%@` (a name) and their order.

**Add a language:** copy `de.lproj`, name it after the language code, for example `fr.lproj`, translate the right sides and add the language to the table above. The app takes in every folder here by itself.

`Scripts/check_languages.sh` finds texts that are missing or no longer used. The settings column is narrow: look at longer texts in the app, `Scripts/look.sh <folder> de small` makes pictures of every window.

Found a wrong or odd text? Send a correction, or [tell us](https://github.com/afternoonwork/stillworks/issues/new?template=problem.yml).
