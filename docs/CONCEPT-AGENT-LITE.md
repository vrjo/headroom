# Konzept: Headroom Agents – leichte Sicht auf die Last der KI-Agenten

Stand 2026-11-15. Ziel: eine zweite, sehr kleine Menüleisten-App, die zeigt, **wie viel RAM und
CPU jedes Projekt und jeder Chat** von Claude Code, Codex und Antigravity gerade verursacht –
samt allem, was der Agent gestartet hat (Tests, Dev-Server, Test-Browser).
App-UI Englisch, Kommentare Deutsch, wie im Hauptprojekt.

---

## 1. Was heute gemessen wurde (Grundlage, nicht Annahme)

Messung am 2026-11-15 auf diesem Mac, mit `ps`, `lsof` und `footprint`:

| Befund | Wert |
|---|---|
| Headroom selbst | 59 MB Footprint (`footprint 81950`), RSS 39 MB |
| Laufende Claude-Code-Sitzungen (`…/claude-code/<ver>/…/MacOS/claude`) | 30 Prozesse, 13–255 MB je Prozess |
| Größter Baum unter einer Sitzung (Shooter) | **1 030 MB** – davon ~870 MB „Google Chrome for Testing“ + node |
| Sitzung Sprachapp während `vitest` | 530 MB, **186 % CPU** (zwei node-Worker) |
| Claude-Desktop-App (Electron, ohne CLI-Sitzungen) | Renderer allein 565 MB |
| Codex (in ChatGPT.app) | ein `codex app-server` (cwd `/`) + 11 Helfer, je 9–79 MB |
| Antigravity | nur `agy`-CLI (`~/.local/bin/agy`), keine Antigravity-IDE installiert |
| Vor jeder Claude-Sitzung | ein `disclaimer`-Wrapper mit 0 MB – ignorieren |

Schluss: Die Last steckt **nicht** im Agentenprozess selbst, sondern in seinen Kindern.
Eine Sicht, die nur „claude: 150 MB“ zeigt, verfehlt das Ziel. Zählen muss der ganze Baum.

### Zuordnungsquellen (alle verifiziert)

1. **`~/.claude/sessions/<pid>.json`** – je laufendem Claude-Code-Prozess eine Datei mit
   `pid`, `sessionId`, `cwd`, `name` (der Chat-Titel aus der App), `status` (`busy`/`idle`),
   `entrypoint` (`claude-desktop` oder CLI), `startedAt`. Das ist die Brücke PID → Chat.
   Kostenlos: eine kleine JSON-Datei je neuer PID, neu lesen nur bei geänderter mtime.
2. **cwd jedes eigenen Prozesses** über `proc_pidinfo(PROC_PIDVNODEPATHINFO)` – funktioniert für
   Prozesse des eigenen Nutzers ohne Rechte (Agenten laufen alle als Nutzer).
3. **Codex-Threads**: `~/.codex/sessions/JJJJ/MM/TT/rollout-*.jsonl`, erste Zeile
   `session_meta` mit `cwd`. Der `app-server` selbst läuft in `/`, seine Kindprozesse (Shell-
   Befehle) laufen im cwd des Threads.
4. **Scratchpad-Pfade** enthalten das Projekt: `/private/tmp/claude-501/-Users-gab-Documents-LLM-Shooter/…`
   → Projekt „Shooter“. Gemessen: ein Codex-Thread lief genau dort.
5. **Worktrees** `…/<Projekt>/.claude/worktrees/agent-…` → gehören zu `<Projekt>`.

---

## 2. Entscheidung: eigene App, nicht ein Modus in Headroom

| | Modus in Headroom | Eigene App „Headroom Agents“ (**gewählt**) |
|---|---|---|
| RAM | SwiftUI, Charts, Timeline, Leak-Radar bleiben geladen → ≥ 59 MB | AppKit + `NSMenu`, keine Historie → Ziel ≤ 20 MB |
| Risiko | Eingriff in die 2 300-Zeilen-`NebulaView` und das Modell | Hauptapp bleibt unberührt |
| Nutzen | eine App | läuft auch allein, wenn Headroom aus ist |

