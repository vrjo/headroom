# M-Ü2b K0 – Messung an diesem Mac

Gemessen am 17.11.2026 (CET). Bezug: `verlauf-codex-agy-konzept.md`, §1.2, §1.3, [B3], [B4], [B5], [V3]. Zuerst wurde (b) gestartet; während des Beobachtungsfensters liefen Vorprüfungen. Die hier verwendete abschließende Messreihe (a), (c), (d) folgte nach Ende von (b). Nur diese Datei wurde im Repo neu geschrieben. Prototypen und Metadaten liegen unter `/tmp/headroom-k0/`; keine Sitzungsinhalte wurden ausgegeben oder kopiert. Das erwähnte Auftragsdokument unter dem gesperrten Solo-Daten-Verzeichnis wurde nicht gelesen; Grundlage war der vollständige Auftrag im Chat.

Dateien heißen ausschließlich R1–R10 beziehungsweise T33/T62 (anonyme Beobachtungsnummern). Pfadschablonen: `~/.codex/sessions/…/rollout-<Zeit>-<id>.jsonl` und `~/.gemini/antigravity-cli/brain/<UUID>/.system_generated/logs/transcript.jsonl`. Keine Kennungen oder Umgebungswerte werden dokumentiert.

## (a)

Prototyp: `/tmp/headroom-k0/fds.swift`, gebaut mit `swiftc -O`. Je Gesamtabfrage: Größenabfrage und Auslesen von `proc_pidinfo(PROC_PIDLISTFDS)`, anschließend `proc_pidfdinfo(PROC_PIDFDVNODEPATHINFO)` für jeden Vnode-fd und Pfadfilter. Zeiten umfassen diese ganze Abfrage einschließlich Puffer und Filter, ohne `lsof`. Je Prozess 100 Wiederholungen, ohne verworfenen Aufwärmlauf; Median aus den beiden mittleren Werten. Der eigene Codex-Prozess wurde über wiederholtes `ps -o ppid=` in der Elternkette gefunden. Desktop-Kandidaten wurden über `pgrep -x codex` und den ausführbaren Programmpfad unterschieden.

| Prozess | fds (Anzahl) | Rollout-Treffer (Anzahl) | Genau ein Pfad? | Median (µs) | Maximum (µs) | Gleicher Treffer mit `lsof -p`? |
|---|---:|---:|---|---:|---:|---|
| Eigener `codex exec` | 55 | 1 | ja | 53,792 | 1.024,833 | ja |
| Desktop D1, Start 17.11. 12:51:36 CET | 21 | 0 | nein | 15,313 | 1.152,292 | nein, beide ohne Treffer |
| Desktop D2, Start 16.11. 19:51:28 CET | 85 | 4 | nein | 38,438 | 1.161,708 | ja, dieselben 4 Pfade |
| Desktop D3, Start 16.11. 19:51:37 CET | 14 | 0 | nein | 3,333 | 993,417 | nein, beide ohne Treffer |
| Desktop D4, Start 16.11. 19:52:01 CET | 23 | 0 | nein | 18,334 | 1.049,709 | nein, beide ohne Treffer |
| Desktop D5, Start 17.11. 12:35:47 CET | 22 | 0 | nein | 16,958 | 1.176,417 | nein, beide ohne Treffer |

Alle fd-Zahlen und Trefferzahlen blieben innerhalb ihrer 100 Abfragen gleich. Fehler: 0 fehlgeschlagene Listenabfragen, 0 fehlgeschlagene Vnode-Abfragen; kein `EPERM`. Eine erfolgreich gelesene fd-Liste mit 0 passenden Rollouts ist von einem API-Rückgabewert 0 zu unterscheiden. Die Gegenprobe lieferte dieselben Trefferzahlen; bei D1/D3/D4/D5 existiert kein Treffer, dessen Gleichheit bestätigt werden könnte.

Urteil: [B3] geht in Swift auf diesem Mac; für den eigenen Exec-Prozess ist genau eine Datei belegt. Desktop-Prozesse können mehrere Rollouts oder keines offen halten; eine generell eindeutige Prozess-zu-einer-Datei-Zuordnung ist dadurch nicht belegt. Der im Konzept vorgesehene erste Treffer ist technisch verfügbar, seine Auswahl bei vier Treffern bleibt eine Einschränkung.

## (b)

