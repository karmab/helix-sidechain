#!/bin/bash
# Builds Helix Sidechain.app (no Xcode project needed).
set -euo pipefail
cd "$(dirname "$0")"

# Generate the app icon from source if it's not there yet
if [ ! -f AppIcon.icns ]; then
	echo "generating AppIcon.icns from make-icon.swift..."
	swiftc -O make-icon.swift -o make-icon
	./make-icon
	rm -rf icon.iconset
	mkdir -p icon.iconset
	for res in 16 32 128 256 512; do
		sips -z $res $res icon-source.png --out "icon.iconset/icon_${res}x${res}.png" > /dev/null
		double=$((res * 2))
		sips -z $double $double icon-source.png --out "icon.iconset/icon_${res}x${res}@2x.png" > /dev/null
	done
	iconutil -c icns icon.iconset -o AppIcon.icns
fi

APP="/Applications/HelixSidechain.app"
mkdir -p "$APP/Contents" 2>/dev/null || APP="$HOME/Applications/HelixSidechain.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp fix.applescript "$APP/Contents/Resources/fix.applescript"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleDevelopmentRegion</key><string>en</string>
	<key>CFBundleExecutable</key><string>HelixSidechain</string>
	<key>CFBundleIdentifier</key><string>com.helixsidechain.mac</string>
	<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
	<key>CFBundleName</key><string>Helix Sidechain</string>
	<key>CFBundleDisplayName</key><string>Helix Sidechain</string>
	<key>CFBundlePackageType</key><string>APPL</string>
	<key>CFBundleShortVersionString</key><string>1.0</string>
	<key>CFBundleVersion</key><string>1</string>
	<key>LSMinimumSystemVersion</key><string>13.0</string>
	<key>LSApplicationCategoryType</key><string>public.app-category.music</string>
	<key>CFBundleIconFile</key><string>AppIcon</string>
	<key>NSHighResolutionCapable</key><true/>
	<key>NSAppleEventsUsageDescription</key><string>Helix Sidechain needs to control System Events in order to set the side chain of the Helix Stadium Native plug-in in Logic Pro.</string>
</dict>
</plist>
PLIST

swiftc -O -swift-version 5 -parse-as-library \
	-o "$APP/Contents/MacOS/HelixSidechain" \
	HelixSidechain.swift \
	-framework SwiftUI -framework AppKit -framework CoreMIDI \
	-framework ApplicationServices -framework ServiceManagement

codesign --force --sign - "$APP"
rm -rf "$HOME/HelixSidechain.app" # remove stale copy from home, if any
echo "Built $APP"
