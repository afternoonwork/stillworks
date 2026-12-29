#!/bin/bash
# Builds plenka 0.5.0, the film driver for the Epson V600, into vendor/plenka, one program for Intel and Apple silicon.
# The Rust compiler goes into a temporary folder and is deleted afterwards.
# SOURCES=<folder> keeps the source code there, or takes it from there if it is there already.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUST=1.101.0
WORK="$(mktemp -d)"
trap 'echo "build folder: $WORK"' ERR
if [ -n "${SOURCES:-}" ]; then mkdir -p "$SOURCES"; SOURCES="$(cd "$SOURCES" && pwd)"; fi
export MACOSX_DEPLOYMENT_TARGET=14.0 RUSTUP_HOME="$WORK/rustup" CARGO_HOME="$WORK/cargo" CARGO_TARGET_DIR="$WORK/target"
export RUSTFLAGS="--remap-path-prefix=$WORK=/build"

fetch() { # file url sha256
  curl -fsSL "$2" -o "$WORK/$1"
  echo "$3  $WORK/$1" | shasum -a 256 -c -
}
case "$(uname -m)" in
  arm64) fetch rustup-init https://static.rust-lang.org/rustup/archive/1.29.4/aarch64-apple-darwin/rustup-init 217d1f3386b158fa54c14e234bf59b060abfb955d511e2603e94ace0467796f8 ;;
  *) fetch rustup-init https://static.rust-lang.org/rustup/archive/1.29.4/x86_64-apple-darwin/rustup-init f97e49b1b02ec47930267463c8f1167971e1cef8b664ef98eabb891cdd420d40 ;;
esac
chmod +x "$WORK/rustup-init"
"$WORK/rustup-init" -y -q --no-modify-path --profile minimal --default-toolchain "$RUST" --target x86_64-apple-darwin --target aarch64-apple-darwin
export PATH="$CARGO_HOME/bin:$PATH"

# the crates of the release, each checked against plenka's Cargo.lock
if [ -f "${SOURCES:-}/plenka.tar" ]; then
  mkdir "$WORK/plenka"; tar xf "$SOURCES/plenka.tar" -C "$WORK/plenka"; cd "$WORK/plenka"
else
  git -c advice.detachedHead=false clone -q --depth 1 --branch v0.5.0 https://github.com/mathgl67/plenka.git "$WORK/plenka"
  cd "$WORK/plenka"
  [ "$(git rev-parse HEAD)" = 0515a21293f67f69a8ab928d159d5be5b8b4d96b ]
  if [ -n "${SOURCES:-}" ]; then git archive -o "$SOURCES/plenka.tar" HEAD; fi
fi
# SOURCES=<folder>: the program is built from the libraries that are kept there
if [ -n "${SOURCES:-}" ]; then
  [ -d "$SOURCES/plenka-crates" ] || cargo vendor --locked -q "$SOURCES/plenka-crates" > /dev/null
  mkdir -p .cargo
  printf '[source.crates-io]\nreplace-with = "kept"\n[source.kept]\ndirectory = "%s"\n' "$SOURCES/plenka-crates" > .cargo/config.toml
fi
patch -p1 < "$ROOT/Scripts/plenka-cancel.patch"
if [ "${1:-}" = test ]; then cargo test --locked -q -p plenka-drivers -p plenka-cli; fi
for t in x86_64 aarch64; do cargo build --release --locked -q -p plenka-cli --target "$t-apple-darwin"; done

OUT="$ROOT/vendor/plenka"; mkdir -p "$OUT/licences"
lipo -create "$CARGO_TARGET_DIR"/{x86_64,aarch64}-apple-darwin/release/plenka -output "$OUT/plenka"
strip -Sx "$OUT/plenka"
codesign --force --sign - "$OUT/plenka"
# these texts travel with every copy of the program
cp COPYING "$OUT/licences/plenka, GNU Lesser General Public License 2.1.txt"
python3 -I licenses/third-party.py "$OUT/licences/Parts of plenka.txt"
if otool -L "$OUT/plenka" | grep '^[[:space:]]' | grep -vE '^[[:space:]]*/(usr/lib|System)/'; then
  echo "plenka links a library outside macOS" >&2; exit 1
fi
lipo -archs "$OUT/plenka"
rm -rf "$WORK"