PID-Ermittlung ausschließlich mit `pgrep -x agy` und `pgrep -f antigravity`, Prozessliste ausschließlich mit `ps -o pid=,lstart=,comm= -p`. Im Dokument werden keine PIDs gespeichert. Zwei Prozesse waren beim Start vorhanden; der kurze Lauf verschwand vor der zweiten Probe. Ein Prozess blieb während aller 31 Proben vorhanden.

| Lauf | Prozessstart (CET) | Interaktiv? | Beobachtung |
|---|---|---|---|
| Agy I | 14.11.2026 22:17:35 | ja; stdin laut gezieltem `lsof -p` an Terminal | lebt über das gesamte Fenster von 304 s |
| Agy V | 17.11.2026 13:21:02 | offen; vor der stdin-Prüfung bereits beendet | bei Probe 0 vorhanden, bei Probe 1 nach 10 s beendet |

Fenster: 13:21:28–13:26:32 CET, 31 Proben über 304 s, Solltakt 10 s; tatsächliche Intervalle wegen Werkzeuglaufzeit 10–11 s. Beobachtet wurden nur Größe (Byte) und mtime (Unix-Sekunden) per `stat`, keine Inhalte. Die 76 zu Beginn vorhandenen Transkripte wurden wiederholt geprüft; auch die Abschlusszählung ergab 76 Dateien.

| Messung | Wert | Einheit / Bedeutung |
|---|---:|---|
| Beobachtete Transkripte | 76 | Dateien |
| Dateien mit Größenwachstum | 2 | Dateien |
| T33, Wachstum zwischen Probe 0 und 1 | 326 | Byte |
| T62, Wachstum zwischen Probe 0 und 1 | 1.831 | Byte |
| T33, Alter der neuen mtime bei Entdeckung | 8 | s |
| T62, Alter der neuen mtime bei Entdeckung | 7 | s |
| Spätere weitere Größenzunahmen | 0 | Ereignisse in den Proben 2–30 |
| Maximaler Rückstand der jüngsten mtime gegenüber einer Lebendprobe | 301 | s, am Fensterende |
| Belastbarer Nachlauf gegenüber tatsächlicher Prozessaktivität | nicht gemessen | s; weder Aktivitätszeitpunkt noch eindeutige Zuordnung belegt |

Wachstum trat auf, während Agy I lebte; Agy V war bei Entdeckung des Wachstums bereits beendet. Das beweist keine Verursachung durch Agy I. Die 7/8 s messen Entdeckungsalter, die 301 s das Alter der jüngsten Dateiänderung gegenüber einer Lebendprobe. Keiner dieser Werte ist eine belegte obere Schranke für die Verzögerung zwischen agy-Aktivität und Transkriptschreiben. Eine Lebendprobe allein belegt keine neue Prozessaktivität.

| Zuordnungskandidat | Agy I: Messwert | Eindeutig, ja/nein | Agy V: Messwert | Eindeutig, ja/nein |
|---|---|---|---|---|
| Prozessstart gegen Ordneranlagezeit (`stat %B`) | 0 exakte Treffer, 0 Ordner innerhalb ±2 s; nächster Abstand 59 s | nein | 0 exakte Treffer, 0 Ordner innerhalb ±2 s; nächster Abstand 5 s | nein |
| Offene `presence/<UUID>.lock` in gezieltem `lsof -p` | 0 UUID-Treffer | nein | nicht gemessen, Prozess schon beendet | nein, nicht belegt |
| Offener konkreter `brain/<UUID>`-Ordner in gezieltem `lsof -p` | 0 UUID-Treffer; nur je 1 allgemeiner `presence`-/`conversations`-Ordner | nein | nicht gemessen, Prozess schon beendet | nein, nicht belegt |
| UUID eines brain-Ordners im zeitlich passenden CLI-Log, ausschließlich `grep -Fc` | Logstart +1 s; 0 verschiedene UUIDs, 0 Trefferzeilen | nein | Logstart +0 s; 3 verschiedene UUIDs, 17 summierte Trefferzeilen | nein |

Die Startzeitnähe allein ist keine sichere Kennung; ±2 s ist hier nur eine explizite Zusatz-Zählspanne, keine neue Zuordnungsregel. Die Logzählung prüfte jeden vorhandenen brain-Ordnernamen einzeln; keine Logzeile und kein UUID-Wert wurde ausgegeben. Nachträgliche Zählung nach Ende von Agy V kann seine offenen Dateien oder Umgebung zur Laufzeit nicht rekonstruieren.