Code-Teilung: ein neues Bibliotheksziel **`ProcessCore`** mit den reinen Mess-Funktionen
(Aufzählung über `KERN_PROC_ALL`, `proc_pid_rusage`-Footprint und CPU-Delta, cwd, Pfad).
Headroom wird in Meilenstein 1 **nicht** umgestellt (keine Regressionen); erst wenn die neue
App stabil ist, optional in einem eigenen Schritt.

Bewusst **kein** SwiftUI: allein das Laden von SwiftUI kostet einen zweistelligen MB-Betrag.
Dieser Wert ist in M1 zu messen (leere AppKit-App vs. leere SwiftUI-App), bevor die Regel fällt –
fällt der Unterschied unter 5 MB, ist SwiftUI erlaubt.

---

## 3. Zuordnungsregeln (Herzstück)

Jeder Prozess des Nutzers landet in genau einem Eimer. Reihenfolge = Vorrang:

1. **Agentenwurzel finden**: den Elternpfad hochgehen bis zum ersten Prozess, der eine Wurzel ist:
   - Claude Code: Programmname `claude` **und** Datei `~/.claude/sessions/<pid>.json` existiert
     (CLI ohne Datei: Wurzel ohne Chat-Titel, Name = cwd-Ordner).
   - Codex: `codex` aus `CodexCLI.app` oder ein eigenständiges `codex`-Binary.
   - Antigravity: `agy` sowie (vorbereitet, ungetestet) Prozesse unter `Antigravity.app`.
   Die Wurzel samt allen Nachfahren bildet den **Chat-Eimer**.
2. **Codex-Sonderfall**: Der `app-server` bedient alle Threads. Seine Nachfahren werden nach
   **eigenem cwd** in Projekt-Eimer geteilt; der Server selbst und die `Codex (Aperitif…)`-Helfer
   zählen als „Codex App“ (Grundlast). Thread-Titel: Default = Projektordner; echten Titel nur,
   wenn er sich in M2 sicher aus `~/.codex` lesen lässt (offen, siehe §8).
3. **Waisen**: Prozesse mit `ppid 1`, deren cwd in einem bekannten Projektordner liegt (z. B.
   liegengebliebene `vite`/`next dev`-Server – heute 6 Stück gemessen), kommen unter das Projekt
   als Zeile **„Left running“**. Das ist der praktischste Teil: vergessene Dev-Server sichtbar.
   „Bekannt“ = cwd irgendeiner laufenden oder in `~/.claude/projects` vorhandenen Sitzung.
4. **App-Grundlast**: Claude.app, ChatGPT.app, Gemini.app, Antigravity.app (Bundle-Pfad) –
   je eine Zeile ohne Projekt. Erfasst über die bestehende Regel „äußerstes `.app`-Bundle“.
5. Alles andere wird ignoriert (nicht gezählt, nicht gezeigt).

**Projekt bestimmen** aus cwd: Worktree-Suffix `/.claude/worktrees/*` abschneiden;
Scratchpad-Slug `-Users-…-<Name>` zurück in einen Pfad wandeln und prüfen, ob es ihn gibt;
sonst Git-Wurzel (Ordner mit `.git` aufwärts, max. 6 Ebenen, Ergebnis je Pfad zwischenspeichern);
sonst der cwd-Ordner selbst. Anzeigename = letzter Pfadteil.

**Werte**: RAM = Summe `ri_phys_footprint` (wie Aktivitätsanzeige „Speicher“), CPU = Summe des
Deltas `ri_user_time + ri_system_time` seit letzter Messung, 100 % = ein Kern (wie `top`).
Fremde Prozesse (andere uid) kommen nicht vor – Agenten laufen als Nutzer, also kein `top` nötig.

---

## 4. Oberfläche

