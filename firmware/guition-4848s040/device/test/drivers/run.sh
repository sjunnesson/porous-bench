#!/usr/bin/env bash
# AppStore.h, screen.qr and the touch driver on a Mac:  ./run.sh [libdeps] [codes.txt]
# libdeps: a built project's library folder with Resident, Esp32Lua and QRCode in it (default: this
# device's). codes.txt: where to write the codes drawn, each as its text, its size and its rows.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd) dev=$(cd "$here/../.." && pwd)
deps="${1:-$dev/.pio/libdeps/guition-4848}"
lua="$deps/Esp32Lua/src" resident="$deps/resident/src" qr="$deps/QRCode/src"
[ -f "$lua/lua/lua.h" ] && [ -f "$resident/ResidentDriver.h" ] && [ -f "$qr/qrcode.c" ] || { echo "no Resident, Esp32Lua and QRCode under $deps: build the firmware once, or name a libdeps folder" >&2; exit 2; }
b="${TMPDIR:-/tmp}/bench-drivers"; rm -rf "$b"; mkdir -p "$b/lua" "$b/src"
(cd "$b/lua" && find "$lua/lua" -name '*.c' ! -name lua.c ! -name luac.c -print0 | xargs -0 -P 8 -n 6 clang -c -O1 -w && ar rcs ../liblua.a ./*.o)
for f in AppStore.h BootGuard.h Bus.h ScreenDriver.h ScreenDriver.cpp TouchDriver.h TouchDriver.cpp; do cp "$dev/lib/drivers/src/$f" "$b/src/"; done
san=(-g -O1 -fsanitize=address,undefined -fno-sanitize-recover=undefined)
clang -c -std=gnu17 -w "${san[@]}" "$qr/qrcode.c" -o "$b/qrcode.o"
clang++ -std=c++20 -w "${san[@]}" -I"$here/stubs" -I"$b/src" -I"$resident" -I"$lua" -I"$qr" \
  "$here/drivers.cpp" "$b/src/ScreenDriver.cpp" "$b/src/TouchDriver.cpp" "$b/qrcode.o" "$b/liblua.a" -o "$b/drivers"
"$b/drivers" ${2:+"$2"}
