#!/bin/zsh
# Builds dist/Stillworks.app for Intel and Apple silicon. Needs vendor/sane, see build_sane.sh.
set -euo pipefail
cd "${0:A:h}/.."
version=${1:-0.1}
app=dist/Stillworks.app
[[ -x vendor/sane/scanimage && -d vendor/sane/licences ]] || { echo "Run Scripts/build_sane.sh first."; exit 1 }

for arch in x86_64 arm64; do swift build -c release --product Stillworks --triple $arch-apple-macosx14.0 --scratch-path .build/$arch; done

rm -rf $app
mkdir -p $app/Contents/{MacOS,Resources}
lipo -create .build/{x86_64,arm64}/release/Stillworks -output $app/Contents/MacOS/Stillworks
strip -Sx $app/Contents/MacOS/Stillworks
cp Sources/ScanKit/Resources/scanners.json $app/Contents/Resources/
cp -R vendor/sane $app/Contents/Resources/sane
[[ -f dist/Stillworks.icns ]] || { swift Scripts/make_icon.swift dist/Stillworks.iconset && iconutil -c icns dist/Stillworks.iconset -o dist/Stillworks.icns }
cp dist/Stillworks.icns $app/Contents/Resources/
for language in Languages/*.lproj(N); do cp -R $language $app/Contents/Resources/; done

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
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSHumanReadableCopyright</key><string>Scanner drivers: SANE, GNU General Public License.</string>
</dict></plist>
PLIST

# "-" signs for this Mac only. A Developer ID comes with the first test version.
identity=${SIGN_IDENTITY:--}
codesign --force --options runtime --sign $identity $app/Contents/Resources/sane/scanimage
codesign --force --options runtime --sign $identity $app
codesign --verify --strict $app
echo "$app, version $version, $(lipo -archs $app/Contents/MacOS/Stillworks), $(du -sh $app | cut -f1)"
