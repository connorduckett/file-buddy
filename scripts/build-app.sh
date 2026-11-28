#!/bin/zsh
# Builds "File Buddy.app" into ./build.  Pass --install to copy it to /Applications.
set -euo pipefail
cd "${0:A:h}/.."

APP="build/File Buddy.app"
VERSION=$(cat VERSION 2>/dev/null || echo 1.0.0)
BUILD=$(git rev-list --count HEAD 2>/dev/null || echo 1)
swift build -c release
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/FileBuddy "$APP/Contents/MacOS/FileBuddy"

# Icon
ICONSET=build/AppIcon.iconset
rm -rf "$ICONSET"; mkdir -p "$ICONSET"
swift scripts/make-icon.swift build/icon-1024.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon-1024.png --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon-1024.png --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>File Buddy</string>
  <key>CFBundleDisplayName</key><string>File Buddy</string>
  <key>CFBundleIdentifier</key><string>app.filebuddy.FileBuddy</string>
  <key>CFBundleExecutable</key><string>FileBuddy</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSDesktopFolderUsageDescription</key><string>File Buddy saves converted files next to the originals.</string>
  <key>NSDocumentsFolderUsageDescription</key><string>File Buddy saves converted files next to the originals.</string>
  <key>NSDownloadsFolderUsageDescription</key><string>File Buddy saves converted files next to the originals.</string>
  <key>NSRemovableVolumesUsageDescription</key><string>File Buddy saves converted files next to the originals.</string>
  <key>NSNetworkVolumesUsageDescription</key><string>File Buddy saves converted files next to the originals.</string>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"
echo "Built $APP (version $VERSION)"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x FileBuddy 2>/dev/null || true
  rm -rf "/Applications/File Buddy.app"
  cp -R "$APP" /Applications/
  echo "Installed to /Applications/File Buddy.app"
  open "/Applications/File Buddy.app"
fi
