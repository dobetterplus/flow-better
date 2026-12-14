#!/bin/zsh
# Builds Flow Better.app into ./build and (with --install) copies it to /Applications.
set -e
cd "${0:A:h}"
swift build -c release
APP="build/Flow Better.app"
rm -rf "build/Flow Better.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/FlowBetter "$APP/Contents/MacOS/FlowBetter"
cp Info.plist "$APP/Contents/Info.plist"
[ -f AppIcon.icns ] && cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Sora, the DoBetter face; the app falls back to the system font without them.
mkdir -p "$APP/Contents/Resources/Fonts"
cp Resources/Fonts/Sora-*.ttf "$APP/Contents/Resources/Fonts/"
# Stable local signature so macOS remembers the mic + accessibility permission across rebuilds.
# Falls back to ad-hoc signing ("-") when that identity is not installed; macOS may then ask for permissions again after each rebuild.
SIGN_ID="Notetaker Local Signing"
security find-identity -p codesigning 2>/dev/null | grep -q "$SIGN_ID" || SIGN_ID="-"
codesign --force --sign "$SIGN_ID" --identifier com.chriscordon.flowbetter "$APP"
if [[ "$1" == "--install" ]]; then
  rm -rf "/Applications/Flow Better.app"
  cp -R "$APP" "/Applications/Flow Better.app"
  echo "Installed /Applications/Flow Better.app"
fi
