#!/bin/sh
# The runtime test (apple/tests/runtime_smoke.cpp) as an iOS app: the same Xcode project, linked with the host objects,
# the test's SDL_main and the recompiled test image instead of the game. Results: Documents/runtime_smoke.txt.
# Usage: apple/tests/build_ios_smoke.sh [iossim|ios]   (default iossim)
set -e
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
P=${1:-iossim}
DATA=${MAFIA2RE_DATA:-$HOME/mafia2-re-data}
DXVK_SRC=$DATA/src/dxvk
PY=$DATA/venv/bin/python
OUT=build/$P-smoke
mkdir -p $OUT
make -s -C src/native PLATFORM=$P DXVK="$DXVK_SRC" -j8 ../../build/$P/libmafia2core.a >/dev/null  # the host only: the test brings its own guest code
$PY -I apple/tests/make_test_pe.py $OUT >/dev/null
(cd $OUT && $PY -I "$ROOT/third_party/x86recomp/tools/recomp.py" --config recomp_test.py --functions all --out gen.c >/dev/null)
if [ $P = iossim ]; then SDK=iphonesimulator; MIN=-mios-simulator-version-min=17.0; else SDK=iphoneos; MIN=-miphoneos-version-min=17.0; fi
SYS=$(xcrun --sdk $SDK --show-sdk-path)
CC="xcrun --sdk $SDK clang"
CFL="-arch arm64 -isysroot $SYS $MIN -mcpu=apple-m1 -include src/native/darwin_compat.h"
INC="-Ithird_party/x86recomp/runtime -I$DXVK_SRC/include/native/directx -I$DXVK_SRC/include/native/windows -I$DXVK_SRC/include/native/wsi -I$DATA/$P/include"
DEF="-DRECOMP_FLAT_MEMORY -DRECOMP_GUEST_BASE_DYNAMIC -fsigned-char"
$CC $CFL $DEF -DRECOMP_TSO -std=c11 -O2 -w -fno-strict-aliasing -fwrapv -fno-delete-null-pointer-checks $INC -c $OUT/gen.c -o $OUT/gen.o
$CC++ $CFL $DEF -std=c++17 -O1 -g -w $INC -DSDL_MAIN_HANDLED -Dmain=m2_host_main -c src/native/main.cpp -o $OUT/host_main.o
$CC++ $CFL $DEF -std=c++17 -O1 -g -w $INC -c apple/tests/runtime_smoke.cpp -o $OUT/runtime_smoke.o
# the test links no PhysX/APEX code: empty tables for all of them (apple_weak_tables.cpp)
$CC++ $CFL $DEF -std=c++17 -O1 -w $INC -DM2_WEAK_physxcore -DM2_WEAK_nxcooking -DM2_WEAK_apex_release -DM2_WEAK_apex_clothing -DM2_WEAK_apex_destructible -DM2_WEAK_apex_emitter -DM2_WEAK_apex_iofx -DM2_WEAK_apex_particles -c src/native/apple_weak_tables.cpp -o $OUT/weak_tables.o
rm -f $OUT/libmafia2core.a $OUT/libmafia2game.a
xcrun ar rcs $OUT/libmafia2core.a $OUT/runtime_smoke.o $OUT/host_main.o $OUT/weak_tables.o $(ls build/$P/*.o | grep -v -e '/main.o$' -e '/recomp_stub_table.o$' -e '/apple_weak_tables.o$')
xcrun ar rcs $OUT/libmafia2game.a $OUT/gen.o
cd apple/ios
SIGN="CODE_SIGNING_ALLOWED=NO"  # device: ad-hoc signed IPA below, re-signed by the sideloading tool
xcodebuild -project MafiaII.xcodeproj -scheme MafiaII -sdk $SDK -configuration Debug -derivedDataPath "$ROOT/build/xcode-smoke" \
    M2_BUILD="$ROOT/$OUT" PRODUCT_BUNDLE_IDENTIFIER=com.mafia2re.ios.smoke PRODUCT_NAME=M2Smoke $SIGN build > "$ROOT/$OUT/xcodebuild.log" 2>&1 \
    || { grep -E "error|^ld:" "$ROOT/$OUT/xcodebuild.log" | head; exit 1; }
APP=$(ls -d "$ROOT"/build/xcode-smoke/Build/Products/Debug-$SDK/M2Smoke.app)
cp "$ROOT/$OUT/test.exe" "$APP/"
if [ $P = ios ]; then
    codesign -f -s - --entitlements MafiaII/MafiaII.entitlements "$APP"
    rm -rf "$ROOT/$OUT/ipa" && mkdir -p "$ROOT/$OUT/ipa/Payload" && cp -R "$APP" "$ROOT/$OUT/ipa/Payload/"
    (cd "$ROOT/$OUT/ipa" && rm -f "$ROOT/build/M2Smoke.ipa" && zip -qry "$ROOT/build/M2Smoke.ipa" Payload)
    echo "$ROOT/build/M2Smoke.ipa"
fi
echo "$APP"
