#!/bin/sh
# Puts the app icon (apple/tools/app_icon.py, from the user's own mafia2.exe) into a built .app: an asset catalog
# compiled with actool (Assets.car + CFBundleIcons), as Xcode would. Run before signing.
#   apple/tools/apply-icon.sh <App.app> [mafia2.exe] [iphoneos|iphonesimulator]
set -eu
APP=$1
EXE=${2:-$HOME/mafia2-re-data/game/pc/mafia2.exe}
SDK=${3:-iphoneos}
[ -f "$EXE" ] || { echo "no $EXE: app icon left as is"; exit 0; }
T=$(mktemp -d)
mkdir -p "$T/Assets.xcassets/AppIcon.appiconset"
"$HOME/mafia2-re-data/venv/bin/python" -I "$(dirname "$0")/app_icon.py" "$EXE" "$T/Assets.xcassets/AppIcon.appiconset/icon.png" >/dev/null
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
