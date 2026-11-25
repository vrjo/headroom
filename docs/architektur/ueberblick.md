# Überblick – Headroom (Stand 2026-11-17)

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
| [`lightweight-konzept.md`](lightweight-konzept.md), [`lightweight-karten.md`](lightweight-karten.md), [`messung-mlw1.md`](messung-mlw1.md) | M-LW1 Konzept, Karten, Messung |

## Stand der Meilensteine
M1 ✓ · M-F1 ✓ · M-P1 ✓ · M-T1 ✓ · M-A1a ✓ · M-A1b ✓ · M-A1c ✓ (9cb83dd, Gerätetest offen) · M-A1d ✓ (alle Chats, Zeile Tätigkeit/Rolle; Gerätetest offen) · M-L1 ✓ (24,9 MB nach 5 min; nach 1 h 54 MB / Spitze 170 MB, Ursache offen, `messung-ml1.md`) · M-A1e ✓ (487a6ff: Status pulsiert, Hauptchats aufklappbar mit Agenten, Modell/Stufe, Last-Block; 233 Tests; CPU offen 3,4 % → M-L2; Gerätetest offen) · M-C1 ✓ (281dee3: Unix-Socket 0600 + `headroom-query` im Bundle, 313 Tests, zweitblick Z1–Z5 ohne hohen Befund; Footprint 25,9 MB, mit Abfrage alle 3 s 24,8 MB; Gerätetest offen: `sudo -u nobody nc -U` scheitert, 1 h Lauf) → **M-N1** (Fernabfrage per SSH, Sicherheit: Kartenplan Opus hoch; Nutzer bestätigt Installation auf `mbp`; Offen aus M-C1: O10 `since` aus fernem `at`, O11 Format-Erweiterung model/effort, Hinweis in Settings → Remote bei fehlendem Socket) → M-R1 → M-L2 (inkl. CPU offen 3,4 %) → M-C1 → M-N1 → M-R1 → M-L2.

**M-N1 gebaut (2026-11-16, Commits 1e8839f … 6ae81c3), Gerätetest und Installation auf `mbp` offen:** K0–K8 erledigt, zweitblick Z0–Z67 ohne hohen Befund
(Nacharbeiten K1e, K4b, K5b, K6b aus den Befunden), `swift test` 409 Tests, 0 Fehler. **Messung A** (kein Host, `messung-mn1.md`): Läufe **ungültig**, weil das Fenster per Klick geöffnet wurde (Unified Log belegt:
die Spitzen 13–30 % CPU / 110 MB fallen auf das Öffnen, kein M-N1-Pfad, ssh nie aktiv). Ruhe-Grundlast bei geschlossenem Fenster ≈ **1,2 % CPU**
(Ziel < 0,3 % wohl nie erreicht; wie M-C1), Footprint-Rest nach Öffnen wie in M-L1 (44 MB). Messung A bei garantiert geschlossenem Fenster und die
Gegenmessung alt/neu (63c313f) stehen aus → in M-L2 (Zielfrage: 1-s-Takt, Agent-Sampler, Scan bei ~50 Chats). Messung B und Gerätetest (Anleitung in `messung-mn1.md`) macht der Nutzer; Installation auf `mbp` nur nach ausdrücklichem Ja.
Ablauf davor (Planstand): Detailkonzept `ai-dashboard-mn1.md` (zweitblick: 14 Befunde, hoch 0, eingearbeitet), Karten `ai-dashboard-mn1-karten.md` (12 Karten, zweitblick 16 Befunde hoch 4 und zweiter Blick 5 Befunde hoch 0, alle eingearbeitet; Reviews `-mn1-review.md`, `-mn1-karten-review.md`). Testkette 313 → 394. Nutzer entschied: Fern-Items rechts von Headroom (lokale Item-Lage wird einmalig zurückgesetzt). Installation auf `mbp` nur nach ausdrücklichem Ja (nach Z5 fragen). Danach: Konzept „Agenten-Übersicht über alle Rechner“ (Fable, Übergabe `docs/uebergabe/2026-11-16-fable-konzept-uebersicht.md`: abgesetztes Fenster, Verlauf je Chat, Geräteverteilung, iPhone-Web-App, Zusammenführung mit Solo-Dashboard) – vor dem Bau von M-N1 oder parallel zum Gerätetest, Entscheidung des Nutzers.