**Menüleiste**: Symbol + kompakter Text `AI 3.4 GB` (Summe aller Agenten-Eimer ohne App-Grundlast).
Farbe nur, wenn die Agenten-CPU-Summe > 200 % (gelb) / > 400 % (rot) über 10 s liegt.
Einstellung: Text ein/aus (aus = nur Symbol, spart die Hintergrundmessung, siehe §5).

**Menü** (`NSMenu` mit eigenen Zeilen-Views, feste Höhe 22 pt, Breite 360 pt – kein Springen):

```
Claude Code                         2.9 GB   214 %
  ▸ Shooter                 (14)    1.4 GB    25 %
      ● Physics tuning              1.0 GB    25 %   busy
      ○ Level editor                 91 MB     0 %   idle
      Left running: vite :5262       58 MB     0 %
  ▸ Sprachapp                        530 MB   186 %
Codex                                420 MB     1 %
  ▸ Shooter (scratchpad)              37 MB     0 %
  App                                383 MB     1 %
Antigravity                           18 MB     0 %
──────────
Apps (UI): Claude 1.1 GB · ChatGPT 0.4 GB · Gemini 18 MB
──────────
Sort by: CPU / Memory            Quit Headroom Agents
```

- Hierarchie Werkzeug → Projekt → Chat; Untermenü eines Chats zeigt die Prozesse
  (Name, PID, RAM, CPU) – eingeklappt, damit das Hauptmenü kurz bleibt.
- Projekte mit mehr als 5 idle-Chats < 50 MB: diese zu „+ 9 idle sessions (310 MB)“ zusammenfassen.
- Sortierung innerhalb jeder Ebene nach gewählter Größe, absteigend; Gleichstand nach Name.
- `●` busy, `○` idle (aus `status` der Sitzungsdatei); Codex/agy ohne Status: kein Punkt.
- Zahlenformat wie Headroom (`ByteFormat`, 1024er-Basis, „GB“).
- Aktionen v1: nur **Reveal in Finder** (Projektordner) und **Copy PID**. Beenden kommt erst in
  M3 und nur für „Left running“ (sanft: SIGTERM, Bestätigung) – Agenten selbst nie beenden.

---

## 5. Leichtgewicht als hartes Kriterium

| Zustand | Takt | Was passiert |
|---|---|---|
| Menü zu, Text aus | **kein Timer** | nichts |
| Menü zu, Text an | 15 s, Toleranz 5 s | Aufzählung + Footprint, keine JSON-Dateien, keine cwd-Abfrage für bekannte PIDs |
| Menü offen | 2 s | voller Lauf, Menüzeilen in-place aktualisieren (`NSMenu` nicht neu bauen) |

- Kein Schreiben auf Platte, keine Historie, keine Icons laden (Text-Symbol statt `NSImage` je App).
- Zwischenspeicher je PID (`ProcessIdentity` = pid + Startzeit, wie Headroom): Pfad, cwd, Projekt,
  Sitzungsdaten. Bei PID-Ende löschen. Ziel: Speicher wächst nicht mit der Laufzeit.
- `~/.claude/sessions/` nicht per FSEvents beobachten, sondern nur beim Lauf für **neue** PIDs
  lesen und bei offenem Menü einmal je 10 s die mtime der bekannten Dateien prüfen (Status busy/idle).

**Abnahmewerte** (mit `footprint <pid>` und `top -l 2 -pid`):
- Footprint ≤ 20 MB nach Start, ≤ 22 MB nach 1 h mit wechselnden Sitzungen.
- CPU im Mittel ≤ 0,1 % bei geschlossenem Menü (Text an), ≤ 2 % bei offenem Menü.
- Ein Lauf ≤ 15 ms bei ~900 Prozessen (in Tests messen, Wert ins Log).

---

## 6. Datei-Landkarte

