#!/bin/sh
# Builds release/SoundMixer-<version>.zip for downloading: Apple silicon, signed ad hoc so it carries
# no developer identity, with debug symbols removed. It is not notarized.
set -eu
cd "$(dirname "$0")/.."
VERSION=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)
SCRATCH=.build/release-dist
rm -rf "$SCRATCH"
set -- -c release --arch arm64 --scratch-path "$SCRATCH"
swift build "$@"
APP=$SCRATCH/SoundMixer.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" release
cp "$(swift build "$@" --show-bin-path)/SoundMixer" "$APP/Contents/MacOS/SoundMixer"
strip -Sx "$APP/Contents/MacOS/SoundMixer"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
xattr -cr "$APP"
codesign --force --sign - "$APP"
if grep -rq -e "$HOME" "$APP"; then
    echo "The app contains paths from this machine; not packaging it" >&2
    exit 1
fi
ZIP=release/SoundMixer-$VERSION.zip
rm -f "$ZIP"
ditto -c -k --norsrc --noextattr --keepParent "$APP" "$ZIP"
echo "Built $ZIP"
