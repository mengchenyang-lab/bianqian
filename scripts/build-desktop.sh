#!/bin/zsh
set -eu
cd "$(dirname "$0")/.."
APP='dist/便签.app'
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" .build/module-cache .build/DesktopNotes.iconset
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Assets/AppIcon.png --out ".build/DesktopNotes.iconset/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" Assets/AppIcon.png --out ".build/DesktopNotes.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns .build/DesktopNotes.iconset -o "$APP/Contents/Resources/AppIcon.icns"
swiftc -O -module-cache-path .build/module-cache Sources/StickyNotes/*.swift -o "$APP/Contents/MacOS/DesktopNotes"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>DesktopNotes</string>
<key>CFBundleIdentifier</key><string>local.personal.desktopnotes</string>
<key>CFBundleName</key><string>便签</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.2.0</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
