#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/EdgePad"
APP="Slip.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Slip"

# Build the .icns from the 1024px source icon.
ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z $double $double Assets/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>Slip</string>
    <key>CFBundleIdentifier</key><string>local.slip</string>
    <key>CFBundleExecutable</key><string>Slip</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0.7.0</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleDisplayName</key><string>Slip</string>
</dict>
</plist>
PLIST

# Ad-hoc signing. macOS may ask for Accessibility again after a rebuild
# because the signature changes. Sign with your own Developer ID identity
# instead if you have one: codesign --force --deep --sign "Developer ID Application: ..."
codesign --force --deep --sign - "$APP"
# Fail the build if the signature does not verify, and print a checksum
# so the installed copy can be compared against this build later.
codesign --verify --deep --strict "$APP"
echo "Built $APP"
shasum -a 256 "$APP/Contents/MacOS/Slip"
echo "Run it with: open $APP"
