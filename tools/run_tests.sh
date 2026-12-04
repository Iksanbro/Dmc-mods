#!/usr/bin/env bash
# Runs every offline test:
#   1. engine: sample-accurate loops/jumps on the bar grid, no clicks, pause (synthetic 150 BPM track)
#   2. plugin ABI: the plugin (with its own Lua copy) driven from a host that owns another Lua copy
#   3. controller: the REFramework script against a mock DMC5 world (Dante / Vergil / retry / pause ...)
#   4. end-to-end: real plugin + real script + mock world, real-time playback on a null audio device
#   5. Windows build of the DLL (MinGW), if the cross compiler is installed
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
B="${BUILD_DIR:-$(mktemp -d)}"
P="$ROOT/plugin"
mkdir -p "$B/hostlua" "$B/pluginlua" "$B/out" "$B/e2e/reframework/data/BuryTheLight"
LUA_CORE="lapi lcode lctype ldebug ldo ldump lfunc lgc llex lmem lobject lopcodes lparser lstate lstring ltable ltm lundump lvm lzio"
LUA_ALL="$LUA_CORE lauxlib lbaselib lcorolib ldblib linit liolib lmathlib loadlib loslib lstrlib ltablib lutf8lib"

echo "== building"
for f in $LUA_ALL; do gcc -O1 -fPIC -c "$P/third_party/lua/$f.c" -o "$B/hostlua/$f.o"; done
for f in $LUA_CORE; do gcc -O2 -fPIC -fvisibility=hidden -c "$P/third_party/lua/$f.c" -o "$B/pluginlua/$f.o"; done
gcc -O2 -fPIC -I"$P/src" -I"$P/third_party/miniaudio" -c "$P/src/audio_impl.c" -o "$B/audio_impl.o"
gcc -O2 -fPIC -fvisibility=hidden -DBTL_NULL_BACKEND -I"$P/src" -I"$P/third_party/miniaudio" -c "$P/src/audio_impl.c" -o "$B/audio_impl_null.o"
g++ -O2 -std=c++17 -Wall -Wextra -I"$P/src" -I"$P/third_party/miniaudio" "$P/src/music_engine.cpp" "$P/tests/offline_test.cpp" \
    "$B/audio_impl.o" -o "$B/offline_test" -lpthread -ldl -lm
g++ -O2 -fPIC -fvisibility=hidden -std=c++17 -DBTL_NULL_BACKEND -I"$P/src" -I"$P/third_party" -I"$P/third_party/lua" \
    -I"$P/third_party/miniaudio" -shared "$P/src/plugin.cpp" "$P/src/music_engine.cpp" "$B/audio_impl_null.o" \
    "$B"/pluginlua/*.o -o "$B/libbtl.so" -Wl,-Bsymbolic -lpthread -ldl -lm
gcc -O1 -I"$P/third_party/lua" -I"$P/third_party" "$P/tests/native/host.c" "$B"/hostlua/*.o -o "$B/host" -ldl -lm 2>/dev/null
gcc -O1 -I"$P/third_party/lua" "$ROOT/mod-tests/runlua.c" "$B"/hostlua/*.o -o "$B/runlua" -ldl -lm 2>/dev/null

echo "== 1. engine"
"$B/offline_test" "$B/out" | tail -n 3
echo "== 2. plugin ABI (two Lua copies, one lua_State)"
(cd "$B/out" && "$B/host" "$B/libbtl.so" "$P/tests/wine/smoke.lua" | tail -n 2)
echo "== 3. controller"
(cd "$ROOT/mod-tests" && "$B/runlua" test_controller.lua "$ROOT/mod/reframework/autorun/BuryTheLight_M19.lua")
echo "== 4. end-to-end"
ffmpeg -loglevel error -y -f lavfi -i "sine=frequency=330:sample_rate=44100:duration=583" -ac 2 \
    "$B/e2e/reframework/data/BuryTheLight/bury_the_light.wav"
(cd "$B/e2e" && BTL_SCRIPT="$ROOT/mod/reframework/autorun/BuryTheLight_M19.lua" BTL_TESTS="$ROOT/mod-tests" \
    "$B/host" "$B/libbtl.so" "$ROOT/mod-tests/test_e2e.lua" | tail -n 8)
if command -v x86_64-w64-mingw32-g++ >/dev/null; then
    echo "== 5. Windows DLL (MinGW)"
    "$P/build_mingw.sh" "$B/mingw" | tail -n 1
fi
echo "ALL OK"
