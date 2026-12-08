#!/bin/sh
# From the user's own GOG copy of Mafia II to the iOS libraries: checks pc/mafia2.exe, exports the function lists with
# Ghidra (headless), generates the C code of the exe, PhysX and APEX, and builds libmafia2core.a + libmafia2game.a.
# Nothing from the game ends up in the repository (build/ and re/decomp/ are ignored).
#
#   GHIDRA_HOME=/path/to/ghidra apple/prepare-game.sh <game dir with pc/> <physx dir with PhysXCore_283.dll...> [ios|iossim|macos]
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
GAME=${1:?game folder (the one with pc/ and edit/)}
PHYSX=${2:?folder with PhysXCore_283.dll, NxCooking_283.dll and the APEX dlls}
P=${3:-ios}
DATA=${MAFIA2RE_DATA:-$HOME/mafia2-re-data}
PY=$DATA/venv/bin/python
# Known builds: re/builds.txt. The GOG build is supported. The Steam Classic build can be analysed, generated and
# built (STEAM_ANALYSIS=1) - the same code at the same addresses - but it does not start: its entry point runs Steam's
# DRM handshake, which the port does not emulate or bypass (main.cpp stops there with an explanation).
have=$(shasum -a 256 "$GAME/pc/mafia2.exe" | cut -d' ' -f1)
profile=$(awk -v h="$have" '$1 == h {print $2}' re/builds.txt)
case "$profile" in
    gog|gog-galaxy) ;;
    steam-classic)
        [ "${STEAM_ANALYSIS:-0}" = 1 ] || { echo "Steam Classic build: it builds, but stops at start on Steam's DRM (re/builds.txt). STEAM_ANALYSIS=1 to build it anyway."; exit 1; }
        echo "Steam Classic build: analysis build only, it will not start (Steam DRM handshake at the entry point)" ;;
    *) echo "unknown build of pc/mafia2.exe (sha256 $have); known builds: re/builds.txt"; exit 1 ;;
esac
export MAFIA2RE_EXE="$GAME/pc/mafia2.exe" MAFIA2RE_PHYSXCORE="$PHYSX/PhysXCore_283.dll"
# the recompiler configs (tools/recomp/*.py) read these image paths
for n in nxcooking:NxCooking_283 apex_release:APEX_release apex_clothing:APEX_Clothing apex_destructible:APEX_Destructible \
         apex_emitter:APEX_Emitter apex_iofx:APEX_IOFX apex_particles:APEX_Particles; do
    var=$(echo "MAFIA2RE_${n%%:*}" | tr a-z A-Z); f=$(ls "$PHYSX" | grep -i "^${n#*:}.dll$" | head -1 || true)
    [ -n "$f" ] && export "$var=$PHYSX/$f"
done
export_functions() {  # image, output csv
    [ -s "$2" ] && return
    : "${GHIDRA_HOME:?set GHIDRA_HOME to a Ghidra install (analyzeHeadless exports the function list once)}"
    mkdir -p "$(dirname "$2")" build/ghidra
    "$GHIDRA_HOME/support/analyzeHeadless" build/ghidra m2 -import "$1" -overwrite -scriptPath tools/ghidra \
        -postScript ExportFunctions.java "$ROOT/$2" -deleteProject >/dev/null
}
sh apple/export-functions.sh "$GAME" "$PHYSX"
# Entries Ghidra missed (vtables, callbacks, CRT tables): without them such functions are not generated at all.
for c in game physxcore nxcooking apex_release apex_clothing apex_destructible apex_emitter apex_iofx apex_particles; do
    RECOMP_CONFIG=tools/recomp/$c.py "$PY" -I third_party/x86recomp/tools/data_entries.py
done
mkdir -p build/recomp/all
PATH="$DATA/venv/bin:$PATH" sh tools/regen_main.sh
PATH="$DATA/venv/bin:$PATH" sh tools/regen_main.sh  # the first run discovers more entries (README: run it twice)
PATH="$DATA/venv/bin:$PATH" sh tools/regen_extra.sh
make -C src/native PLATFORM=$P APPLE_DEPS="$DATA/$P" DXVK="$DATA/src/dxvk" -j"$(sysctl -n hw.ncpu)"
echo "done: build/$P (open apple/ios/MafiaII.xcodeproj, or run build/macos/mafia2-native <game dir>)"
