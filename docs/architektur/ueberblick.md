# Überblick – Headroom (Stand 2026-11-15)

Kurzkarte für jeden neuen Chat. Details: `docs/PROJECT-STATE.md` (Übergabe, Regeln §3),
`docs/ARCHITECTURE.md` (Messung, Oberfläche, englisch).

## Was es ist
macOS-Menüleisten-App (macOS 14+, Swift 5.9, keine Abhängigkeiten, kein Xcode nötig).
Zwei Punkte (RAM links, Compute rechts) mit fließender Farbe, Watt, Temperatur, Akku;
Blase (`TransientPanel`) mit RAM-/CPU-/GPU-Ansicht, Programmliste, Leak-Radar.
App-Texte Englisch, Kommentare und Doku Deutsch.

## Ziele im Paket (`Package.swift`)
| Ziel | Rolle |
|---|---|
| `Headroom` | die App (AppKit + SwiftUI), `Sources/Headroom/` |
| `HeadroomChargeDaemon` | Root-Helfer für die Ladegrenze (SMC, XPC) |
| `ChargeLimitShared` | XPC-Protokoll für beide |
| `ProcessCore` | reine Prozessmessung ohne UI (Tabelle, Baum, Bytes) |

## Bauen und prüfen
- `./build.sh` → `Headroom.app`; `./package.sh` → DMG; Version in `VERSION`.
- `swift test`; Snapshots (Bilder der Oberfläche) über `SnapshotTests.swift`, opt-in.
- Oberfläche wird headless per Snapshot geprüft, nicht per Bildschirmsteuerung.

## Konzepte (gültige Reihenfolge)
1. `docs/CONCEPT-AI-DASHBOARD.md` – geht allem vor (AI-Knopf, Dashboard, Prozent, Routing).
2. `docs/CONCEPT-HEADROOM-NETZ.md` – Transport, Sicherheitstests, Menüleiste.
3. `docs/CONCEPT-AGENT-LITE.md` §1, §3 – Messung und Zuordnungsregeln für Agenten.
Ältere Konzepte (v1.2, Charge-Limit) sind umgesetzt.

## Pläne und Karten (`docs/architektur/`)
| Datei | Inhalt |
|---|---|
| `ai-dashboard.md` | Plan M-A1 … M-L2 (aktuell) |
| `ai-dashboard-ma1a-*.md` | M-A1a Karten und Fix (erledigt) |
| `headroom-netz-mf1-*.md` | M-F1 Karten und Review (erledigt) |

## Stand der Meilensteine
M1 ✓ · M-F1 ✓ · M-P1 ✓ · M-T1 ✓ · M-A1a ✓ · M-A1b ✓ · M-A1c ✓ (9cb83dd, Gerätetest offen) · M-A1d ✓ (alle Chats, Zeile Tätigkeit/Rolle; Gerätetest offen) · M-L1 ✓ (24,9 MB nach 5 min; nach 1 h 54 MB / Spitze 170 MB, Ursache offen, `messung-ml1.md`) · M-A1e ✓ (487a6ff: Status pulsiert, Hauptchats aufklappbar mit Agenten, Modell/Stufe, Last-Block; 233 Tests; CPU offen 3,4 % → M-L2; Gerätetest offen) · M-C1 ✓ (281dee3: Unix-Socket 0600 + `headroom-query` im Bundle, 313 Tests, zweitblick Z1–Z5 ohne hohen Befund; Footprint 25,9 MB, mit Abfrage alle 3 s 24,8 MB; Gerätetest offen: `sudo -u nobody nc -U` scheitert, 1 h Lauf) → **M-N1** (Fernabfrage per SSH, Sicherheit: Kartenplan Opus hoch; Nutzer bestätigt Installation auf `mbp`; Offen aus M-C1: O10 `since` aus fernem `at`, O11 Format-Erweiterung model/effort, Hinweis in Settings → Remote bei fehlendem Socket) → M-R1 → M-L2 (inkl. CPU offen 3,4 %) → M-C1 → M-N1 → M-R1 → M-L2.

**M-N1 geplant (2026-11-16), Bau steht aus:** Detailkonzept `ai-dashboard-mn1.md` (zweitblick: 14 Befunde, hoch 0, eingearbeitet), Karten `ai-dashboard-mn1-karten.md` (12 Karten, zweitblick 16 Befunde hoch 4 und zweiter Blick 5 Befunde hoch 0, alle eingearbeitet; Reviews `-mn1-review.md`, `-mn1-karten-review.md`). Testkette 313 → 394. Nutzer entschied: Fern-Items rechts von Headroom (lokale Item-Lage wird einmalig zurückgesetzt). Installation auf `mbp` nur nach ausdrücklichem Ja (nach Z5 fragen). Danach: Konzept „Agenten-Übersicht über alle Rechner“ (Fable, Übergabe `docs/uebergabe/2026-11-16-fable-konzept-uebersicht.md`: abgesetztes Fenster, Verlauf je Chat, Geräteverteilung, iPhone-Web-App, Zusammenführung mit Solo-Dashboard) – vor dem Bau von M-N1 oder parallel zum Gerätetest, Entscheidung des Nutzers.

**Konzept „Agenten-Übersicht“ (2026-11-16, Fassung 2):** `uebersicht-konzept.md` + Skizze `uebersicht-verlauf-skizze.svg`. Kern: drei Besitzer
(Headroom misst, Verteiler entscheidet, Solo kennt den Projektstand), zwei Oberflächen (Board in Headroom, Solo-Übersicht als einzige Web-Seite),
Headroom ohne Web/Port. Meilensteine M-Ü0 (Dauerbetrieb-Budget CPU + Speicher, Entscheidungstor) → M-Ü1 (Board, Zählung, „immer aufgeklappt“) →
M-Ü2 (Verlauf je Chat aus dem Transkript) → M-R1 → M-Ü3 (Geräteleiste) → M-Ü4 (`--hosts`, `sid`) → M-Ü5 (iPhone, überwiegend im Solo-Chat).
M-N1 bleibt unverändert und kommt davor. Nutzer am 2026-11-16: iPhone über `vrjo.eu` mit Passwort wie Solo-Plan M6 (Tailnet-Varianten
verworfen; aus Headroom gehen nur Zahlen hinaus, Positivliste in §7), Windows später, Reihenfolge = Default (M-N1 zuerst).
zweitblick: 12 Befunde (hoch 3) eingearbeitet, Nachprüfung 8 Befunde (hoch 0) eingearbeitet (§12 des Konzepts). Der Nachtrag (§7 neu) ist
noch nicht von zweitblick geprüft – vor den Karten von M-Ü4 nachholen. Noch nichts gebaut, nichts committet.
**Nächster Schritt:** Bau von M-N1 nach `ai-dashboard-mn1-karten.md` (Übergabe `docs/uebergabe/2026-11-16-bau-mn1.md`).

## Nie still zurückdrehen
Regeln in `docs/PROJECT-STATE.md` §3 (1024er-Einheiten, „Memory Used“-Formel,
`KERN_PROC_ALL`, `top -l 2`, kein Hover-Wachsen, kein Springen der Blase).
