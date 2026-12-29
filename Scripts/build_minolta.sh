#!/bin/bash
# Puts the film driver for Minolta's Elite 5400 and 5400 II into vendor/minolta, and a small Python for it into vendor/python.
# Nothing is installed: all of it is downloaded, checked and unpacked. Only libusb is built.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'echo "build folder: $WORK"' ERR
export MACOSX_DEPLOYMENT_TARGET=14.0

fetch() { # file url sha256
  curl -fsSL "$2" -o "$WORK/$1"
  echo "$3  $WORK/$1" | shasum -a 256 -c -
}
PYTHON=https://github.com/astral-sh/python-build-standalone/releases/download/20261215/cpython-3.13.18%2B20261215
PYPI=https://files.pythonhosted.org/packages
fetch python-x86_64 $PYTHON-x86_64-apple-darwin-install_only_stripped.tar.gz f42a1c210e73a27dcbecb5bafc0ef6733b5d9f2606c73fc714ecef3e3428cfc0
fetch python-arm64 $PYTHON-aarch64-apple-darwin-install_only_stripped.tar.gz d48c41b0e03bb060c3a87e18b00e4b1947671fb0286fa6c9066e1637f40c82c8
fetch numpy-x86_64 $PYPI/46/d7/44917202564d6234c82cdfc0c12cda57564d23cc0f68b909705179dc7716/numpy-2.6.0-cp313-cp313-macosx_14_0_x86_64.whl \
  df3b1ed0f1d91cf792c7c980a167815078ee3dac2380983eb63d86f3f2a172de
fetch numpy-arm64 $PYPI/5f/b5/200486dfe1a6c53046c47140eb52df47820ec40e0e15f698d2d0cc0e16f4/numpy-2.6.0-cp313-cp313-macosx_14_0_arm64.whl \
  fbc338f1c27a76fa66412bd5fb8673ed1e55294463dda15a49deaf59aeec2fa0
fetch pyusb $PYPI/28/b8/27e6312e86408a44fe16bd28ee12dd98608b39f7e7e57884a24e8f29b573/pyusb-1.3.1-py3-none-any.whl bf9b754557af4717fe80c2b07cc2b923a9151f5c08d17bdb5345dac09d6a0430
fetch libusb.tar https://github.com/libusb/libusb/releases/download/v1.0.30/libusb-1.0.30.tar.bz2 \
  fea36f34f9156400209595e300840767ab1a385ede1dc7ee893015aea9c6dbaf
checkout() { # folder url commit; git checks the content against the commit
  git init -q "$WORK/$1"
  git -C "$WORK/$1" fetch -q --depth 1 "$2" "$3"
  git -C "$WORK/$1" -c advice.detachedHead=false checkout -q "$3"
}
checkout dimage https://github.com/verysimples/dimage5400.git d7eef4db16a427172442d50b58fc7d3c5a3a9278
checkout pbs https://github.com/astral-sh/python-build-standalone.git e71e6429170678ded6b7c5033cb9a71254df6260  # only for the licences of Python's parts

NEW="$WORK/new"; mkdir -p "$NEW/licences"
for ARCH in x86_64 arm64; do
  mkdir "$WORK/libusb-$ARCH" "$WORK/unpack-$ARCH"
  tar xf "$WORK/python-$ARCH" -C "$WORK/unpack-$ARCH"
  P="$NEW/$ARCH"; mv "$WORK/unpack-$ARCH/python" "$P"
  # a name of its own: Stillworks ends a scan that a crash left behind, and must not end another program's Python
  mv "$P/bin/python3.13" "$WORK/program"; rm -rf "$P/bin" "$P/include" "$P/share"; mkdir "$P/bin"; mv "$WORK/program" "$P/bin/stillworks-python"
  L="$P/lib/python3.13"
  cp "$L/LICENSE.txt" "$NEW/licences/Python.txt"
  # what no scan needs
  find "$P/lib" -mindepth 1 -maxdepth 1 ! -name python3.13 -exec rm -rf {} +
  rm -rf "$L"/{site-packages/*,ensurepip,idlelib,tkinter,turtle*,test,pydoc_data,config-*,sqlite3,curses,_pyrepl,venv,lib2to3} \
    "$L"/lib-dynload/{_tkinter,_sqlite3,_curses,_curses_panel,_xxtestfuzz,xxsubtype,readline,_codecs_*,_dbm}.cpython-313-darwin.so
  unzip -q "$WORK/numpy-$ARCH" -d "$L/site-packages"; unzip -q "$WORK/pyusb" -d "$L/site-packages"
  find "$L/site-packages" -type d \( -name tests -o -name f2py \) -prune -exec rm -rf {} +
  find "$L/site-packages" \( -name '*.a' -o -name '*.pyi' -o -name '*.h' \) -delete
  tar xf "$WORK/libusb.tar" -C "$WORK/libusb-$ARCH" --strip-components=1
  (cd "$WORK/libusb-$ARCH" && CC="clang -arch $ARCH" ./configure -q --host="${ARCH/arm64/aarch64}-apple-darwin" --enable-shared --disable-static \
    --disable-dependency-tracking && make -s -j2) > "$WORK/libusb-$ARCH.log" 2>&1
  cp "$WORK/libusb-$ARCH/libusb/.libs/libusb-1.0.0.dylib" "$P/lib/libusb-1.0.dylib"
  strip -Sx "$P/lib/libusb-1.0.dylib"
done
S="$NEW/$(uname -m)/lib/python3.13/site-packages"
cp "$S"/numpy-*.dist-info/licenses/LICENSE.txt "$NEW/licences/numpy.txt"
cp "$S"/pyusb-*.dist-info/LICENSE "$NEW/licences/pyusb.txt"
cp "$WORK/libusb-x86_64/COPYING" "$NEW/licences/libusb.txt"
for n in bzip2 expat libffi liblzma libuuid mpdecimal openssl-3 zlib zlib-ng; do cp "$WORK/pbs/LICENSE.$n.txt" "$NEW/licences/Part of Python, $n.txt"; done

OUT="$WORK/minolta"; mkdir -p "$OUT/licences"
cp "$ROOT"/Scripts/minolta/{stillworks-minolta,libusb_package}.py "$OUT"
cp -R "$WORK/dimage/src/dimage5400" "$OUT/dimage5400"
cp "$WORK/dimage/LICENSE" "$OUT/licences/dimage5400 and stillworks-minolta, GNU General Public License 3.txt"

# Compiled ahead, because nothing may be written into the app later. Without the path of this folder.
RUN="$NEW/$(uname -m)/bin/stillworks-python"
for d in "$NEW"/{x86_64,arm64}/lib/python3.13 "$OUT"; do
  "$RUN" -I -m compileall -q -s "$d" -p stillworks --invalidation-mode unchecked-hash "$d"
done
find "$NEW" "$OUT" -type f \( -name '*.so' -o -name '*.dylib' -o -name stillworks-python \) -exec codesign --force --sign - {} + 2>/dev/null
if [ "${1:-}" = test ]; then "$RUN" -I -B "$ROOT/Scripts/minolta/test.py" "$OUT"; fi
mkdir -p "$ROOT/vendor"; rm -rf "$ROOT/vendor/python" "$ROOT/vendor/minolta"
mv "$NEW" "$ROOT/vendor/python"; mv "$OUT" "$ROOT/vendor/minolta"
du -sh "$ROOT/vendor/python" "$ROOT/vendor/minolta"
rm -rf "$WORK"