**Konzept „Agenten-Übersicht“ (2026-11-16, Fassung 2):** `uebersicht-konzept.md` + Skizze `uebersicht-verlauf-skizze.svg`. Kern: drei Besitzer
(Headroom misst, Verteiler entscheidet, Solo kennt den Projektstand), zwei Oberflächen (Board in Headroom, Solo-Übersicht als einzige Web-Seite),
Headroom ohne Web/Port. Meilensteine M-Ü0 (Dauerbetrieb-Budget CPU + Speicher, Entscheidungstor) → M-Ü1 (Board, Zählung, „immer aufgeklappt“) →
M-Ü2 (Verlauf je Chat aus dem Transkript) → M-R1 → M-Ü3 (Geräteleiste) → M-Ü4 (`--hosts`, `sid`) → M-Ü5 (iPhone, überwiegend im Solo-Chat).
M-N1 bleibt unverändert und kommt davor. Nutzer am 2026-11-16: iPhone über `vrjo.eu` mit Passwort wie Solo-Plan M6 (Tailnet-Varianten
verworfen; aus Headroom gehen nur Zahlen hinaus, Positivliste in §7), Windows später, Reihenfolge = Default (M-N1 zuerst).
zweitblick: 12 Befunde (hoch 3) eingearbeitet, Nachprüfung 8 Befunde (hoch 0) eingearbeitet (§12 des Konzepts). Der Nachtrag (§7 neu) ist
noch nicht von zweitblick geprüft – vor den Karten von M-Ü4 nachholen. Noch nichts gebaut, nichts committet.
**Nächster Schritt:** Bau von M-N1 nach `ai-dashboard-mn1-karten.md` (Übergabe `docs/uebergabe/2026-11-16-bau-mn1.md`).

**M-X1 gebaut (2026-11-16):** Codex-/agy-Läufe je Projekt als eine aufklappbare Zeile (`codex-agenten.md`).
**M-L2 / M-Ü0 Messrunde (2026-11-16):** Ruhe-CPU bei geschlossenem Fenster ≈ 0,7 % (≤ 1 % erfüllt, < 0,3 % unrealistisch bei 1-s-Takt, `messung-ml2.md`).
Dashboard offen 3,1 % → 2,5 % durch „3-s-Scan nur in RAM-/CPU-Ansicht“ (`messung-mu0.md`); Heap-Rückgabe (`MemoryRelief`, 032be02) wirkte nicht und ist wieder
entfernt (Footprint offen 37–38 MB, geschlossen 35 MB, Ursache Zerstückelung). Entscheidungstor M-Ü0 (2026-11-16, Nutzer: „Grenzen anheben“): angeheftetes Board ≤ 1,5 % CPU und ≤ 40 MB (Mittel über 1 h, Spitze ≤ 60 MB); geschlossen und Blase unverändert.

**M-Ü1 gebaut (2026-11-16/17, Commits 30a40d6 … 2064ebf), K11 (1-h-Messung angeheftet) offen:** Board als zweites Fenster, Einrasten, Takt-Stufe „angeheftet“, Zählung (Kopfzeile Chats/Agenten/waiting),
Reserve schrumpft nach 60 s, „Immer aufgeklappt“, „for n min“, Neuzeichnen nur bei geänderten Daten (`AgentsFeed`). Karten `uebersicht-mu1-karten.md`. Nacharbeit K10b (Blasen-Reserve zurücksetzen, „<1 %“ im Kopf, Logger static, Wackeltest) läuft.

**M-X2 gebaut (2026-11-17, Commits 5d2ff83 … 23a1b58, Messung 303b318):** Codex-/agy-Läufe stehen aufklappbar unter dem startenden Claude-Hauptchat (Konzept `codex-unter-claude.md`, Karten `codex-unter-claude-karten.md`,
Messung `messung-mx2.md`): Startumgebung (`CLAUDE_PID`, Sitzungs-ID) per `KERN_PROCARGS2` einmal je Lauf gelesen, strenger Parser (`LaunchEnvironment`), Zuordnung im Klassifizierer (Vorfahre/Startzeit, Läufe direkt unter launchd nur mit passender Sitzung), Falten im Sampler (`RunNesting`), Zählung/Signal (`workingAgents`, Warten vor Läufen).
Selbst gestartete Läufe ohne Chat bleiben eigene Zeile. Befund: SIP-Systemprogramme geben keine Umgebung heraus (nur Kopien in Tests). Gerätetest: Fälle 3–7 erfüllt, [G1] stabil, Kosten 0,54 % CPU. K5b entfällt vorerst (`/clear` ungetestet). 578 Tests, 0 Fehler. mbp-Update und Hinweis an den Solo-Chat [V1]/[V2] stehen beim Nutzer.

