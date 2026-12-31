#!/bin/bash
#claude
# Baut "SSD-Check.app" in den Projektordner.
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/SSD-Check.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"

# Eine App für Apple-Chips und Intel.
for chip in arm64 x86_64; do
    swiftc -O -swift-version 5 -target "$chip-apple-macosx14.0" Sources/*.swift -o "$work/$chip" &
    eval "$chip=$!"
done
wait "$arm64"
wait "$x86_64"
lipo -create "$work/arm64" "$work/x86_64" -output "$app/Contents/MacOS/SSD-Check"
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
<key>CFBundleShortVersionString</key><string>1.7</string>
<key>CFBundleVersion</key><string>9</string>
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

# Mit eigenem Zertifikat (certificate.sh) behält die App nach Updates ihre Rechte.
# Ohne geht es auch, dann fragt macOS nach jedem Bauen neu.
signature="$HOME/Library/Application Support/SSD-Check-Signatur"
if [ -e "$signature/zertifikat.p12" ]; then
    keychain="$work/signatur.keychain-db"
    password="$(cat "$signature/passwort")"
    security create-keychain -p "$password" "$keychain"
    security unlock-keychain -p "$password" "$keychain"
    security import "$signature/zertifikat.p12" -k "$keychain" -P "$password" -T /usr/bin/codesign > /dev/null
    security set-key-partition-list -S apple-tool:,apple: -s -k "$password" "$keychain" > /dev/null
    identity="$(/usr/bin/openssl x509 -in "$signature/zertifikat.pem" -noout -fingerprint -sha1 | sed 's/.*=//; s/://g')"
    codesign --force --sign "$identity" --keychain "$keychain" "$app"
    security delete-keychain "$keychain"
else
    echo "Kein eigenes Zertifikat gefunden, signiere ohne."
    codesign --force --sign - "$app"
fi
codesign --verify --strict "$app"

rm -rf "../SSD-Check.app"
ditto "$app" "../SSD-Check.app"
echo "Fertig: SSD-Check.app"
