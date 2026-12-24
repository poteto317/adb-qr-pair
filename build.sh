#!/bin/bash
# 「ADB QRペア.app」を作って ~/Applications に入れる
set -euo pipefail
cd "$(dirname "$0")"
APP="build/ADB QRペア.app"
rm -rf build
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/icon.iconset
swiftc -O -parse-as-library -target "$(uname -m)-apple-macosx14.0" App.swift -o "$APP/Contents/MacOS/AdbQrPair"
swift icon.swift build/icon.png
for s in 16 32 128 256 512; do
  sips -z $s $s build/icon.png --out build/icon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon.png --out build/icon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/icon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleExecutable</key><string>AdbQrPair</string>
  <key>CFBundleIdentifier</key><string>local.adbqrpair</string>
  <key>CFBundleName</key><string>ADB QRペア</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSLocalNetworkUsageDescription</key><string>Android端末を探して接続するために使います。</string>
  <key>NSBonjourServices</key><array>
    <string>_adb-tls-pairing._tcp</string>
    <string>_adb-tls-connect._tcp</string>
  </array>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/ADB QRペア.app"
cp -R "$APP" "$HOME/Applications/"
ln -sfn "$HOME/Applications/ADB QRペア.app" "$HOME/Desktop/ADB QRペア"
echo "インストール完了: ~/Applications/ADB QRペア.app"
