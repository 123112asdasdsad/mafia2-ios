#!/bin/sh
# Puts the app icon (apple/tools/draw_icon.swift, drawn in code: an ink stroke and MAFIA II) into a built .app: an
# asset catalog compiled with actool (Assets.car + CFBundleIcons), as Xcode would. Run before signing.
#   apple/tools/apply-icon.sh <App.app> [mafia2.exe] [iphoneos|iphonesimulator]
set -eu
APP=$1
EXE=${2:-$HOME/mafia2-re-data/game/pc/mafia2.exe}
SDK=${3:-iphoneos}
T=$(mktemp -d)
mkdir -p "$T/Assets.xcassets/AppIcon.appiconset"
swift "$(dirname "$0")/draw_icon.swift" "$T/Assets.xcassets/AppIcon.appiconset/icon.png" >/dev/null
cat > "$T/Assets.xcassets/AppIcon.appiconset/Contents.json" <<'J'
{"images":[{"filename":"icon.png","idiom":"universal","platform":"ios","size":"1024x1024"}],"info":{"author":"xcode","version":1}}
J
xcrun actool "$T/Assets.xcassets" --compile "$APP" --platform "$SDK" --minimum-deployment-target 17.0 \
    --app-icon AppIcon --output-partial-info-plist "$T/partial.plist" --target-device iphone --target-device ipad >/dev/null
/usr/libexec/PlistBuddy -c "Delete :CFBundleIcons" "$APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Delete :CFBundleIcons~ipad" "$APP/Info.plist" 2>/dev/null || true
/usr/libexec/PlistBuddy -c "Merge $T/partial.plist" "$APP/Info.plist"
cp "$T/Assets.xcassets/AppIcon.appiconset/icon.png" "$(dirname "$APP")/AppIcon-1024.png"
rm -rf "$T"
echo "app icon: $APP"