Urteil: Wachstum während eines lebenden agy-Prozesses ist beobachtet, Prozess → UUID jedoch durch keinen Kandidaten eindeutig belegt; nach [B5] gilt Stufe B. Der tatsächliche Transkript-Nachlauf und die Interaktivität des bereits beendeten kurzen Laufs bleiben offen.

## (c)

Prototyp: `/tmp/headroom-k0/scan.swift`, gebaut mit `swiftc -O`. Byte-Zustandsmaschine mit Objekt-/Arraytiefe, Zeichenketten- und Escape-Zustand; Schlüsselvergleich ohne Kopie über Kandidatenmasken. Nur Tiefe 1 `timestamp`, `type`, Tiefe 2 `payload.type` und bei erkanntem `turn_context` `payload.model`, `payload.effort`; ausgewählte Werte maximal 64 Byte, sonst kein Kopieren von Werten. Eingabepuffer 262.144 Byte (256 KiB), Fortsetzung des Zustands über Puffer- und Schrittgrenzen. Keine vollständigen Zeilen im Speicher, kein JSON-Decoding. Zahlen und Rohwerte der Felder werden nicht ausgegeben, nur Ereigniszählungen.

Auswahl: die zehn größten aus 576 Rollout-Dateien, absteigend nach Größe, vor der abschließenden Reihe in einem Metadatenmanifest eingefroren. Es wird nur bis zur eingefrorenen Größe gelesen. Zeitmessung mit monotoner Uhr über Lesen und Scannen je 2.097.152 Byte (2 MiB). Median/Maximum umfassen ausschließlich volle 2-MiB-Schritte, Restblock separat. Je Datei ein vollständiger Durchlauf; keine Aussage über kalten Dateisystemcache. Nach Vorprüfungen dürfte der Cache warm sein. Längste Zeile einschließlich LF, sofern vorhanden.

Vor jeder einzelnen zeitgemessenen Datei wurden `pgrep -x swift-build` und `pgrep -x swift-frontend` geprüft: jeweils 0 Prozesse, Wartezeit jeweils 0 s. Der Wartepfad des Hilfsskripts prüft bei einem Treffer alle 60 s, höchstens 600 s. Lastzahlen stammen jeweils unmittelbar davor aus `uptime` (1/5/15 min, dimensionslos). RSS aus `/usr/bin/time -l`, `maximum resident set size`, je neu gestartetem Prototyp.

| Datei | Größe (Byte) | Längste Zeile (Byte) | Volle Schritte (Anzahl) | Median (ms/2 MiB) | Maximum (ms/2 MiB) | Restblock (ms) | Max-RSS (Byte) | Last 1/5/15 min |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| R1 | 18.406.013 | 17.189.168 | 8 | 3,379 | 4,681 | 2,533 | 6.438.912 | 2,68 / 2,69 / 3,05 |
| R2 | 6.350.428 | 1.003.512 | 3 | 3,451 | 4,017 | 0,136 | 6.438.912 | 2,68 / 2,69 / 3,05 |
| R3 | 4.284.344 | 1.254.817 | 2 | 4,079 | 4,563 | 0,206 | 6.438.912 | 2,68 / 2,69 / 3,05 |
| R4 | 3.493.715 | 1.944.512 | 1 | 4,064 | 4,064 | 2,257 | 6.438.912 | 2,68 / 2,69 / 3,05 |
| R5 | 3.035.722 | 875.871 | 1 | 4,902 | 4,902 | 1,403 | 6.438.912 | 2,68 / 2,69 / 3,05 |
| R6 | 3.021.688 | 1.089.722 | 1 | 4,209 | 4,209 | 1,431 | 6.438.912 | 2,68 / 2,69 / 3,05 |
| R7 | 2.973.491 | 91.118 | 1 | 4,200 | 4,200 | 1,552 | 6.438.912 | 2,68 / 2,69 / 3,05 |
| R8 | 2.846.687 | 106.532 | 1 | 4,158 | 4,158 | 1,268 | 6.438.912 | 2,68 / 2,69 / 3,05 |
| R9 | 2.510.239 | 78.060 | 1 | 4,149 | 4,149 | 0,661 | 6.438.912 | 2,68 / 2,69 / 3,05 |
| R10 | 2.466.416 | 84.483 | 1 | 4,355 | 4,355 | 0,709 | 6.438.912 | 2,68 / 2,69 / 3,05 |

