#!/bin/sh
# Builds and runs the runtime bring-up test on macOS arm64 (apple/tests/runtime_smoke.cpp): the host objects from
# src/native (make PLATFORM=macos), the recompiled test image, DXVK/SDL2 from apple/build-deps.sh.
# Usage: apple/tests/run_runtime_smoke.sh [--no-graphics]
set -e
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
DEPS=${APPLE_DEPS:-$HOME/mafia2-re-data/macos}
DXVK_SRC=${DXVK_SRC:-$HOME/mafia2-re-data/src/dxvk}
PY=${PYTHON:-$HOME/mafia2-re-data/venv/bin/python}
OUT=build/apple/rt
mkdir -p $OUT
$PY -I apple/tests/make_test_pe.py $OUT >/dev/null
(cd $OUT && $PY -I "$ROOT/third_party/x86recomp/tools/recomp.py" --config recomp_test.py --functions all --out gen.c >/dev/null)
GUEST_BASE=${GUEST_BASE:-0x8000000000}
if [ "$GUEST_BASE" = dynamic ]; then GB=-DRECOMP_GUEST_BASE_DYNAMIC; else GB=-DRECOMP_GUEST_BASE=${GUEST_BASE}ull; fi
# the host objects bake the guest base in: rebuild them when it changes
if [ "$(cat build/macos/.guest_base 2>/dev/null)" != "$GUEST_BASE" ]; then rm -f build/macos/*.o; mkdir -p build/macos; echo "$GUEST_BASE" > build/macos/.guest_base; fi
# every host object (the game binary links them the same way; it only lacks the game's generated code here)
make -s -C src/native PLATFORM=macos GUEST_BASE=$GUEST_BASE DXVK="$DXVK_SRC" -j8 -k >/dev/null 2>&1 || true
SDK=$(xcrun --sdk macosx --show-sdk-path)
CFL="-arch arm64 -isysroot $SDK -mmacosx-version-min=13.0 -mcpu=apple-m1 -include src/native/darwin_compat.h"
INC="-Ithird_party/x86recomp/runtime -I$DXVK_SRC/include/native/directx -I$DXVK_SRC/include/native/windows -I$DXVK_SRC/include/native/wsi -I$DEPS/include"
DEF="-DRECOMP_FLAT_MEMORY $GB -fsigned-char"
clang $CFL $DEF -DRECOMP_TSO -std=c11 -O2 -w -fno-strict-aliasing -fwrapv -fno-delete-null-pointer-checks $INC -c $OUT/gen.c -o $OUT/gen.o
clang++ $CFL $DEF -std=c++17 -O1 -g -w $INC -Dmain=m2_host_main -c src/native/main.cpp -o $OUT/host_main.o
clang++ $CFL $DEF -std=c++17 -O1 -g -w $INC -c apple/tests/runtime_smoke.cpp -o $OUT/runtime_smoke.o
clang++ $CFL $DEF -std=c++17 -O1 -w $INC -DM2_WEAK_physxcore -DM2_WEAK_nxcooking -DM2_WEAK_apex_release -DM2_WEAK_apex_clothing -DM2_WEAK_apex_destructible -DM2_WEAK_apex_emitter -DM2_WEAK_apex_iofx -DM2_WEAK_apex_particles -c src/native/apple_weak_tables.cpp -o $OUT/weak_tables.o  # no PhysX/APEX in the test
HOST_OBJS="$OUT/weak_tables.o $(ls build/macos/*.o | grep -v -e '/main.o$' -e '/recomp_stub_table.o$' -e '/apple_weak_tables.o$')"
DXVK_B=$DEPS/dxvk
clang++ -arch arm64 -isysroot $SDK -mmacosx-version-min=13.0 -o $OUT/runtime_smoke $OUT/runtime_smoke.o $OUT/host_main.o $OUT/gen.o $HOST_OBJS \
  $DXVK_B/src/d3d9/libdxvk_d3d9_static.a $DXVK_B/src/dxso/libdxso.a $DXVK_B/src/dxvk/libdxvk.a $DXVK_B/src/spirv/libspirv.a \
  $DXVK_B/src/vulkan/libvkcommon.a $DXVK_B/src/wsi/libwsi.a $DXVK_B/src/util/libutil.a $DXVK_B/subprojects/libdisplay-info/libdisplay-info.a \
  $DEPS/lib/libSDL2.a -framework Foundation -framework Metal -framework QuartzCore -framework IOSurface -framework CoreAudio \
  -framework AudioToolbox -framework AVFoundation -framework GameController -framework CoreHaptics -framework CoreFoundation \
  -framework CoreGraphics -framework CoreMotion -framework IOKit -framework Cocoa -framework Carbon -framework ForceFeedback \
  -liconv -Wl,-export_dynamic 2>&1 | grep -v "built for newer" || true
cd $OUT
SDL_VULKAN_LIBRARY=${SDL_VULKAN_LIBRARY:-$HOME/mafia2-re-data/src/MoltenVK/MoltenVK/dylib/macOS/libMoltenVK.dylib} \
  DXVK_LOG_LEVEL=${DXVK_LOG_LEVEL:-warn} ./runtime_smoke test.exe "$@"