| Datei | Inhalt |
|---|---|
| `Package.swift` | neue Ziele `ProcessCore` (Bibliothek) und `HeadroomAgents` (Programm), Test-Ziel `ProcessCoreTests` |
| `Sources/ProcessCore/ProcessTable.swift` | `KERN_PROC_ALL`, Identität, Footprint, CPU-Delta, Pfad, cwd – aus `ProcessScanner` übernommen, nicht verschoben |
| `Sources/ProcessCore/ByteFormat.swift` | Kopie des Formatierers (oder Verschiebung, falls Headroom in M4 umstellt) |
| `Sources/HeadroomAgents/AgentClassifier.swift` | Regeln §3: Wurzel, Codex-Teilung, Waisen, App-Grundlast – reine Funktion, testbar |
| `Sources/HeadroomAgents/ProjectResolver.swift` | cwd → Projekt (Worktree, Scratchpad-Slug, Git-Wurzel), mit Cache |
| `Sources/HeadroomAgents/SessionSources.swift` | `~/.claude/sessions/*.json`, `~/.codex/sessions` (nur `session_meta`) |
| `Sources/HeadroomAgents/AgentsMenu.swift` | `NSStatusItem`, `NSMenu`, Zeilen-Views, In-place-Update |
| `Sources/HeadroomAgents/main.swift` | Start, Timer gemäß §5, Login-Item-Option (`SMAppService`) |
| `build.sh` | zweites Bundle `Headroom Agents.app`, eigene Bundle-ID `…headroom.agents`, `LSUIElement` |
| `Tests/ProcessCoreTests/…` | Klassifizierer mit festen Prozesslisten (Fixture aus der Messung §1) |

---

## 7. Meilensteine

1. **M1 – Kern und Messbeweis**: `ProcessCore`, leere Menüleisten-App, Messung AppKit vs. SwiftUI.
   Fertig wenn: App startet, zeigt Gesamtsumme Claude-Code-Bäume, Footprint gemessen und notiert.
2. **M2 – Zuordnung**: Klassifizierer, Projekt-Auflösung, Sitzungsdateien, Codex-Teilung, Waisen.
   Fertig wenn: Tests mit Fixture grün; Live-Summe je Projekt weicht < 5 % von einer `ps`-Summe
   derselben PIDs ab; der Shooter-Baum mit Chrome for Testing erscheint unter seinem Chat.
3. **M3 – Menü fertig**: Hierarchie, Sortierung, Zusammenfassen, busy/idle, Reveal, Copy PID,
   „Left running“ beenden mit Bestätigung. Fertig wenn: Menü springt beim Aktualisieren nicht
   (Bildschirmaufnahme 30 s offen), Abnahmewerte §5 erfüllt.
4. **M4 (optional)** – Headroom nutzt `ProcessCore`; in Headroom eine Zeile „AI agents: 3.4 GB“,
   die Headroom Agents öffnet, falls installiert.

---

## 8. Offene Punkte mit gewähltem Default

| Punkt | Default |
|---|---|
| Codex-Thread-Titel | Projektordner zeigen; Titel nur, wenn in M2 eine stabile Quelle in `~/.codex` gefunden wird |
| Antigravity-IDE (nicht installiert) | Erkennung über Bundle-Pfad `Antigravity.app` vorbereitet, als „ungetestet“ markiert |
| Gemini.app | nur App-Grundlast, keine Chats (keine lokale Sitzungsquelle bekannt) |
| Claude-App-Renderer (565 MB) einzelnen Chats zuordnen | nicht möglich (ein Renderer für alle) → Grundlast |
| GPU-Last je Agent | weggelassen; kostet IORegistry-Abfragen, Nutzen gering |
| Token-/Kostenverbrauch je Chat | nicht Teil dieses Konzepts (andere Frage als Rechnerlast) |
| Name | „Headroom Agents“; Bundle neben Headroom im selben Repo |

## 9. Nebenbefund für Headroom selbst

Headroom liegt bei 59 MB Footprint. Bevor dort optimiert wird: `vmmap --summary` und
`footprint -w` je Region messen, um zu sehen, ob SwiftUI/Charts, Bilder oder die Timeline-Daten
dominieren. Kein Umbau ohne diese Zahl.

