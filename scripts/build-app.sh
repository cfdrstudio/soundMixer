#!/bin/sh
# Builds build/SoundMixer.app. Signs with the certificate named by SIGN_IDENTITY, else the one in
# .signing-identity (local, not committed), else ad hoc.
# With --install, moves the app to /Applications and opens it.
# With an ad-hoc signature macOS asks for the privacy permissions again after each rebuild.
set -eu
cd "$(dirname "$0")/.."
if [ -z "${SIGN_IDENTITY:-}" ] && [ -f .signing-identity ]; then
    SIGN_IDENTITY=$(cat .signing-identity)
fi
swift build -c release
APP=build/SoundMixer.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp "$(swift build -c release --show-bin-path)/SoundMixer" "$APP/Contents/MacOS/SoundMixer"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" "$APP"
echo "Built $APP (signed: ${SIGN_IDENTITY:-ad hoc})"

if [ "${1:-}" = "--install" ]; then
    DEST=/Applications/SoundMixer.app
    if [ -e "$DEST" ]; then
        # Only ever replace a previous copy of this app.
        id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$DEST/Contents/Info.plist")
        [ "$id" = au.cfdr.soundmixer ] || { echo "$DEST is a different app; not replacing it" >&2; exit 1; }
    fi
    pkill -x SoundMixer && sleep 1 || true
    rm -rf "$DEST"
    # Move rather than copy, so links and Spotlight only ever find one SoundMixer.
    /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$PWD/$APP" >/dev/null 2>&1 || true
    mv "$APP" "$DEST"
    open "$DEST"
    echo "Installed $DEST"
fi
