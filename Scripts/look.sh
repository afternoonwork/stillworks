#!/bin/zsh
# Pictures of every state of the window: look.sh <folder> [language] [small] [recorded film area.tif]
# A test program has no languages of its own, so it is put into an app that has ours. Needs a release build of the tests.
set -euo pipefail
folder=${1:a}; language=${2:-en}; recording=${4:+${4:a}}
cd "${0:A:h}/.."
tools=$(xcode-select -p); helper=$(find $tools/usr/libexec -name swiftpm-testing-helper | head -1)
tests=$(find -L .build/release -maxdepth 1 -name '*PackageTests.xctest')
app=.build/look/Look.app/Contents
rm -rf .build/look && mkdir -p $app/MacOS $app/Resources
cp $helper $app/MacOS/Look
cp -R Localization/*.lproj $app/Resources/
/usr/libexec/PlistBuddy -c "Add :CFBundleIdentifier string look" -c "Add :CFBundleExecutable string Look" -c "Add :CFBundleDevelopmentRegion string en" $app/Info.plist > /dev/null
codesign --force --sign - .build/look/Look.app 2> /dev/null
export DYLD_FRAMEWORK_PATH=$(dirname $(find $tools -name Testing.framework -maxdepth 6 | head -1)) DYLD_LIBRARY_PATH=$tools/Library/Developer/usr/lib
export STILLWORKS_SHOTS=$folder
[[ ${3:-} == small ]] && export STILLWORKS_SMALL=1
[[ -n $recording ]] && export STILLWORKS_RECORDING=$recording
program=$tests/Contents/MacOS/$(basename $tests .xctest)
$app/MacOS/Look --test-bundle-path $program --filter StillworksTests $program --testing-library swift-testing -AppleLanguages "($language)" 2>&1 | grep -E "✘|Test run with|rror"
