#!/bin/bash
# Builds scanimage (SANE after 1.4.0, one fixed state of its main version) with the scanner drivers into vendor/sane, one program for Intel and Apple silicon.
# Needs: brew install autoconf automake libtool autoconf-archive. Nothing of them ends up in the program.
# Usage: build_sane.sh [x86_64|arm64]   without an argument both are built and joined.
# SOURCES=<folder> keeps the source code there, or takes it from there if it is there already.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
if [ $# = 0 ]; then
  "$0" x86_64; "$0" arm64
  mkdir -p "$ROOT/vendor/sane"
  lipo -create "$ROOT"/vendor/sane-{x86_64,arm64}/scanimage -output "$ROOT/vendor/sane/scanimage"
  lipo -archs "$ROOT/vendor/sane/scanimage"
  exit
fi
ARCH="$1"
DRIVERS="pixma genesys epson2 epson plustek avision coolscan2 coolscan3 pieusb hp5590 gt68xx xerox_mfp hp3900 niash hp mustek_usb umax1220u rts8891 sm3840 sm3600 epsonds test"
WORK="$(mktemp -d)"  # libtool breaks on spaces in the project's path
trap 'echo "build folder: $WORK"' ERR
P="$WORK/prefix"; JOBS="${JOBS:-$(sysctl -n hw.ncpu)}"
export MACOSX_DEPLOYMENT_TARGET=12.0 CC="clang -arch $ARCH" CXX="clang++ -arch $ARCH"
HOST="--host=${ARCH/arm64/aarch64}-apple-darwin"

SOURCES="${SOURCES:-$WORK/sources}"; mkdir -p "$SOURCES"; SOURCES="$(cd "$SOURCES" && pwd)"
fetch() { # name url sha256
  [ -f "$SOURCES/$1.tar" ] || curl -fsSL "$2" -o "$SOURCES/$1.tar"
  echo "$3  $SOURCES/$1.tar" | shasum -a 256 -c -
  mkdir -p "$WORK/$1"
  tar xf "$SOURCES/$1.tar" -C "$WORK/$1" --strip-components=1
}
fetch libusb https://github.com/libusb/libusb/releases/download/v1.0.30/libusb-1.0.30.tar.bz2 \
  fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf
fetch jpeg https://www.ijg.org/files/jpegsrc.v10.tar.gz \
  8b9eaa13242690ebd03e1728ab1edf97a81a78ed6e83624d493655f31ac95ab5
SANE=fb4f36933bca905390675d7d6e0e92ce12e6c28b  # 2026-12-27; git checks the content against this number
if [ ! -f "$SOURCES/sane.tar" ]; then
  git init -q "$WORK/git"
  git -C "$WORK/git" fetch -q --depth 1 https://gitlab.com/sane-project/backends.git $SANE
  git -C "$WORK/git" archive -o "$SOURCES/sane.tar" $SANE
fi
mkdir "$WORK/sane"; tar xf "$SOURCES/sane.tar" -C "$WORK/sane"

for lib in libusb jpeg; do
  (cd "$WORK/$lib" && ./configure $HOST --prefix="$P" --disable-shared --enable-static --disable-dependency-tracking && make -j"$JOBS" && make install)
done

cd "$WORK/sane"
echo "1.4.0-${SANE:0:8}" > .tarball-version  # the version it reports
./autogen.sh
patch -p1 < "$ROOT/Scripts/8800f-infrared.patch"
patch -p1 < "$ROOT/Scripts/epson2-infrared.patch"
patch -p1 < "$ROOT/Scripts/pixma-no-light.patch"
# PKG_CONFIG_LIBDIR hides Homebrew's libraries, so only the static ones above are linked
PKG_CONFIG_PATH="" PKG_CONFIG_LIBDIR="$P/lib/pkgconfig" BACKENDS="$DRIVERS" ./configure $HOST \
  --prefix="$P" --disable-shared --enable-static --enable-preload --enable-pthread --with-usb \
  --without-snmp --without-avahi --without-gphoto2 --without-v4l --without-libcurl --without-poppler-glib --disable-nls --disable-locking \
  --disable-dependency-tracking ac_cv_header_tiffio_h=no ac_cv_lib_tiff_TIFFFdOpen=no ac_cv_lib_png_png_init_io=no \
  ac_cv_func_malloc_0_nonnull=yes ac_cv_func_realloc_0_nonnull=yes ac_cv_func_mmap_fixed_mapped=yes \
  CPPFLAGS="-I$P/include" LDFLAGS="-L$P/lib" \
  CFLAGS="-O2 -Wno-incompatible-function-pointer-types" CXXFLAGS="-O2" \
  LIBS="-framework IOKit -framework CoreFoundation -framework Security -lc++"
grep -q '^#define HAVE_LIBUSB 1' include/sane/config.h
grep -q '^#define USE_PTHREAD' include/sane/config.h
for d in lib sanei backend; do make -j"$JOBS" -C "$d"; done
make -C frontend scanimage

OUT="$ROOT/vendor/sane-$ARCH"
mkdir -p "$OUT" "$ROOT/vendor/sane/conf"
cp frontend/scanimage "$OUT/scanimage"
# the drivers' own settings; the app writes dll.conf itself, with only the driver it needs
for d in $DRIVERS; do if [ -f "backend/$d.conf" ]; then cp "backend/$d.conf" "$ROOT/vendor/sane/conf/"; fi; done
# these texts travel with every copy of the program
L="$ROOT/vendor/sane/licences"; mkdir -p "$L"
cp LICENSE "$L/SANE.txt"; cp COPYING "$L/GNU General Public License 2.txt"
cp "$WORK/libusb/COPYING" "$L/libusb.txt"; cp "$WORK/jpeg/README" "$L/Independent JPEG Group.txt"
if otool -L "$OUT/scanimage" | tail -n +2 | grep -vE '^[[:space:]]*/(usr/lib|System)/'; then
  echo "scanimage links a library outside macOS" >&2; exit 1
fi
rm -rf "$WORK"