| Datei | `task_started` (Anzahl) | `task_complete` (Anzahl) | `turn_aborted` (Anzahl) | `turn_context` (Anzahl) |
|---|---:|---:|---:|---:|
| R1 | 2 | 2 | 0 | 2 |
| R2 | 24 | 23 | 1 | 24 |
| R3 | 2 | 2 | 0 | 2 |
| R4 | 1 | 1 | 0 | 1 |
| R5 | 1 | 1 | 0 | 1 |
| R6 | 1 | 1 | 0 | 1 |
| R7 | 1 | 1 | 0 | 2 |
| R8 | 1 | 1 | 0 | 2 |
| R9 | 1 | 1 | 0 | 1 |
| R10 | 1 | 1 | 0 | 2 |
| Summe | 35 | 34 | 1 | 38 |

Urteil: Das begrenzte Feldprofil ist auf diesen zehn Dateien in Swift messbar; Maximum 4,902 ms je vollem 2-MiB-Schritt, Max-RSS 6.438.912 Byte auch bei der 17.189.168-Byte-Zeile. Das ist eine Prototypmessung, kein Nachweis für den kompletten produktiven Verlaufsleser oder dessen Speicherzuwachs. Der Prototyp ist kein vollständiger JSON-Validator; Modell/Stufe werden nur nach bereits erkanntem oberem `turn_context` erfasst, setzen dort also `type` vor `payload` voraus. Andere Schlüsselreihenfolgen und fehlerhafte Eingaben sind damit nicht allgemein abgesichert; die Produktimplementierung und ihre Tests bleiben K2 vorbehalten.

## (d)

Eigener Prozess: exakt die vorgegebene Pipeline `env | cut -d= -f1 | grep -E '^(SOLO|HEADROOM|CLAUDE)' | sort -u`. Für Agy I wurde die vorgegebene gezielte `ps -Eww -o command= -p`-Pipeline verwendet; die ungefilterte Ausgabe wurde weder gespeichert noch angezeigt. Das nach der Filterung verbleibende `=` wäre entfernt worden; es gab keinen Treffer.

| Quelle | `SOLO*` (Namen) | `HEADROOM*` (Namen) | `CLAUDE*` (Namen) | Gesamt (Namen) |
|---|---:|---:|---:|---:|
| Eigene Werkzeug-Prozessumgebung | 0 | 0 | 33 | 33 |
| Agy I, weiter lebend | 0 | 0 | 0 | 0 |
| Agy V | nicht gemessen | nicht gemessen | nicht gemessen | Prozess bereits beendet |

Die 33 Namen der eigenen Umgebung, ohne Werte:

| Name |
|---|
| `CLAUDECODE` |
| `CLAUDE_AGENT_SDK_MCP_NO_PREFIX` |
| `CLAUDE_AGENT_SDK_VERSION` |
| `CLAUDE_CODE_ACCOUNT_UUID` |
| `CLAUDE_CODE_CHILD_SESSION` |
| `CLAUDE_CODE_DESKTOP_APP_VERSION` |
| `CLAUDE_CODE_DISABLE_CRON` |
| `CLAUDE_CODE_DISABLE_TERMINAL_TITLE` |
| `CLAUDE_CODE_EAGER_FLUSH` |
| `CLAUDE_CODE_EMIT_STARTUP_TIMING` |
| `CLAUDE_CODE_EMIT_TOOL_USE_SUMMARIES` |
| `CLAUDE_CODE_ENABLE_ASK_USER_QUESTION_TOOL` |
| `CLAUDE_CODE_ENABLE_SDK_FILE_CHECKPOINTING` |
| `CLAUDE_CODE_ENTRYPOINT` |
| `CLAUDE_CODE_EXECPATH` |
| `CLAUDE_CODE_HOST_SESSION_ID` |
| `CLAUDE_CODE_HOST_SHORT_TEMP_DIRS` |
| `CLAUDE_CODE_MAX_SUBAGENT_SPAWN_DEPTH` |
| `CLAUDE_CODE_MESSAGING_SOCKET` |
| `CLAUDE_CODE_MESSAGING_TOKEN` |
| `CLAUDE_CODE_OAUTH_SCOPES` |
| `CLAUDE_CODE_ORGANIZATION_UUID` |
| `CLAUDE_CODE_REPORT_FINDINGS` |
| `CLAUDE_CODE_SDK_HAS_HOST_AUTH_REFRESH` |
| `CLAUDE_CODE_SESSION_ATTENDED` |
| `CLAUDE_CODE_SESSION_ID` |
| `CLAUDE_CODE_SIMPLE` |
| `CLAUDE_CODE_STARTUP_FAILURE_RESULTS` |
| `CLAUDE_CODE_TERMINAL_MCP_TOOLS` |
| `CLAUDE_CODE_USER_EMAIL` |
| `CLAUDE_EFFORT` |
| `CLAUDE_PID` |
| `CLAUDE_PREVIEW_CLASSIFIER_FLOOR` |

