#!/bin/sh
# Ghidra (headless) function lists for the recompiler: mafia2.exe -> re/decomp/functions.csv, the PhysX and APEX DLLs
# -> re/decomp/<image>/functions.csv (tools/ghidra/ExportFunctions.java). Skips lists that already exist. The DLLs run
# three at a time next to the exe, which takes longest. Progress: build/ghidra/<image>.log
#   apple/export-functions.sh <game dir> <physx dir>
set -u
cd "$(dirname "$0")/.."
ROOT=$(pwd)
GAME=${1:-$HOME/mafia2-re-data/game}
PHYSX=${2:-$HOME/mafia2-re-data/physx}
DATA=${MAFIA2RE_DATA:-$HOME/mafia2-re-data}
GHIDRA=${GHIDRA_HOME:-$(ls -d "$DATA"/tools/ghidra_*_PUBLIC 2>/dev/null | tail -1)}
export JAVA_HOME=${JAVA_HOME:-$DATA/tools/jdk/Contents/Home}
mkdir -p build/ghidra
one() {  # image, csv, memory
    [ -s "$2" ] && { echo "$(basename "$1"): already exported"; return; }
    mkdir -p "$(dirname "$2")" "build/ghidra/p_$(basename "$1")"
    start=$(date +%s)
    if GHIDRA_HEADLESS_MAXMEM=$3 "$GHIDRA/support/analyzeHeadless" "build/ghidra/p_$(basename "$1")" m2 -import "$1" -overwrite \
        -scriptPath "$ROOT/tools/ghidra" -postScript ExportFunctions.java "$ROOT/$2" -deleteProject \
        > "build/ghidra/$(basename "$1").log" 2>&1; then
        if [ -s "$2" ]; then echo "$(basename "$1"): $(($(wc -l < "$2") - 1)) functions, $(( $(date +%s) - start ))s"
        else echo "$(basename "$1"): FAILED: Ghidra produced no CSV (build/ghidra/$(basename "$1").log)"; return 1; fi
    else
        echo "$(basename "$1"): FAILED: Ghidra exited with an error (build/ghidra/$(basename "$1").log)"
        tail -40 "build/ghidra/$(basename "$1").log"
        return 1
    fi
}
pids=""
one "$GAME/pc/mafia2.exe" re/decomp/functions.csv 10G &
pids="$pids $!"
for i in physxcore:PhysXCore_283 nxcooking:NxCooking_283 apex_release:APEX_release apex_clothing:APEX_Clothing \
         apex_destructible:APEX_Destructible apex_emitter:APEX_Emitter apex_iofx:APEX_IOFX apex_particles:APEX_Particles; do
    while [ "$(jobs -p | wc -l)" -ge 4 ]; do sleep 2; done
    one "$PHYSX/${i#*:}.dll" "re/decomp/${i%%:*}/functions.csv" 3G &
    pids="$pids $!"
done
status=0
for pid in $pids; do wait "$pid" || status=1; done
[ "$status" -eq 0 ] || exit 1
echo "export done"
