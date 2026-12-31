#!/bin/zsh
# Builds dist/Stillworks.app for Intel and Apple silicon. Needs all drivers in vendor, see build_sane.sh, build_plenka.sh and build_film.sh.
set -euo pipefail
cd "${0:A:h}/.."
version=${1:-0.1}
app=dist/Stillworks.app
[[ -x vendor/sane/scanimage && -d vendor/sane/licences ]] || { echo "Run Scripts/build_sane.sh first."; exit 1 }
[[ -x vendor/plenka/plenka && -d vendor/plenka/licences ]] || { echo "Run Scripts/build_plenka.sh first."; exit 1 }
[[ -x vendor/film/stillworks-film && -d vendor/film/licences ]] || { echo "Run Scripts/build_film.sh first."; exit 1 }

# The compiler writes the path of the project into the program. A neutral folder keeps the name of whoever builds it out.
neutral=/private/tmp/stillworks-build
mkdir -p -m 700 $neutral && [[ -O $neutral ]] || { echo "$neutral belongs to someone else."; exit 1 }
rsync -a --delete Package.swift Sources Tests $neutral/
for arch in x86_64 arm64; do swift build -c release --product Stillworks --triple $arch-apple-macosx12.0 --package-path $neutral --scratch-path $neutral/.build/$arch; done

rm -rf $app
mkdir -p $app/Contents/{MacOS,Resources}
lipo -create $neutral/.build/{x86_64,arm64}/release/Stillworks -output $app/Contents/MacOS/Stillworks
strip -Sx $app/Contents/MacOS/Stillworks
cp Sources/ScanKit/Resources/scanners.json $app/Contents/Resources/
cp -R vendor/sane $app/Contents/Resources/sane
cp -R vendor/plenka $app/Contents/Resources/plenka
cp -R vendor/film $app/Contents/Resources/film
# Help > Licences shows this folder: our licence, those of the drivers, how they were built, and our changes to them
licences=$app/Contents/Resources/Licences
mkdir $licences
cp LICENSE $licences/Stillworks.txt
cp THIRD-PARTY.md "$licences/Parts by others.txt"
for part in sane plenka film; do mv $app/Contents/Resources/$part/licences $licences/$part; cp Scripts/build_$part.sh $licences/$part/; done
cp Scripts/*-infrared.patch Scripts/pixma-no-light.patch $licences/sane/; cp Scripts/plenka-cancel.patch $licences/plenka/; cp Scripts/nkscan-without-nikon.patch $licences/film/
[[ -f dist/Stillworks.icns ]] || { swift Scripts/make_icon.swift dist/Stillworks.iconset && iconutil -c icns dist/Stillworks.iconset -o dist/Stillworks.icns }
cp dist/Stillworks.icns $app/Contents/Resources/
for language in Localization/*.lproj(N); do cp -R $language $app/Contents/Resources/; done

cat > $app/Contents/Info.plist <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.afternoonwork.stillworks</string>
<key>CFBundleName</key><string>Stillworks</string>
<key>CFBundleExecutable</key><string>Stillworks</string>
<key>CFBundleIconFile</key><string>Stillworks</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>$(git rev-list --count HEAD)</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>CFBundleLocalizations</key><array><string>en</string>$(for l in Localization/*.lproj(N:t:r); do echo "<string>$l</string>"; done)</array>
<key>LSMinimumSystemVersion</key><string>12.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Copyright 2026 The Stillworks authors. Free software under the GNU General Public License 3 or later. The licences of the scanner drivers are in the Help menu.</string>
</dict></plist>
PLIST

# "-" signs for this Mac only. A Developer ID comes with the first test version.
identity=${SIGN_IDENTITY:--}
codesign --force --options runtime --sign $identity $app/Contents/Resources/sane/scanimage
codesign --force --options runtime --sign $identity $app/Contents/Resources/plenka/plenka
codesign --force --options runtime --sign $identity $app/Contents/Resources/film/stillworks-film
codesign --force --options runtime --sign $identity $app
codesign --verify --strict $app
if grep -rqa "$HOME" $app; then echo "The app contains the path of your home folder."; exit 1; fi
echo "$app, version $version, $(lipo -archs $app/Contents/MacOS/Stillworks), $(du -sh $app | cut -f1)"
