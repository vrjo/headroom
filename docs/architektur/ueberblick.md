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

## Nie still zurückdrehen
Regeln in `docs/PROJECT-STATE.md` §3 (1024er-Einheiten, „Memory Used“-Formel,
`KERN_PROC_ALL`, `top -l 2`, kein Hover-Wachsen, kein Springen der Blase).
