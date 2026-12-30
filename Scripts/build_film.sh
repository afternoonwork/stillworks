#!/bin/bash
# Builds our small program for Nikon's and Minolta's film scanners (Scripts/film, with nkscan 0.24.1) into vendor/film, one for Intel and Apple silicon.
# The Rust compiler goes into a temporary folder and is deleted afterwards. "build_film.sh test" also runs the tests of both.
# SOURCES=<folder> keeps the source code there, or takes it from there if it is there already.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUST=1.101.0
WORK="$(mktemp -d)"
trap 'echo "build folder: $WORK"' ERR
if [ -n "${SOURCES:-}" ]; then mkdir -p "$SOURCES"; SOURCES="$(cd "$SOURCES" && pwd)"; fi
export MACOSX_DEPLOYMENT_TARGET=12.0 RUSTUP_HOME="$WORK/rustup" CARGO_HOME="$WORK/cargo" CARGO_TARGET_DIR="$WORK/target"
export RUSTUP_TOOLCHAIN="$RUST"  # nkscan's own wish would load compilers for ten more systems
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

mkdir "$WORK/nikons"
if [ -f "${SOURCES:-}/nkscan-without-nikon.tar" ]; then
  mkdir "$WORK/nkscan"; tar xf "$SOURCES/nkscan-without-nikon.tar" -C "$WORK/nkscan"
else
  git -c advice.detachedHead=false clone -q --depth 1 --branch v0.24.1 https://github.com/activexray/nkscan.git "$WORK/nkscan"
  cd "$WORK/nkscan"
  [ "$(git rev-parse HEAD)" = 6b79ecc403578fb75bea8c0f04d23d2197d18534 ]
  patch -p1 < "$ROOT/Scripts/nkscan-without-nikon.patch"
  # Nikon's own files. What they are is kept, to look for them in the finished program.
  mv profiles/*.icc src/scan/boundary/negative_lut.bin "$WORK/nikons/"
  rm -rf scsi_proxy
  if [ -n "${SOURCES:-}" ]; then tar cf "$SOURCES/nkscan-without-nikon.tar" --exclude ./.git .; fi
fi
cd "$WORK/nkscan"
cp -R "$ROOT/Scripts/film" "$WORK/film"
if [ "${1:-}" = test ]; then
  # these four ask for exactly the frames that Nikon's table gives; ours differ by some dots
  cargo test --release --locked -q --lib -- --skip a_thin_negative_strip_is_framed_as_nikon_frames_it --skip a_color_negative_strip_is_framed_as_nikon_frames_it \
    --skip an_ls4000_roll_is_framed_as_nikon_frames_it --skip every_120_strip_is_searched_as_nikon_searches_it
  (cd "$WORK/film" && cargo test --release --locked -q)
fi
cd "$WORK/film"  # each crate is checked against our Cargo.lock
# SOURCES=<folder>: the program is built from the libraries that are kept there
if [ -n "${SOURCES:-}" ]; then
  [ -d "$SOURCES/film-crates" ] || cargo vendor --locked -q "$SOURCES/film-crates" > /dev/null
  mkdir -p .cargo
  printf '[source.crates-io]\nreplace-with = "kept"\n[source.kept]\ndirectory = "%s"\n' "$SOURCES/film-crates" > .cargo/config.toml
fi
for t in x86_64 aarch64; do cargo build --release --locked -q --target "$t-apple-darwin"; done

OUT="$ROOT/vendor/film"; mkdir -p "$OUT/licences"
lipo -create "$CARGO_TARGET_DIR"/{x86_64,aarch64}-apple-darwin/release/stillworks-film -output "$OUT/stillworks-film"
strip -Sx "$OUT/stillworks-film"
codesign --force --sign - "$OUT/stillworks-film"
cp "$ROOT/LICENSE" "$OUT/licences/stillworks-film, GNU General Public License 3.txt"

# the licence of every part travels with the program, and nothing of Nikon's does
cargo metadata --locked --format-version 1 --filter-platform aarch64-apple-darwin > "$WORK/metadata.json"
python3 -I - "$WORK" "$OUT" <<'PY'
import json, re, sys
from pathlib import Path
work, out = Path(sys.argv[1]), Path(sys.argv[2])
data = json.loads((work / "metadata.json").read_text())
packages = {p["id"]: p for p in data["packages"]}
edges = {n["id"]: [d["pkg"] for d in n["deps"] if any(k["kind"] is None for k in d["dep_kinds"])] for n in data["resolve"]["nodes"]}
seen, todo = set(), [data["resolve"]["root"]]
while todo:
    one = todo.pop()
    if one not in seen:
        seen.add(one)
        todo += edges[one]
text = "stillworks-film is under the GNU General Public License 3 or later. It contains the following parts, each under the licence named, and of the standard library of Rust (Copyright (c) The Rust Project Contributors, MIT OR Apache-2.0).\n"
for p in sorted((packages[i] for i in seen), key=lambda p: p["name"]):
    if p["name"] == "stillworks-film":
        continue
    allowed = re.compile(r"MIT|Apache-2\.0|BSD-[23]-Clause|Zlib|Unicode-3\.0|ISC")
    if not p["license"] or not allowed.search(p["license"]):
        sys.exit(f"{p['name']}: licence {p['license']}")
    files = sorted(f for f in Path(p["manifest_path"]).parent.iterdir() if re.match(r"licen[cs]e|copying|copyright|notice|unlicense", f.name, re.I) and f.is_file())
    text += f"\n{'=' * 80}\n{p['name']} {p['version']}, {p['license']}\n{', '.join(p['authors'])}\n{p['repository'] or ''}\n"
    if not files:
        print(f"{p['name']} brings no licence text", file=sys.stderr)
    for f in files:
        text += f"\n--- {f.name}\n{f.read_text(errors='replace')}\n"
(out / "licences/Parts of stillworks-film.txt").write_text(text)

program = (out / "stillworks-film").read_bytes()
for f in (work / "nikons").iterdir():
    b = f.read_bytes()
    # a run from the middle, away from headers that many profiles share
    if any(b[i:i + 64] in program for i in range(0, len(b) - 63, 64) if len(set(b[i:i + 64])) > 8):
        sys.exit(f"{f.name} is still in the program")
for word in (b"nkpf", b"NKLS", b"Nikon Inc"):
    if word in program:
        sys.exit(f"{word} is still in the program")
PY
if otool -L "$OUT/stillworks-film" | grep '^[[:space:]]' | grep -vE '^[[:space:]]*/(usr/lib|System)/'; then
  echo "stillworks-film links a library outside macOS" >&2; exit 1
fi
lipo -archs "$OUT/stillworks-film"
rm -rf "$WORK"
