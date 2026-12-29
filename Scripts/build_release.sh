#!/bin/zsh
# Makes the files of a release in dist: build_release.sh 0.9.0
# A disk image with the app, the complete source code of the drivers in it (their licences ask for that), and the checksums of both.
# Everything is built from the very source code that goes into the archive. Takes about 20 minutes.
set -euo pipefail
cd "${0:A:h}/.."
version=${1:?version is missing, for example 0.9.0}
[[ $version == [0-9]*.[0-9]*.[0-9]* ]] || { echo "$version is not a version."; exit 1 }
name=stillworks-$version-driver-sources
image=dist/Stillworks-$version.dmg archive=dist/$name.tar.xz
work=$(mktemp -d)
rm -rf $image $archive dist/checksums.txt
mkdir -p dist $work/$name/Scripts

export SOURCES=$work/$name/sources
for part in sane plenka film; do
  echo "building $part"
  Scripts/build_$part.sh > $work/$part.log 2>&1 || { tail -60 $work/$part.log; exit 1 }
done
cp -R Scripts/build_{sane,plenka,film}.sh Scripts/*.patch Scripts/film LICENSE THIRD-PARTY.md $work/$name/Scripts/
mv $work/$name/Scripts/{LICENSE,THIRD-PARTY.md} $work/$name/
cat > $work/$name/README.txt <<TEXT
The complete source code of the scanner drivers in Stillworks $version, and the scripts that build them.
Stillworks itself: https://github.com/afternoonwork/stillworks, version v$version.

  brew install autoconf automake libtool autoconf-archive
  export SOURCES="\$PWD/sources"
  Scripts/build_sane.sh
  Scripts/build_plenka.sh
  Scripts/build_film.sh

The programs are then in the folder vendor. The scripts load the Rust compiler from the internet, nothing else.
Changes to the source code: Scripts/*.patch. Licences: THIRD-PARTY.md.
TEXT
COPYFILE_DISABLE=1 tar -C $work -cJf $archive $name

Scripts/build_app.sh $version
mkdir $work/image
cp -R dist/Stillworks.app $work/image/
ln -s /Applications $work/image/Applications
hdiutil create -quiet -volname "Stillworks $version" -srcfolder $work/image -fs HFS+ -format ULFO $image
hdiutil verify -quiet $image
(cd dist && shasum -a 256 ${image:t} ${archive:t} > checksums.txt && cat checksums.txt)
rm -rf $work
du -h $image $archive
