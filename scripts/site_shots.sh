#!/bin/sh
# Make the website's copies of the store screenshots: one 1280px-wide WebP per committed PNG.
# usage: site_shots.sh <png folder> <output folder>
# The output folder is emptied first: the factory publishes every file in it, so it must hold nothing else.
set -eu
src=${1:?usage: site_shots.sh <png folder> <output folder>}
out=${2:?usage: site_shots.sh <png folder> <output folder>}
command -v cwebp >/dev/null 2>&1 || { echo "FAIL: cwebp not found (brew install webp)"; exit 1; }
set -- "$src"/*.png
[ -e "$1" ] || { echo "FAIL: no PNGs in $src"; exit 1; }
rm -rf "$out"
mkdir -p "$out"
for png in "$@"; do
  name=$(basename "$png" .png)
  cwebp -quiet -q 85 -resize 1280 0 "$png" -o "$out/$name.webp" || { echo "FAIL: cwebp could not convert $png"; exit 1; }
done
ls -1 "$out"