## 10. Messung M1

Stand 2026-11-15, Apple Silicon, macOS 26. Messung mit `footprint -f bytes <pid>` (Wert
`phys_footprint`, 1 MiB = 1 048 576 Byte, die Spalte „MB“ in der Tabelle ist MiB) und
`top -l 2 -pid <pid> -stats cpu`. Probe-Apps liegen nicht im Repo; sie zeigen nur ein
`NSStatusItem` mit Text, die SwiftUI-Fassung hängt zusätzlich eine `NSHostingView` mit
`Text` an einen Menüeintrag (Menü nie geöffnet).

| Lauf | Laufzeit | Footprint (Byte) | Footprint (MB) | CPU |
|---|---|---|---|---|
| Probe AppKit, Lauf 1–3 | je 20 s | 11 928 296 / 11 977 448 / 12 124 904 | 11,4 / 11,4 / 11,6 | – |
| Probe SwiftUI + NSHostingView, Lauf 1–3 | je 20 s | 13 108 016 / 13 189 936 / 13 271 856 | 12,5 / 12,6 / 12,7 | – |
| `Headroom Agents.app` (M1) | 58 s | 13 828 912 | 13,2 | 0,0 % (2. `top`-Probe) |

Zusätzliche Einzelläufe derselben Probes: AppKit 12 026 600 B (11,5 MB), SwiftUI 13 075 296 B
(12,5 MB). Ein allererster Lauf nach dem Übersetzen zeigte 11 MB gegen 16 MB (Kaltstart,
nicht wiederholbar; `footprint` ohne `-f bytes` rundet auf ganze MB).

**Folgerung zu §2**: Der Unterschied beträgt im Mittel **rund 1,1 MB** (Spanne 1,0–1,3 MB),
also unter der 5-MB-Grenze des Konzepts. Nach der dort genannten Regel wäre SwiftUI damit
erlaubt. Einschränkung: gemessen ist nur das Laden von SwiftUI samt einer `NSHostingView`,
nicht eine geöffnete, gerenderte SwiftUI-Menüansicht und nicht Charts. M1 bleibt bei reinem
AppKit; die Entscheidung über SwiftUI bleibt dem Konzeptinhaber.

**Abnahme §5 (Stand M1)**: Footprint 13,2 MB nach 58 s (Ziel ≤ 20 MB) – erfüllt. CPU bei
geschlossenem Menü 0,0 % in der `top`-Probe (nur eine Sekunde Mittel, kein Langzeitwert).

**Laufzeit je Messlauf** (`os_log`, Subsystem `com.headroom.app.agents`, Hauptfaden, 426
eigene Prozesse von ~900, 29 Sitzungen): erster Lauf 29,1 ms Messung + 12,9 ms Menüaufbau
(kalt: Pfad und cwd aller Prozesse werden einmal gelesen), danach 3,2–5,2 ms Messung + 0,5–2,3 ms
Menü. Der Kaltlauf liegt über dem 15-ms-Ziel, alle späteren Läufe deutlich darunter.
Der Test `testScanTimeStaysSmall` meldet im Debug-Build 2,4 ms für einen warmen Lauf.

**Plausibilität der Summe**: Die App meldete zuletzt 7 457 115 072 B (6,95 GB) für 29
Claude-Code-Bäume (48 Prozesse). Dieselben 48 PIDs, kurz danach per `footprint` einzeln
addiert: 7 469 403 360 B – Abweichung **0,16 %** (zeitlich versetzt um etwa 10 s, Prozesse
verändern sich laufend). Die `ps`-RSS-Summe derselben 48 PIDs liegt bei 3,49 GB und ist
**kein** Vergleichswert: RSS zählt komprimierten Speicher nicht mit, `phys_footprint` schon
(deshalb gilt die Footprint-Summe als Referenz, wie in §3).
