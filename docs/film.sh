#!/bin/bash
# Makes docs/images/film.webp (60 pictures a second) and docs/images/film-small.webp (30, for the update window).
# Needs "brew install webp", and a release build: swift build -c release
#
# Do not use img2webp for this film. In lossy mode it skips small color changes, so in a slow fade the old picture
# stays and shines through the new one. Here each frame has the full area that changed.
set -euo pipefail
cd "$(dirname "$0")/.."

work=$(mktemp -d "${TMPDIR:-/tmp}/clauds-film.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/big" "$work/small"

CS_FILM=60 .build/release/Clauds --render-demo "$work/big" >/dev/null
sips -z 400 640 "$work"/big/f*[02468].png --out "$work/small" >/dev/null
swiftc -O docs/film-areas.swift -o "$work/areas"

# make <folder with pictures> <milliseconds for each> <quality> <result>
make() {
  mkdir "$1/webp"
  "$work/areas" "$1"/f*.png > "$1/areas.txt"
  # Each line: number, picture, how many times, x, y, width, height.
  # shellcheck disable=SC2016
  xargs -P 6 -L 1 sh -c \
    'cwebp -quiet -q "$1" -m 6 -sharp_yuv -crop "$5" "$6" "$7" "$8" "$3" -o "$0/$2.webp"' "$1/webp" "$3" < "$1/areas.txt"
  local frames=() number times x y
  while read -r number _ times x y _; do
    # No blend and no disposal: the frame replaces its area, and the rest stays.
    frames+=(-frame "$1/webp/$number.webp" "+$((times * $2))+$x+$y+0-b")
  done < "$1/areas.txt"
  webpmux "${frames[@]}" -loop 0 -o "$4" 2> "$work/log" || { cat "$work/log" >&2; return 1; }
}
make "$work/big" 17 72 docs/images/film.webp
make "$work/small" 33 76 docs/images/film-small.webp
ls -l docs/images/film.webp docs/images/film-small.webp
