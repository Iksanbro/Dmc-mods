#!/usr/bin/env bash
# Cross-compiles BuryTheLightAudio.dll with MinGW-w64 (Ubuntu: apt install g++-mingw-w64-x86-64-posix).
set -euo pipefail
cd "$(dirname "$0")"
OUT=${1:-build-mingw}
mkdir -p "$OUT/obj"
CC=x86_64-w64-mingw32-gcc
CXX=x86_64-w64-mingw32-g++
CFLAGS="-O2 -DNDEBUG"
for f in lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem lobject lopcodes lparser lstate lstring ltable ltm lundump lvm lzio; do
    $CC $CFLAGS -c third_party/lua/$f.c -o "$OUT/obj/$f.o"
done
$CC $CFLAGS -Isrc -Ithird_party/miniaudio -c src/audio_impl.c -o "$OUT/obj/audio_impl.o"
$CXX $CFLAGS -std=c++17 -Wall -Isrc -Ithird_party -Ithird_party/lua -Ithird_party/miniaudio \
    -c src/music_engine.cpp -o "$OUT/obj/music_engine.o"
$CXX $CFLAGS -std=c++17 -Wall -Isrc -Ithird_party -Ithird_party/lua -Ithird_party/miniaudio \
    -c src/plugin.cpp -o "$OUT/obj/plugin.o"
$CXX -shared -o "$OUT/BuryTheLightAudio.dll" "$OUT"/obj/*.o \
    -static -static-libgcc -static-libstdc++ -s -Wl,--gc-sections
echo "built $OUT/BuryTheLightAudio.dll"
