#!/bin/bash
#claude
# Baut "SSD-Check.app" in den Projektordner.
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/SSD-Check.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

swiftc -O -swift-version 5 -target "$(uname -m)-apple-macosx14.0" Sources/*.swift -o "$app/Contents/MacOS/SSD-Check"
swift icon.swift "$work/icon.iconset"
iconutil -c icns "$work/icon.iconset" -o "$app/Contents/Resources/icon.icns"

for folder in Languages/*.lproj; do
    plutil -lint -s "$folder"/*.strings
    ditto "$folder" "$app/Contents/Resources/$(basename "$folder")"
done

why="SSD-Check misst hier nur, wie viel Speicher belegt ist."
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>SSD-Check</string>
<key>CFBundleIdentifier</key><string>local.ssd-check</string>
<key>CFBundleExecutable</key><string>SSD-Check</string>
<key>CFBundleIconFile</key><string>icon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.4.1</string>
<key>CFBundleVersion</key><string>6</string>
<key>CFBundleDevelopmentRegion</key><string>de</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
<key>NSHighResolutionCapable</key><true/>
<key>NSDocumentsFolderUsageDescription</key><string>$why</string>
<key>NSDesktopFolderUsageDescription</key><string>$why</string>
<key>NSDownloadsFolderUsageDescription</key><string>$why</string>
<key>NSRemovableVolumesUsageDescription</key><string>$why</string>
</dict></plist>
PLIST
plutil -lint -s "$app/Contents/Info.plist"
codesign --force --sign - "$app"

rm -rf "../SSD-Check.app"
ditto "$app" "../SSD-Check.app"
echo "Fertig: SSD-Check.app"
