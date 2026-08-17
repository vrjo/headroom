#!/bin/bash
# Baut Headroom.app. Braucht kein Xcode — die Command Line Tools genügen.
set -euo pipefail

cd "$(dirname "$0")"

APP="Headroom.app"
BUNDLE_ID="com.headroom.app"
VERSION="${VERSION:-1.0.0}"
BUILD="${BUILD:-1}"

echo "==> Übersetze…"
swift build -c release --disable-sandbox

echo "==> Symbol…"
if [ ! -f assets/Headroom.icns ] || [ assets/MakeIcon.swift -nt assets/Headroom.icns ]; then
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

# Der Ladelimit-Daemon liegt im Bundle, nicht in /Library: SMAppService startet ihn
# über `BundleProgram`, und der Benutzer gibt ihn einmalig in den Systemeinstellungen
# frei. Ohne Bundle-Lage gäbe es keinen Weg ohne Administrator-Passwort.
mkdir -p "$APP/Contents/Library/LaunchDaemons" "$APP/Contents/MacOS"
cp .build/release/HeadroomChargeDaemon "$APP/Contents/MacOS/HeadroomChargeDaemon"

cat > "$APP/Contents/Library/LaunchDaemons/com.headroom.chargedaemon.plist" <<DAEMON
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>          <string>com.headroom.chargedaemon</string>
    <!-- Pfad relativ zum Bundle. -->
    <key>BundleProgram</key>  <string>Contents/MacOS/HeadroomChargeDaemon</string>
    <!-- **Ohne diesen Schlüssel startete der Daemon nie.** launchd hat ihn 1255-mal
         gestartet und jedes Mal mit EX_CONFIG abgebrochen, bevor auch nur eine
         Zeile Protokoll entstand. Gefunden durch Vergleich mit Stats.app, die auf
         diesem Mac denselben Weg geht (SMC-Helfer über SMAppService) und läuft:
         ihre Plist trägt die Zuordnung zur Eltern-App, unsere trug sie nicht. -->
    <key>AssociatedBundleIdentifiers</key>
    <array><string>com.headroom.app</string></array>
    <!-- Auf Anfrage starten: launchd weckt den Daemon, wenn das Programm den Dienst
         anspricht. Ab Schritt 3 kommt RunAtLoad dazu, damit das Limit schon vor der
         Anmeldung steht. -->
    <key>MachServices</key>
    <dict><key>com.headroom.chargedaemon</key><true/></dict>
    <!-- **Kein KeepAlive.** Gedacht war es als „nach einem Absturz wieder hoch";
         tatsächlich hat es einen Startfehler in eine Endlosschleife verwandelt:
         launchd hat den Daemon 1231-mal gestartet, jedes Mal mit EX_CONFIG, und
         sofort wieder. Ein Dienst auf Anfrage braucht das nicht — launchd weckt
         ihn, wenn das Programm ihn anspricht, und ein Fehler soll auffallen,
         statt sich selbst zu verdecken. -->
</dict>
</plist>
DAEMON

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <!-- CFBundleName steuert auch den Ablageort der Aufzeichnungen unter
         ~/Library/Application Support. Deshalb bleibt er kurz und stabil. -->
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
# wird die äußere Signatur durch den nachträglich geänderten Inhalt ungültig, und
# SMAppService verweigert die Registrierung. `--deep` ist dafür nicht verlässlich.
echo "==> Signiere…"
codesign --force --sign - "$APP/Contents/MacOS/HeadroomChargeDaemon"
codesign --force --sign - "$APP/Contents/MacOS/Headroom"
codesign --force --sign - "$APP"

echo "==> Fertig: $(pwd)/$APP  (Version $VERSION)"
