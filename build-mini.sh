#!/bin/bash
# Baut "Headroom Mini.app": nur die Watt in der Menüleiste und das Ladelimit.
# Braucht kein Xcode — die Command Line Tools genügen.
set -euo pipefail

cd "$(dirname "$0")"

APP="Headroom Mini.app"
BUNDLE_ID="com.headroom.mini"
VERSION="${VERSION:-1.0.0}"
BUILD="${BUILD:-1}"

echo "==> Übersetze…"
# Nur die zwei Programme, die ins Bündel gehören — das große Headroom bleibt außen vor.
swift build -c release --disable-sandbox --product HeadroomMini
swift build -c release --disable-sandbox --product HeadroomChargeDaemon

echo "==> Baue Bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/HeadroomMini "$APP/Contents/MacOS/HeadroomMini"
# Der Helfer reist mit, damit Mini ihn einrichten oder aktualisieren kann. Ausgeführt
# wird er nie von hier, sondern als Kopie aus /Library/Application Support/Headroom —
# siehe ChargeLimitInstaller.
cp .build/release/HeadroomChargeDaemon "$APP/Contents/MacOS/HeadroomChargeDaemon"

# Das Symbol nur, wenn es schon gebaut ist (build.sh legt es an). Ein Programm, das nur
# in der Menüleiste lebt, zeigt es ohnehin bloß im Finder.
ICON_KEY=""
if [ -f assets/Headroom.icns ]; then
    cp assets/Headroom.icns "$APP/Contents/Resources/Headroom.icns"
    ICON_KEY="<key>CFBundleIconFile</key>        <string>Headroom</string>"
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>Headroom Mini</string>
    <key>CFBundleDisplayName</key>       <string>Headroom Mini</string>
    <!-- Der Helfer nimmt nur Programme mit dieser oder der Headroom-Kennung an. -->
    <key>CFBundleIdentifier</key>        <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>        <string>HeadroomMini</string>
    $ICON_KEY
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key>           <string>$BUILD</string>
    <key>LSMinimumSystemVersion</key>    <string>14.0</string>
    <key>LSUIElement</key>               <true/>
    <key>NSHumanReadableCopyright</key>  <string>MIT License</string>
</dict>
</plist>
PLIST

# Von innen nach außen, wie in build.sh: erst der Helfer, dann das Bündel. Die
# Bündelsignatur gibt dem Programm die Kennung com.headroom.mini — an ihr erkennt der
# Helfer, mit wem er spricht.
echo "==> Signiere…"
codesign --force --sign - "$APP/Contents/MacOS/HeadroomChargeDaemon"
codesign --force --sign - "$APP/Contents/MacOS/HeadroomMini"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

echo "==> Fertig: $(pwd)/$APP  (Version $VERSION)"
echo "    Starten:  open \"$APP\""
