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
want=$(cut -d' ' -f1 re/target.sha256)
have=$(shasum -a 256 "$GAME/pc/mafia2.exe" | cut -d' ' -f1)
[ "$want" = "$have" ] || { echo "pc/mafia2.exe is not the GOG build this port targets (sha256 $have)"; exit 1; }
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
export_functions "$MAFIA2RE_EXE" re/decomp/functions.csv
for c in tools/recomp/physxcore.py tools/recomp/nxcooking.py tools/recomp/apex_*.py; do
    i=$(basename $c .py)
    img=$(eval echo \${MAFIA2RE_$(echo $i | tr a-z A-Z):-})
    [ -n "$img" ] && export_functions "$img" re/decomp/$i/functions.csv
done
mkdir -p build/recomp/all
PATH="$DATA/venv/bin:$PATH" sh tools/regen_main.sh
PATH="$DATA/venv/bin:$PATH" sh tools/regen_main.sh  # the first run discovers more entries (README: run it twice)
PATH="$DATA/venv/bin:$PATH" sh tools/regen_extra.sh
make -C src/native PLATFORM=$P DXVK="$DATA/src/dxvk" -j"$(sysctl -n hw.ncpu)"
echo "done: build/$P (open apple/ios/MafiaII.xcodeproj, or run build/macos/mafia2-native <game dir>)"
