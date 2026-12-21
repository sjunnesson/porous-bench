#!/usr/bin/env bash
# Lcd's canvas on a Mac, against a plain picture, at 480 and at 720 pixels square:  ./run.sh [libdeps]
# libdeps: a built project's library folder with Adafruit GFX and Resident in it (default: this device's).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) dev=$(cd "$here/../.." && pwd)
deps="${1:-$dev/.pio/libdeps/guition-4848}"
gfx="$deps/Adafruit GFX Library" resident="$deps/resident/src"
[ -f "$gfx/Adafruit_GFX.cpp" ] && [ -f "$resident/ResidentRenderTargets.h" ] || { echo "no Adafruit GFX and Resident under $deps: build the firmware once, or name a libdeps folder" >&2; exit 2; }
b="${TMPDIR:-/tmp}/bench-canvas"; mkdir -p "$b"
clang -c -w -DARDUINO=10800 -I"$here/stubs" "$gfx/glcdfont.c" -o "$b/glcdfont.o"
for panel in 480 720; do
  clang++ -std=c++20 -g -O1 -fsanitize=address,undefined -fno-sanitize-recover=undefined -w -DPANEL=$panel -DARDUINO=10800 \
    -I"$here/stubs" -I"$gfx" -I"$resident" -I"$dev/lib/drivers/src" \
    "$here/canvas.cpp" "$dev/lib/drivers/src/Lcd.cpp" "$gfx/Adafruit_GFX.cpp" "$b/glcdfont.o" -o "$b/canvas$panel"
  "$b/canvas$panel"
done
