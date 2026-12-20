#!/bin/bash
# Baut die Toolbox und alle Einzel-Apps für macOS aus einem Swift-Paket.
set -euo pipefail
cd "$(dirname "$0")"
VERSION="${VERSION:-3.2.1}"
BUILD="${BUILD:-$VERSION}"   # gleich wie VERSION (Regel: x.y.Z klein, x.Y.0 mittel, X.0.0 groß)
# Neuestes Xcode nehmen (für das macOS-27-SDK)
echo "Verfügbare Xcodes:"; ls -d /Applications/Xcode*.app 2>/dev/null || true
NEWEST="$(ls -d /Applications/Xcode_27*.app /Applications/Xcode-27*.app /Applications/Xcode-beta.app 2>/dev/null | sort -V | tail -1 || true)"
if [ -n "$NEWEST" ]; then sudo xcode-select -s "$NEWEST/Contents/Developer"; fi
echo "Benutze: $(xcodebuild -version | head -1) · SDK $(xcrun --show-sdk-version) · macOS $(sw_vers -productVersion)"
swift build -c release --arch arm64 --arch x86_64
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/Toolbox"
OUT=../apps/mac
rm -rf build "$OUT"; mkdir -p build "$OUT"
make_app () {
  local NAME="$1" MODULES="$2" BID="$3"
  local APP="build/$NAME.app"
  mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
  cp "$BIN" "$APP/Contents/MacOS/$NAME"
  cp "icons/$NAME.icns" "$APP/Contents/Resources/AppIcon.icns"
  cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>$NAME</string>
<key>CFBundleDisplayName</key><string>$NAME</string>
<key>CFBundleIdentifier</key><string>io.github.kilian0805.$BID</string>
<key>CFBundleExecutable</key><string>$NAME</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>$VERSION</string>
<key>CFBundleVersion</key><string>$BUILD</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>K0805Modules</key><string>$MODULES</string>
<key>NSRemindersUsageDescription</key><string>Damit deine iCloud-Erinnerungen in Aufgaben auftauchen.</string>
<key>NSRemindersFullAccessUsageDescription</key><string>Damit deine iCloud-Erinnerungen in Aufgaben auftauchen und abgehakt werden können.</string>
<key>NSLocationUsageDescription</key><string>Nur um WLAN-Name und WLAN-Sender zu lesen (Sync nur im Heim-WLAN, Lag-Monitor nach Ort).</string>
<key>NSLocationWhenInUseUsageDescription</key><string>Nur um WLAN-Name und WLAN-Sender zu lesen (Sync nur im Heim-WLAN, Lag-Monitor nach Ort).</string>
</dict></plist>
PLIST
  codesign --force --deep --sign - "$APP"
  ditto -c -k --keepParent "$APP" "$OUT/$NAME-Mac.zip"
}
make_app Toolbox    "links,sync,audio,tasks,lag,desktop" toolbox
make_app Startseite "links" startseite
make_app CloudSync  "sync" cloudsync
make_app AudioPrio  "audio" audioprio
make_app Aufgaben   "tasks" aufgaben
make_app LagMonitor "lag" lagmonitor
make_app Desktop    "desktop" desktop
# Update-Liste für die Mac-Apps (die Apps prüfen sie selbst)
{
  echo "{\"version\": \"$BUILD\", \"apps\": {"
  first=1
  for z in "$OUT"/*-Mac.zip; do
    n="$(basename "$z" -Mac.zip)"; h="$(shasum -a 256 "$z" | cut -d' ' -f1)"
    [ $first = 1 ] || echo ","; first=0
    echo "\"$n\": {\"url\": \"https://kilian0805.github.io/apps/mac/$n-Mac.zip\", \"sha256\": \"$h\"}"
  done
  echo "}}"
} > "$OUT/mac-updates.json"
cat "$OUT/mac-updates.json"
ls -la "$OUT"
