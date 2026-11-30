#!/bin/sh
# Assembles the game folder the port reads (pc/, edit/, physx/) from YOUR OWN copy of Mafia II (2010):
#   - Steam Classic: the Windows depots downloaded with the Steam console (download_depot 50130 50131..50134, 50158),
#     found inside Steam's bundle on macOS, or any folder with them merged;
#   - GOG: the installed game folder.
# Files are cloned (APFS: no extra space). PhysX 2.8.3 comes from the installer the game ships (3rd/ or Redist/).
# Nothing is patched; the exe stays as it is (re/builds.txt says which builds start).
#   apple/assemble-game.sh [source] [out]      defaults: Steam's app_50130 depots, ~/mafia2-re-data/game
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
DATA=${MAFIA2RE_DATA:-$HOME/mafia2-re-data}
STEAM_CONTENT="$HOME/Library/Application Support/Steam/Steam.AppBundle/Steam/Contents/MacOS/steamapps/content/app_50130"
SRC=${1:-$STEAM_CONTENT}
OUT=${2:-$DATA/game}
mkdir -p "$OUT"
if [ -d "$SRC/depot_50134" ]; then  # Steam Classic depots: merge them
    for d in 50131 50132 50133 50158 50134; do
        [ -d "$SRC/depot_$d" ] || { echo "missing depot $d in $SRC (Steam console: download_depot 50130 $d)"; exit 1; }
        cp -cR "$SRC/depot_$d/" "$OUT/"
    done
    # language depots (Steam console: download_depot 50130 <id>): English 50154 + 50159, Russian 50157 + 50135, ...
    for d in "$SRC"/depot_*; do
        case "$(basename "$d")" in depot_50131|depot_50132|depot_50133|depot_50134|depot_50158) continue ;; esac
        echo "language/extra depot: $(basename "$d")"
        cp -cR "$d/" "$OUT/"
    done
    rm -f "$OUT/installscript.vdf"
else
    cp -cR "$SRC/" "$OUT/"
fi
[ -f "$OUT/pc/mafia2.exe" ] && [ -d "$OUT/pc/sds" ] && [ -d "$OUT/edit" ] || { echo "$OUT: no pc/mafia2.exe, pc/sds or edit"; exit 1; }
mkdir -p "$OUT/physx"
MSI=$(find "$OUT" -maxdepth 3 -iname "PhysX_9.10.0513_SystemSoftware.msi" | head -1)
[ -n "$MSI" ] || { echo "no PhysX_9.10.0513_SystemSoftware.msi in the game (3rd/ or Redist/)"; exit 1; }
"$DATA/venv/bin/python" -I apple/tools/extract_physx.py "$MSI" "$OUT/physx"
for f in APEX_release APEX_Clothing APEX_Destructible APEX_Emitter APEX_IOFX APEX_Particles; do
    cp -c "$OUT/pc/$f.dll" "$OUT/physx/"
done
mkdir -p "$DATA/physx" && cp -c "$OUT/physx/"*.dll "$DATA/physx/"  # the macOS build reads them there
have=$(shasum -a 256 "$OUT/pc/mafia2.exe" | cut -d' ' -f1)
build=$(awk -v h="$have" '$1 == h {print $2}' re/builds.txt)
echo "game folder: $OUT ($(du -sh "$OUT" | cut -f1)), mafia2.exe build: ${build:-unknown ($have)}"
