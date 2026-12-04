#!/usr/bin/env bash
# Builds the plugin with MinGW and packs the ready-to-install mod into dist/BuryTheLight_M19.zip
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="${BUILD_DIR:-$ROOT/plugin/build-mingw}"
"$ROOT/plugin/build_mingw.sh" "$BUILD"
cp "$BUILD/BuryTheLightAudio.dll" "$ROOT/mod/reframework/plugins/BuryTheLightAudio.dll"
mkdir -p "$ROOT/dist"
rm -f "$ROOT/dist/BuryTheLight_M19.zip"
(cd "$ROOT/mod" && zip -qr -X "$ROOT/dist/BuryTheLight_M19.zip" modinfo.ini reframework)
echo "packed $ROOT/dist/BuryTheLight_M19.zip"
unzip -l "$ROOT/dist/BuryTheLight_M19.zip"
