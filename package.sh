#!/bin/bash
# Baut das Programm und packt es in ein Installationsabbild (.dmg).
#
# Das Abbild enthält Headroom.app und eine Verknüpfung auf den Programme-Ordner —
# das ist die Bewegung, die jeder Mac-Nutzer kennt: Fenster öffnen, Symbol nach
# rechts ziehen, fertig. Keine Installationsroutine, keine Administratorrechte.
set -euo pipefail

cd "$(dirname "$0")"

# Eine Quelle für die Versionsnummer: die Datei VERSION. Vorher stand hier fest
# 1.0.0, und jede lokale Fassung seit 1.0.0 meldete sich mit dieser Nummer.
VERSION="${VERSION:-$(cat VERSION)}"
APP="Headroom.app"
VOLUME="Headroom RAM Management"
STAGE="dist/stage"
DMG="dist/Headroom-$VERSION.dmg"
MOUNT=""
VERIFY_MOUNT=""

cleanup() {
    if [ -n "$VERIFY_MOUNT" ]; then hdiutil detach "$VERIFY_MOUNT" >/dev/null 2>&1 || true; fi
    if [ -n "$MOUNT" ]; then hdiutil detach "$MOUNT" >/dev/null 2>&1 || true; fi
    rm -rf "$STAGE"
    rm -f "dist/rw.dmg"
}
trap cleanup EXIT

VERSION="$VERSION" ./build.sh

# **Signieren, bevor kopiert wird.** Vorher lief es andersherum: die App wanderte
# unsigniert ins Abbild, und erst danach wurde die zurückgebliebene Arbeitskopie
# signiert. Das Abbild selbst zu signieren macht die App darin nicht gültig — die
# ausgelieferte DMG enthielt also eine App ohne die vorgesehene Signatur.
if [ -n "${SIGN_IDENTITY:-}" ]; then
    echo "==> Signiere die App mit Entwickler-ID…"
    codesign --force --options runtime --timestamp \
        --sign "$SIGN_IDENTITY" "$APP/Contents/Library/LaunchServices/HeadroomLimitHelper"
    codesign --force --options runtime --timestamp \
        --sign "$SIGN_IDENTITY" "$APP"
    codesign --verify --deep --strict --verbose=2 "$APP"
fi

echo "==> Bereite Abbild vor…"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE" dist

cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

# Hintergrundbild, falls vorhanden. Ohne bleibt das Fenster schlicht — das Ziehen
# funktioniert genauso, es sieht nur weniger einladend aus.
BACKGROUND=""
if [ -f assets/dmg-background.png ]; then
    mkdir -p "$STAGE/.background"
    cp assets/dmg-background.png "$STAGE/.background/background.png"
    BACKGROUND="yes"
    echo "    Hintergrundbild eingebunden"
fi

# Damit das gemountete Abbild im Finder das Programmsymbol trägt.
cp assets/Headroom.icns "$STAGE/.VolumeIcon.icns"
SetFile -a C "$STAGE" 2>/dev/null || true

echo "==> Erzeuge beschreibbares Abbild…"
hdiutil create -volname "$VOLUME" -srcfolder "$STAGE" -ov \
    -fs HFS+ -format UDRW "dist/rw.dmg" >/dev/null

MOUNT="$(hdiutil attach "dist/rw.dmg" -readwrite -noverify -noautoopen | \
    grep -o '/Volumes/.*' | head -1)"

