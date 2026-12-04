#!/bin/sh
# Copies the assembled game folder onto the iPhone over the network (Xcode's devicectl), into the app's Documents/game.
#   apple/push-game-ios.sh [game dir] [device id]
# The app runs inside LiveContainer: its data folder is LiveContainer's Documents/Data/Application/<data UUID>, the UUID
# being the one LiveContainer gave MafiaII (LCAppInfo.plist, key LCDataUUID). Otherwise (a normally installed app) the
# app's own data container.
set -eu
GAME=${1:-$HOME/mafia2-re-data/game}
DEV=${2:-$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone/ && /available|connected/ {for (i=1;i<=NF;i++) if ($i ~ /^[0-9A-F]{8}-/) print $i}' | head -1)}
APP=${M2_BUNDLE:-com.dedsec.mafia2}
LC=$(xcrun devicectl device info apps --device "$DEV" 2>/dev/null | awk '/com\.kdt\.livecontainer/ {for (i=1;i<=NF;i++) if ($i ~ /^com\.kdt\.livecontainer/) print $i}' | head -1)
TMP=$(mktemp -d)
if [ -n "$LC" ]; then
    xcrun devicectl device copy from --device "$DEV" --domain-type appDataContainer --domain-identifier "$LC" \
        --source "Documents/Applications/$APP.app/LCAppInfo.plist" --destination "$TMP/LCAppInfo.plist" >/dev/null
    UUID=$(/usr/libexec/PlistBuddy -c "Print :LCDataUUID" "$TMP/LCAppInfo.plist")
    DOMAIN=$LC; DEST="Documents/Data/Application/$UUID/Documents/game"
else
    DOMAIN=$APP; DEST="Documents/game"
fi
echo "copying $GAME -> $DOMAIN:$DEST ($(du -sh "$GAME" | cut -f1))"
for part in physx edit pc; do
    xcrun devicectl device copy to --device "$DEV" --domain-type appDataContainer --domain-identifier "$DOMAIN" \
        --source "$GAME/$part" --destination "$DEST/$part"
done
rm -rf "$TMP"
echo done
