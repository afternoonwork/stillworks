#!/bin/zsh
# Compares the texts in the app with each language file: none may be missing, none left over.
set -euo pipefail
cd "${0:A:h}/.."
out=.build/texts
mkdir -p $out  # kept, because only changed files are written again
swift build --target Stillworks --scratch-path .build/languages -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc $PWD/$out > $out/log.txt 2>&1 || { tail -20 $out/log.txt; exit 1 }
python3 - $out Localization/*.lproj/Localizable.strings <<'PY'
import glob, json, os, plistlib, re, subprocess, sys
used = set()
for f in glob.glob(sys.argv[1] + "/*.stringsdata"):
    if not os.path.exists("Sources/Stillworks/" + os.path.basename(f).replace(".stringsdata", ".swift")):
        continue
    for table in json.load(open(f))["tables"].values():
        used |= {t["key"] for t in table}
used = {k for k in used if re.sub(r"%(lld|@)", "", k).strip() not in ("", "Stillworks")}  # names and numbers are the same everywhere
bad = False
for path in sys.argv[2:]:
    known = set(plistlib.loads(subprocess.run(["plutil", "-convert", "xml1", "-o", "-", path], capture_output=True, check=True).stdout))
    for word, keys in (("missing", used - known), ("not used", known - used)):
        for k in sorted(keys):
            bad = True
            print(f"{path}: {word}: {k}")
print(len(used), "texts")
sys.exit(bad)
PY
