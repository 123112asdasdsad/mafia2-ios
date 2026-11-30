#!/bin/sh
# An IPA for sideloading (AltStore, SideStore, LiveContainer): Release build for iphoneos, ad-hoc signed with the
# app's entitlements (the sideloading tool re-signs it with your certificate and reads the entitlements it asks for).
# The game is not inside: without generated code (apple/prepare-game.sh) the app says so at start.
# Output: build/MafiaII.ipa
set -e
cd "$(dirname "$0")/.."
ROOT=$(pwd)
cd apple/ios
xcodebuild -project MafiaII.xcodeproj -scheme MafiaII -sdk iphoneos -configuration Release \
    -derivedDataPath "$ROOT/build/xcode" CODE_SIGNING_ALLOWED=NO build > "$ROOT/build/xcode-ipa.log" 2>&1 \
    || { grep -E "error|^ld:" "$ROOT/build/xcode-ipa.log" | head; exit 1; }
APP="$ROOT/build/xcode/Build/Products/Release-iphoneos/MafiaII.app"
"$ROOT/apple/tools/apply-icon.sh" "$APP" "${M2_GAME_EXE:-$HOME/mafia2-re-data/game/pc/mafia2.exe}" iphoneos  # icon from your own game
codesign -f -s - --entitlements MafiaII/MafiaII.entitlements "$APP"
rm -rf "$ROOT/build/ipa" && mkdir -p "$ROOT/build/ipa/Payload"
cp -R "$APP" "$ROOT/build/ipa/Payload/"
(cd "$ROOT/build/ipa" && rm -f ../MafiaII.ipa && zip -qry ../MafiaII.ipa Payload)
ls -la "$ROOT/build/MafiaII.ipa"