Urteil: `HEADROOM_TASK` ist in der eigenen Prozessumgebung und in der vorgegebenen gefilterten Abfrage des weiter lebenden agy-Prozesses nicht vorhanden. Die Abfrage der Umgebung des kurzen agy-Laufs war nach dessen Ende nicht mehr möglich; daraus folgt keine Aussage über seine Startumgebung. [V3] ist für diese beiden messbaren Umgebungen nicht umgesetzt belegt; der Konzeptstandard „run“ bleibt passend.

## Tor

agy: Stufe B

[B3] in Swift: geht

Nachlauf des agy-Transkripts: nicht gemessen; maximal beobachteter mtime-Rückstand zur Lebendprobe 301 s, ohne belegte Zuordnung oder Aktivitätsreferenz.


## K6 Farbprüfung

sRGB → lineares RGB → XYZ (D65) → CIE-Lab; ΔE 1976. Machado, Oliveira, Fernandes 2009, Stärke 1,0; simuliertes lineares RGB auf [0, 1] begrenzt.

Grenzen: normal ≥ 30 für Paare mit Codex oder agy, Simulationen ≥ 14; alle sieben Töne zu Nebula.void normal ≥ 43. Codex #10A37F und agy #4285F4 bleiben unverändert. Keine Aufhellung nötig.

Begründung: Das schwächste Paar der bestehenden Claude-Palette liegt bei 11,9 (Opus/Sonnet Deutan); 14 liegt darüber.

| Paar | Normal | Protan | Deutan | Tritan |
|---|---:|---:|---:|---:|
| Fable / Opus | 66.7 | 45.0 | 29.7 | 65.0 |
| Fable / Sonnet | 39.0 | 14.9 | 25.1 | 48.8 |
| Fable / Haiku | 90.3 | 78.6 | 83.5 | 61.4 |
| Fable / Other | 48.0 | 47.1 | 47.9 | 48.0 |
| Fable / Codex | 63.5 | 39.6 | 38.9 | 52.1 |
| Fable / agy | 65.2 | 60.3 | 69.7 | 48.7 |
| Opus / Sonnet | 91.2 | 30.1 | 11.9 | 105.4 |
| Opus / Haiku | 53.8 | 35.7 | 58.3 | 82.8 |
| Opus / Other | 67.7 | 31.8 | 23.7 | 66.2 |
| Opus / Codex | 112.8 | 51.8 | 26.9 | 97.5 |
| Opus / agy | 60.1 | 22.7 | 47.7 | 91.1 |
| Sonnet / Haiku | 93.5 | 64.2 | 59.0 | 51.9 |
| Sonnet / Other | 44.8 | 36.9 | 35.6 | 52.4 |
| Sonnet / Codex | 40.9 | 38.4 | 37.0 | 21.2 |
| Sonnet / agy | 61.5 | 46.5 | 45.3 | 26.2 |
| Haiku / Other | 75.0 | 60.1 | 63.0 | 23.1 |
| Haiku / Codex | 118.8 | 84.2 | 77.9 | 36.9 |
| Haiku / agy | 35.1 | 22.8 | 20.4 | 25.9 |
| Other / Codex | 49.1 | 27.0 | 17.6 | 36.6 |
| Other / agy | 57.5 | 53.9 | 59.0 | 32.0 |
| Codex / agy | 92.6 | 74.1 | 71.6 | 17.6 |
| Fable / Nebula.void | 91.1 | – | – | – |
| Opus / Nebula.void | 89.5 | – | – | – |
| Sonnet / Nebula.void | 82.8 | – | – | – |
| Haiku / Nebula.void | 84.3 | – | – | – |
| Other / Nebula.void | 43.4 | – | – | – |
| Codex / Nebula.void | 73.3 | – | – | – |
| agy / Nebula.void | 80.9 | – | – | – |

Urteil: erfüllt mit Grenze 14 (Nutzerentscheidung 2026-11-17)
