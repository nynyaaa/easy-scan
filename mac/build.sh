#!/bin/bash
# Builds Easy Scan for macOS into mac/dist:
#   dist/Easy Scan.app       the window
#   dist/easyscan            the command line and MCP server
#   dist/EasyScan-Mac.zip    both, zipped for sharing
# Needs Xcode or the Command Line Tools (xcode-select --install). macOS 12 or later.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
BIN="$(swift build -c release --show-bin-path)"

APP="dist/Easy Scan.app"
rm -rf dist
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/EasyScanApp" "$APP/Contents/MacOS/EasyScan"
cp "$BIN/easyscan" dist/easyscan

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Easy Scan</string>
    <key>CFBundleDisplayName</key><string>Easy Scan</string>
    <key>CFBundleIdentifier</key><string>io.github.nynyaaa.easyscan</string>
    <key>CFBundleExecutable</key><string>EasyScan</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>12.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSDocumentsFolderUsageDescription</key>
    <string>Easy Scan saves your scans in Documents/Scans unless you choose another folder.</string>
    <key>NSLocalNetworkUsageDescription</key>
    <string>Easy Scan looks for scanners on your network.</string>
    <key>NSBonjourServices</key>
    <array><string>_uscan._tcp</string><string>_uscans._tcp</string></array>
</dict>
</plist>
PLIST

# Sign for this Mac only ("ad-hoc"). Sharing without a warning needs an Apple Developer ID and notarizing.
codesign --force --sign - "$APP"
codesign --force --sign - dist/easyscan

(cd dist && ditto -c -k --keepParent "Easy Scan.app" EasyScan-Mac.zip && zip -q EasyScan-Mac.zip easyscan)

echo
echo "Built:"
echo "  $(pwd)/$APP"
echo "  $(pwd)/dist/easyscan"
echo "  $(pwd)/dist/EasyScan-Mac.zip"
