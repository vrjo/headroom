#!/bin/bash
# Baut Headroom.app. Braucht kein Xcode — die Command Line Tools genügen.
set -euo pipefail

cd "$(dirname "$0")"

APP="Headroom.app"
BUNDLE_ID="com.headroom.app"
# Eine Quelle für die Versionsnummer: die Datei VERSION. Vorher stand hier fest
# 1.0.0, und jede lokale Fassung seit 1.0.0 meldete sich mit dieser Nummer.
VERSION="${VERSION:-$(cat VERSION)}"
BUILD="${BUILD:-$(git rev-list --count HEAD 2>/dev/null || echo 1)}"

echo "==> Übersetze…"
swift build -c release --disable-sandbox

echo "==> Symbol…"
# Auch die Vorlage zählt als Eingabe: wer `assets/icon.png` austauscht und nur den
# Generator unverändert lässt, sah seine Änderung sonst nie im Bündel.
if [ ! -f assets/Headroom.icns ] \
   || [ assets/MakeIcon.swift -nt assets/Headroom.icns ] \
   || { [ -f assets/icon.png ] && [ assets/icon.png -nt assets/Headroom.icns ]; }; then
    ( cd assets
      swiftc -O MakeIcon.swift -o makeicon
      rm -rf Headroom.iconset && mkdir -p Headroom.iconset
      # Liegt assets/icon.png vor, wird sie verwendet — sonst wird gezeichnet.
      ./makeicon Headroom.iconset "icon.png"
      iconutil -c icns Headroom.iconset -o Headroom.icns )
fi

echo "==> Baue Bundle…"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Headroom "$APP/Contents/MacOS/Headroom"
cp assets/Headroom.icns "$APP/Contents/Resources/Headroom.icns"
# Das Helfer-Binär reist im Bündel mit — von dort kopiert es der Installationsweg als
# Root nach /Library/Application Support/Headroom. Ausgeführt wird es nie von hier.
cp .build/release/HeadroomChargeDaemon "$APP/Contents/MacOS/HeadroomChargeDaemon"

# Der Lüfter-/Energiehelfer wird separat autorisiert. Sein Hash ist Teil der
# signierten Info.plist. Die Einrichtung prüft die exakten Bytes erneut.
CONTROL="$APP/Contents/MacOS/HeadroomControlDaemon"
cp .build/release/HeadroomControlDaemon "$CONTROL"
codesign --force --options runtime --sign - "$CONTROL"
CONTROL_SHA256=$(/usr/bin/shasum -a 256 "$CONTROL" | /usr/bin/cut -d ' ' -f 1)

# **Keine Daemon-Plist im Bündel.** Sie war für `SMAppService` gedacht, und der Weg
# ist tot. Schlimmer: macOS entdeckt eine solche Plist im Bündel von selbst, meldet
# sie als Hintergrunddienst an und belegt damit den Namen, unter dem unser eigener
# Helfer starten soll — der scheiterte daraufhin still, während launchd im
# Sekundentakt einen Auftrag zu starten versuchte, der es nie konnte. Der Helfer wird
# heute aus dem Programm heraus nach /Library/LaunchDaemons installiert, siehe
# ChargeLimitInstaller.

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <!-- CFBundleName steuert auch den Ablageort der Aufzeichnungen unter
         ~/Library/Application Support. Deshalb bleibt er kurz und stabil. -->
    <key>HeadroomControlSHA256</key>    <string>$CONTROL_SHA256</string>
    <key>CFBundleName</key>              <string>Headroom</string>
    <key>CFBundleDisplayName</key>       <string>Headroom</string>
    <key>CFBundleIdentifier</key>        <string>$BUNDLE_ID</string>
    <key>CFBundleExecutable</key>        <string>Headroom</string>
    <key>CFBundleIconFile</key>          <string>Headroom</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key>           <string>$BUILD</string>
    <key>LSMinimumSystemVersion</key>    <string>14.0</string>
    <!-- Reines Menüleisten-Programm: kein Dock-Symbol, kein Programmmenü. -->
    <key>LSUIElement</key>               <true/>
    <key>NSHumanReadableCopyright</key>  <string>MIT License</string>
    <key>NSSupportsAutomaticTermination</key> <false/>
    <key>NSSupportsSuddenTermination</key>    <false/>
</dict>
</plist>
PLIST

# Ad-hoc-Signatur. Reicht für den Eigengebrauch und ist Voraussetzung dafür,
# dass Mitteilungen und das Anmeldeobjekt funktionieren.
# Von innen nach außen signieren: der Daemon zuerst, dann das Bundle. Andersherum
# wird die äußere Signatur durch den nachträglich geänderten Inhalt ungültig.
# `--deep` ist dafür nicht verlässlich.
echo "==> Signiere…"
codesign --force --sign - "$APP/Contents/MacOS/HeadroomChargeDaemon"
codesign --force --options runtime --sign - "$APP/Contents/MacOS/Headroom"
codesign --force --options runtime --sign - "$APP"
codesign --verify --deep --strict "$APP"

echo "==> Fertig: $(pwd)/$APP  (Version $VERSION)"
