#!/bin/sh
# Wraps the macOS build into build/macos/MafiaII.app (a real app: focus, Dock, Cmd+Tab, window activation). The
# launcher runs the game from build/run-macos (logs, mafia2re.ini) with MoltenVK and the assembled game folder.
#   apple/macos-app.sh            then: open build/macos/MafiaII.app
set -eu
cd "$(dirname "$0")/.."
ROOT=$(pwd)
APP=build/macos/MafiaII.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/run-macos
cp build/macos/mafia2-native "$APP/Contents/MacOS/mafia2-native"
cat > "$APP/Contents/MacOS/MafiaII" <<SH
#!/bin/sh
cd "$ROOT/build/run-macos"
export SDL_VULKAN_LIBRARY="\${SDL_VULKAN_LIBRARY:-$HOME/mafia2-re-data/src/MoltenVK/MoltenVK/dylib/macOS/libMoltenVK.dylib}"
exec "\$(dirname "\$0")/mafia2-native" "\${MAFIA2RE_GAME:-$HOME/mafia2-re-data/game}"
SH
chmod +x "$APP/Contents/MacOS/MafiaII"
cat > "$APP/Contents/Info.plist" <<PL
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>MafiaII</string>
<key>CFBundleIdentifier</key><string>com.mafia2re.macos</string>
<key>CFBundleName</key><string>Mafia II</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PL
codesign -f -s - "$APP/Contents/MacOS/mafia2-native" >/dev/null 2>&1 || true
echo "$ROOT/$APP"
