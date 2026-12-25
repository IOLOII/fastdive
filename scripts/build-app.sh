#!/usr/bin/env bash
# Builds dist/Fastdive.app and dist/Fastdive-mac.dmg for Apple silicon.
set -euo pipefail
cd "$(dirname "$0")/.."
version=1.6.0
export MACOSX_DEPLOYMENT_TARGET=15.0
app=dist/Fastdive.app
[ -d dist ] && find dist -mindepth 1 -delete
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" dist/icons
(cd core && cargo build --release --quiet)
# Swift does not notice a new engine by itself, so make it link again.
rm -f .build/release/Fastdive .build/release/fastdive-probe
# Some sandboxed automation environments cannot run swiftpm's own sandbox.
swift build -c release --disable-sandbox
.build/release/fastdive-probe icons dist/icons
iconutil -c icns dist/icons/Fastdive.iconset -o "$app/Contents/Resources/Fastdive.icns"
cp .build/release/Fastdive "$app/Contents/MacOS/Fastdive"
strip -x "$app/Contents/MacOS/Fastdive"
cp dist/icons/MenuBar.png LICENSE NOTICE "$app/Contents/Resources/"
# The helper for calls on a phone line. Its parts come from npm when the person sets it up.
mkdir -p "$app/Contents/Resources/line"
cp line/agent.mjs line/package.json line/package-lock.json line/setup.sh line/run.sh "$app/Contents/Resources/line/"
cat > "$app/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>co.velofy.fastdive</string>
<key>CFBundleName</key><string>Fastdive</string>
<key>CFBundleExecutable</key><string>Fastdive</string>
<key>CFBundleIconFile</key><string>Fastdive</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$version</string>
<key>CFBundleVersion</key><string>7</string>
<key>LSMinimumSystemVersion</key><string>15.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSMicrophoneUsageDescription</key><string>Fastdive listens for your requests. Your voice becomes text on this Mac and the sound goes nowhere else.</string>
<key>NSSpeechRecognitionUsageDescription</key><string>Fastdive turns your speech into text on this Mac with on-device recognition. The sound goes nowhere else.</string>
<key>NSHumanReadableCopyright</key><string>Velofy. Apache License 2.0.</string>
</dict></plist>
P
# macOS keeps the permissions that a person gave for as long as the signing key stays the same.
keys=~/.config/fastdive
if [ -f $keys/signing.keychain-db ]; then
  security unlock-keychain -p "$(cat $keys/password)" $keys/signing.keychain-db
  key=$(security find-identity $keys/signing.keychain-db | awk '/Fastdive by Velofy/ { print $2; exit }')
  codesign --force --keychain $keys/signing.keychain-db --sign "$key" --identifier co.velofy.fastdive "$app"
else
  codesign --force --sign - --identifier co.velofy.fastdive "$app"
fi
codesign --verify --strict "$app"
stage=dist/dmg
mkdir -p "$stage"
cp -R "$app" "$stage/"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname Fastdive -srcfolder "$stage" -format UDZO -o dist/Fastdive-mac.dmg
(cd dist && shasum -a 256 Fastdive-mac.dmg > SHA256SUMS)
echo "built $app and dist/Fastdive-mac.dmg"