# Fensterlayout setzen. Schlägt es fehl — etwa weil dieser Rechner die
# Finder-Automatisierung nicht freigegeben hat —, bleibt das Abbild trotzdem
# vollständig benutzbar; es sieht dann nur weniger aufgeräumt aus.
echo "==> Richte Fenster ein…"
osascript <<APPLESCRIPT 2>/dev/null || echo "    (Finder-Layout übersprungen)"
tell application "Finder"
    tell disk "$VOLUME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set the bounds of container window to {200, 140, 800, 540}
        set viewOptions to the icon view options of container window
        set arrangement of viewOptions to not arranged
        set icon size of viewOptions to 128
        try
            set background picture of viewOptions to file ".background:background.png"
        end try
        -- Beide Symbole liegen auf Höhe des Pfeils im Hintergrundbild, links und
        -- rechts davon: die Bewegung, die das Bild vormacht.
        set position of item "$APP" of container window to {165, 250}
        set position of item "Applications" of container window to {435, 250}
        update without registering applications
        delay 1
        close
    end tell
end tell
APPLESCRIPT

sync
hdiutil detach "$MOUNT" >/dev/null
MOUNT=""

echo "==> Komprimiere…"
hdiutil convert "dist/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$DMG" >/dev/null
rm -f "dist/rw.dmg"
rm -rf "$STAGE"

# Signieren und beglaubigen — nur wenn ein Entwicklerzertifikat hinterlegt ist.
#
# Ohne diesen Schritt zeigt macOS beim ersten Öffnen die Warnung „Apple konnte nicht
# überprüfen, ob … frei von Schadsoftware ist". Das lässt sich nicht umgehen, nur
# beglaubigen: dafür braucht es die Mitgliedschaft im Apple Developer Program
# (99 $/Jahr) und ein „Developer ID Application"-Zertifikat.
#
#   SIGN_IDENTITY  Name des Zertifikats, z. B. "Developer ID Application: Name (TEAMID)"
#   NOTARY_PROFILE Name eines mit `xcrun notarytool store-credentials` abgelegten Profils
if [ -n "${SIGN_IDENTITY:-}" ]; then
    codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"

    if [ -n "${NOTARY_PROFILE:-}" ]; then
        echo "==> Beglaubige bei Apple (dauert ein paar Minuten)…"
        NOTARY_ARGS=(submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait)
        if [ -n "${NOTARY_KEYCHAIN:-}" ]; then
            NOTARY_ARGS+=(--keychain "$NOTARY_KEYCHAIN")
        fi
        xcrun notarytool "${NOTARY_ARGS[@]}"
        # Das Ticket ins Abbild heften, damit es auch offline anerkannt wird.
        xcrun stapler staple "$DMG"
        echo "==> Prüfung:"
        spctl -a -vv -t install "$DMG" 2>&1 | sed 's/^/    /'
    fi
else
    codesign --force --sign - "$DMG" 2>/dev/null || true
    echo
    echo "    Hinweis: ad-hoc signiert, nicht beglaubigt. Beim ersten Öffnen zeigt"
    echo "    macOS eine Warnung. Siehe README, Abschnitt \"First launch\"."
fi

# Nicht nur die äußere DMG prüfen: entscheidend ist die App, die tatsächlich darin
# liegt. So fällt eine falsche Signier-/Kopierreihenfolge im Paketlauf selbst auf.
echo "==> Prüfe App im fertigen Abbild…"
VERIFY_MOUNT="$(hdiutil attach "$DMG" -readonly -noverify -noautoopen | \
    grep -o '/Volumes/.*' | head -1)"
codesign --verify --strict --verbose=2 "$VERIFY_MOUNT/$APP/Contents/Library/LaunchServices/HeadroomLimitHelper"
codesign --verify --deep --strict --verbose=2 "$VERIFY_MOUNT/$APP"
cmp -s LICENSE "$VERIFY_MOUNT/$APP/Contents/Resources/LICENSE" || {
    echo "Fehler: LICENSE fehlt oder weicht im App-Bundle ab." >&2
    exit 1
}
hdiutil detach "$VERIFY_MOUNT" >/dev/null
VERIFY_MOUNT=""

echo
echo "==> Fertig: $(pwd)/$DMG"
ls -lh "$DMG" | awk '{print "    Größe: " $5}'
shasum -a 256 "$DMG" | awk '{print "    SHA-256: " $1}'
trap - EXIT
