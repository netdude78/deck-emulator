#!/bin/bash
# Builds "dist/Deck Emulator.app" (Apple silicon and Intel), signed with the Developer ID in the keychain, or ad hoc without one.
set -euo pipefail
cd "$(dirname "$0")"
VERSION=${1:-1.0.0}
swift build -c release --arch arm64 --arch x86_64
BIN=$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)
APP="dist/Deck Emulator.app"
rm -rf "$APP" && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" .build/icon.iconset
cp "$BIN/DeckEmulator" "$APP/Contents/MacOS/DeckEmulator"
cp LICENSE THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/"
swift tools/icon.swift .build/icon.iconset
iconutil -c icns .build/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>Deck Emulator</string>
<key>CFBundleIdentifier</key><string>io.github.netdude78.deck-emulator</string>
<key>CFBundleExecutable</key><string>DeckEmulator</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$VERSION</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHumanReadableCopyright</key><string>Copyright © 2026 David Stoll. MIT License.</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSLocalNetworkUsageDescription</key><string>To connect to your control system or Companion on your network, as a Stream Deck would.</string>
</dict></plist>
P
ID=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application: .*\)"/\1/p' | head -1)
if [ -n "$ID" ] && codesign --force --options runtime --timestamp --sign "$ID" "$APP"; then
  HOW=$ID
else
  [ -z "${RELEASE:-}" ] || { echo "Could not sign with the Developer ID."; exit 1; }
  [ -z "$ID" ] || echo "!! Could not sign with \"$ID\": the keychain is probably locked. Run: security unlock-keychain, then this again."
  codesign --force --sign - "$APP"
  HOW="ad hoc: for this Mac only"
fi
codesign --verify --strict "$APP" && echo "Built $PWD/$APP ($HOW)"