**M-Ü2 gebaut (2026-11-17, Commits 96bf138 … f9dcf1b), K11 (Gerätemessung) und Hover am Gerät offen:** Verlauf „letzte 60 min“ je aufgeklapptem Claude-Hauptchat aus dem Transkript (Konzept `uebersicht-konzept.md` E10–E13b, Karten `uebersicht-mu2-karten.md`, Messungen `messung-mu2.md`):
`TranscriptScan` (Byte-Struktur, kein Text), `HistoryBuilder`/`HistoryRules` (Phasen: Modell, Stufe, Zustand, Planmodus, Agent-Bahnen), `TranscriptHistoryReader` (Budget 2 MiB je Lauf, Zuwachs, Rückwärtssuche), Sampler (`historyCache`, 10 min Halten, reihum, nur bei offenem Dashboard),
Ansicht (Streifen mit Farbe = Modell, Höhe = Stufe, Achse + Summe, „wer war dran“, `AgentsHistoryView`), Hover mit Aufgabe (`PromptPeek` + `SecretRedaction`, Schalter „Show your prompt on hover“, Eingabetext nur im `@State`, nie gespeichert).
Reviews: K1–K4, K7, K9, K10 je zweitblick (keine hohen Befunde, alle behoben: K1b, K3c, K4b, K7b, K9b, K10b), Meilenstein-Review Astra high (4 Befunde) und zweitblick K5/K6 (5), Fix „S3-Fix“ + 2 Folgepunkte. 741 Tests, 0 Fehler.
Messung K3b: beide Bench-Grenzen verfehlt → Entscheidung Budget 2 MiB je Lauf (Nutzer bestätigen). Bewusst offen (niedrig): `historyNow` im Halte-Pfad, Feed veröffentlicht alle 3 s wegen `load`, 580 tiefere Agent-Dateien, `role == nil` räumt manuelles Aufklappen.

**M-Ü2b geplant (2026-11-17), noch nichts gebaut:** Codex- und agy-Läufe als Bahnen und vollständige Zeilen im Verlauf, dazu Feinschliff der Ansicht
(Punkt = Modell, keine Schrift im Balken, ein Rahmen je Chat, Rechner als Überschrift im Reiter `All`, nichts abgeschnitten). Konzept
`verlauf-codex-agy-konzept.md`, Skizze `verlauf-codex-agy-skizze.svg`. Quelle Codex: `~/.codex/sessions/…/rollout-*.jsonl` (nur Struktur);
agy in zwei Stufen nach Messkarte K0. Nächster Schritt: Karten für K7a/K7b (Feinschliff zuerst) und K0 durch `kartenplaner`.

**M-LW1 gebaut** (2026-11-18). Der Schalter unter Settings → PERFORMANCE setzt die Aufzeichnung des GPU-/Power-Verlaufs aus und lockert die Takte
nur im Lightweight-Modus. Bei offener TEMP-Ansicht werden diese Ansicht und die Temperatur in der Menüleiste weiterhin jede Sekunde aktualisiert.
Ein Fern-Mac sieht keine Watt, wenn die Leistungsmessung ruht. Der Watt-Totzonen-Teil (L10) wurde nach der Messung wieder entfernt.
Dazu (KZ, unabhängig vom Modus): Bei „Keep chats expanded“ klappt ein offener Chat 60 s nach dem Ende von „arbeitet“ von selbst zu, außer der Nutzer hat ihn von Hand geöffnet.
Mit Modus aus → an sank die mittlere CPU-Zeit bei offener Blase im CPU-Reiter (Z4) von 1,294 auf 1,019 s je 30 s, eine Ersparnis von etwa 0,28 s
von 1,29 s. Bei geschlossener Blase (Z1) lag die Änderung von 0,129 auf 0,109 s je 30 s im Rahmen der Schwankung.
Der maximale Footprint der Stichproben lag in Z1 bei 47 gegen 42 MB und in Z4 bei 122 gegen 115 MB (Modus aus gegen an); die Mittel (Z1 35,0 gegen 38,5 MB, Z4 111,8 gegen 96,8 MB, nur 6 Stichproben je Teil) belegen keinen Speichereffekt
(20 Messfenster zu 30 s je Modus, Board nicht angeheftet, [Messung des ausgelieferten Stands](messung-mlw1.md#ausgeliefert)).

**AGY-Runde geprüft (2026-11-25), M-K1 „Konsolidierung“ geplant, nichts gebaut:** Über HEAD `02babe7` liegen 77 geänderte und 15 neue
Quelldateien uncommittet (Abo-Nutzung, Solo-Aktivität, Orchestrator-Worker, Codex-Desktop, Antigravity-Verlauf, Geräte-Reiter).
Prüfbericht und Detailkonzept: [`konsolidierung-konzept.md`](konsolidierung-konzept.md). Kern: angeheftetes Board 74–78 MB / 1,61 % CPU
(über Budget), stetiger Zuwachs von Beobachtungs-Einträgen, Abo-Abfrage startet alle 120 s drei fremde Programme, `swift test` 1167 Tests
mit 10 roten, Fern-Mac liefert bei dunklem Bildschirm eingefrorene Werte, App-Texte teils deutsch. Nächster Schritt: Karten K0–K9
durch `kartenplaner` (Übergabe `docs/uebergabe/2026-11-25-konsolidierung-konzept.md`).

## Nie still zurückdrehen
Regeln in `docs/PROJECT-STATE.md` §3 (1024er-Einheiten, „Memory Used“-Formel,
`KERN_PROC_ALL`, `top -l 2`, kein Hover-Wachsen, kein Springen der Blase).
