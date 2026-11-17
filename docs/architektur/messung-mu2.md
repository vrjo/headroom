# M-Ü2 M0 – Messkarte an echten Transkripten (2026-11-17)

Gemessen an den echten Transkripten, Agent-Dateien und Sitzungsdateien des Geräts (nur gelesen, Python 3.13 mit `-I`, Hilfsskripte im Scratch-Ordner).
**Nur Zählwerte:** Es steht kein Text, kein Titel, kein Projekt- oder Chatname, kein Pfad und keine Kennung in diesem Dokument. Die acht größten
Transkripte mit mtime < 24 h heißen **T1…T8** (Größe absteigend; Liste beim Start eingefroren: Größe und mtime festgehalten, gelesen wurde nur bis zur
eingefrorenen Größe). Gerät zur Messzeit: 52 Transkripte mit mtime < 24 h, 401 mit mtime < 7 Tage (674 MB), 5 Sitzungsdateien (`~/.claude/sessions`).
Enthaltene Chats: T3, T6 und T8 waren während der Messung aktiv (mtime ≤ 5 min), T1 und T2 rund 5 h alt, T4 und T5 rund 11 h.

Lesehinweise: „60 min“ heißt die Zeilen mit `timestamp` ≥ mtime − 60 min (mtime = Wert beim Einfrieren). Zeilenzahlen und Bytes sind aus den Zeilen gezählt
(Zeilenende `\n` mitgezählt). Zeitstempel wurden über das Feld `timestamp` auf Tiefe 1 gelesen.

## A Größen

| T | Größe (Byte) | Zeilen gesamt | Zeilen letzte 60 min | Bytes letzte 60 min | größte Zeile im 60-min-Fenster | größte Zeile der Datei | 256-KB-Sprünge bis „älter als 60 min“ | Zeitstempel rückwärts¹ |
|---|---|---|---|---|---|---|---|---|
| T1 | 33 651 335 | 3 312 | 163 | 474 230 | 21 592 | 1 943 665 | 2 | 13 |
| T2 | 28 297 721 | 2 539 | **0**² | 0 | – | 1 343 382 | 1 | 2 |
| T3 | 11 884 292 | 3 668 | 233 | 895 965 | 173 222 | 276 359 | 4 | 12 |
| T4 | 10 489 481 | 3 529 | 92 | 236 847 | 15 058 | 169 412 | 2 | 15 |
| T5 | 7 398 045 | 2 372 | 313 | 1 735 355 | 161 997 | 311 684 | 8 | 20 |
| T6 | 7 242 869 | 923 | 269 | 3 833 747 | 1 167 311 | 1 577 900 | 22 | 23 |
| T7 | 6 449 309 | 3 043 | 184 | 510 911 | 16 129 | 158 242 | 3 | 13 |
| T8 | 6 354 035 | 2 399 | 891 | 3 075 086 | 163 266 | 163 266 | 14 | 71 |

- **Abbruch bei 24 MB: in keinem Fall** (größter Rückwärtslauf: T6 mit 22 Sprüngen = 5,5 MB).
- ¹ Anzahl der Zeilen, deren `timestamp` kleiner ist als der der vorigen Zeile mit `timestamp`, gezählt im rückwärts gelesenen Bereich (60-min-Fenster plus
  der angeschnittene 256-KB-Block davor). Das sind 2–71 je Datei (T8 mit 71 von 891 Zeilen im Fenster am höchsten).
- ² Bei T2 trägt die letzte Zeile mit `timestamp` einen Zeitstempel, der 11 636 s (3,2 h) **vor** der mtime liegt: Die Datei wurde nach der letzten
  Nachricht noch durch Zeilen ohne `timestamp` (3 Stück am Ende) verändert. mtime − 60 min trifft damit keine Nachricht. Für die Phasenregeln heißt das:
  „letzte 60 min vor mtime“ ist kein verlässliches Fenster; „vor jetzt“ bzw. „vor der letzten Zeile mit `timestamp`“ wäre eines. T1: Abstand 5 s.
- Die größte Zeile im Fenster liegt bei 6 von 7 Dateien zwischen 15 KB und 173 KB; T6 hat eine Zeile von **1,17 MB** im Fenster, T1 eine Zeile von
  **1,94 MB** (außerhalb des Fensters). Eine 256-KB-Lesestufe schneidet also Zeilen an; ein Rückwärtsleser braucht Fortsetzung über mehrere Blöcke.
- Bytes je Zeile im Fenster: 2 900 (T1) … 14 300 (T6) Byte (Mittel über alle: etwa 5,0 KB; T6 und T8 führen mit 3,1–3,8 MB je 60 min).

## B Felder

Umfang: T1–T3 ganz, T4–T8 letzte 60 min (ab der ersten Zeile des Fensters, alle Zeilen danach). Zeilen: 3 312 + 2 539 + 3 668 + 263 + 613 + 534 + 413 + 1 459 =
**12 801**, davon unlesbar (kein JSON): **0**.

### B1 Zeilen je `type` (Summe)

| type | Anzahl | | type | Anzahl |
|---|---|---|---|---|
| assistant | 2 440 | | last-prompt | 650 |
| user | 1 688 | | custom-title | 653 |
| api-request | 1 287 | | agent-name | 648 |
| attachment | 1 263 | | bridge-session | 652 |
| queue-operation | 1 079 | | atis-latch | 646 |
| api-request-blob | 819 | | mode | 484 |
| system | 234 | | file-history-delta | 156 |
| file-history-snapshot | 42 | | tools-used | 39 |
| api-request-shape | 16 | | cost-state | 5 |

Zusätzlich über 7 Tage gesehen (nur beim `permissionMode`-Zähler): `permission-mode` (6 Zeilen). Zeilen **ohne `timestamp` auf Tiefe 1:** 4 638 von
12 801 (alle Typen außer `user`, `assistant`, `attachment`, `system`, `queue-operation`, `api-request*`, `file-history-delta`; also die Hilfstypen
`custom-title`, `agent-name`, `mode`, `bridge-session`, `last-prompt`, `atis-latch`, `api-request-blob`, `tools-used`, `cost-state`, `file-history-snapshot`).

### B2 je T

| T | Zeilen | `assistant` | davon `effort` auf Tiefe 1 | `effort`-Wert | `user` | mit `toolUseResult` | mit `isMeta` | `origin.kind` human / peer / task-notification | **ohne alle drei** |
|---|---|---|---|---|---|---|---|---|---|
| T1 | 3 312 | 552 | 552 | high | 406 | 303 | 65 | 7 / 35 / 28 | 3 |
| T2 | 2 539 | 432 | 429 | high | 280 | 221 | 35 | 15 / 28 / 6 | 3 |
| T3 | 3 668 | 790 | 788 | high | 559 | 466 | 34 | 13 / 27 / 43 | 3 |
| T4 | 263 | 43 | 43 | high | 28 | 25 | 0 | 3 / 0 / 0 | 0 |
| T5 | 613 | 114 | 114 | high | 77 | 64 | 9 | 3 / 6 / 0 | 1 |
| T6 | 534 | 111 | 111 | **medium** | 69 | 66 | 3 | 0 / 0 / 0 | 0 |
| T7 | 413 | 74 | 74 | high | 57 | 46 | 4 | 0 / 4 / 7 | 0 |
| T8 | 1 459 | 324 | 324 | high | 212 | 210 | 1 | 0 / 1 / 0 | 1 |
| **Σ** | 12 801 | 2 440 | **2 435 (99,8 %)** | high 2 324, medium 111 | 1 688 | 1 401 | 151 | 41 / 101 / 84 | **11** |

- **`effort`:** Auf Tiefe 1 bei 2 435 von 2 440 `assistant`-Zeilen; die 5 ohne `effort` sind genau die 5 Zeilen mit Modell `<synthetic>` (Fehlerzeilen mit
  `apiError`). **In `message` kein `effort`** (0). Zusätzlich trägt jede `assistant`-Zeile (2 440) ein Feld `perTurnEffort` auf Tiefe 1.
- **`stop_reason`** (`message.stop_reason`, Summe): `tool_use` 2 186, `end_turn` 248, `stop_sequence` 5, `null` 1.
  **Modellfamilie:** `sonnet` 2 435, `<synthetic>` 5; kein `opus`, `haiku`, `fable`, `other` in den Hauptchats (in Agent-Dateien siehe B4).
- **Aufteilung der `user`-Zeilen (Summe 1 688, sich ausschließend):** nur `toolUseResult` 1 401 (83,0 %), `isMeta` ohne `origin` 50, `isMeta` **mit**
  `origin` 101 (alle `peer`), nur `origin` 125 (41 `human`, 84 `task-notification`), ohne alle drei **11** (alle 11 mit `message.content` als String).
  `toolUseResult` und `isMeta` kamen nie zusammen vor, `toolUseResult` und `origin` auch nicht.
- **Erweiterung ohne Vorgabe der Karte** (A1 braucht eine größere Stichprobe): alle 52 Transkripte der letzten 24 h, `user`-Zeilen **5 142**:
  `origin=human` **175**, `task-notification` 193, `peer` (immer mit `isMeta`) 274; weder `toolUseResult` noch `isMeta` noch `origin`: **59**
  (58 mit String-Inhalt, 1 mit Liste aus Bild + Text). Von diesen 59 tragen 15 `isCompactSummary` (Verdichtung); **44** bleiben, die wie Nutzereingaben aussehen.
  Schlüssel dieser 44 verglichen mit den 175 `human`-Zeilen: `promptId` 35/44 (human: 175/175), `turnPosition` und `turnOrigin` je 27/44 (175/175),
  `permissionMode` und `promptSource` je 20/44 (175/175), `clientPlatform` und `turnAttributionKey` je 21/44 (172/175). Nach Versionsrang (1 = älteste von 3
  im Datenbestand): `human` 3 Zeilen im Rang 1, 172 im Rang 2; die 44 ohne `origin`: 17 im Rang 1, 22 im Rang 2, 5 im Rang 3. Sie kommen in 38 Dateien vor
  (höchstens 4 je Datei). Die Tiefe-1-Schlüssel der `user`-Zeilen (Summe B) insgesamt: u. a. `origin` 226, `permissionMode` 230, `promptSource` 230,
  `turnOrigin` 220, `isCompactSummary` 8, `isVisibleInTranscriptOnly` 8, `usageLimitNote` 4, `wakeupSource` 3 (nur Schlüsselnamen).
- **`user`-Zeilen mit `toolUseResult` (24 h, 5 194 Zeilen):** `tool_result` im Inhalt **und** `toolUseResult` auf Tiefe 1 bei 4 358; ohne beides 836;
  gemischte Fälle 0.

### B3 `permissionMode`, `isSidechain`, `timestamp`

| Frage | Messwert |
|---|---|
| `permissionMode` je `type` im Messumfang (B) | nur `user`: `auto` 230 (von 1 688 `user`-Zeilen, 13,6 %); keine andere Zeile; nie tiefer verschachtelt |
| `permissionMode` über 7 Tage (401 Dateien) | `user`: `auto` 2 507, `default` 242, `bypassPermissions` 89, **`plan` 2**; `permission-mode`-Zeilen: `default` 4, **`plan` 2**; nie nur auf tieferer Ebene (0) |
| `isSidechain:true` im Hauptchat (12 801 Zeilen) | **0**; `false` 5 625, Feld fehlt 7 176 (alle Typen ohne Nachrichtenkopf) |
| `timestamp` vor / hinter `message` | hinter 4 123 (99,9 % der 4 128 Zeilen mit beidem), **vor 5**; ohne `message` 4 035; ohne `timestamp` 4 638 |
| Format | **8 163 von 8 163** Zeilen mit `timestamp`: Muster `dddd-dd-ddTdd:dd:dd.dddZ` (Millisekunden, `Z`); kein anderes Muster |

Die „vor `message`“-Zeilen (5, T2 3, T3 2) sind eine Seltenheit; die Lage von `timestamp` im Byte-Strom ist also **nicht fest**, ein Scanner darf nicht auf
„`timestamp` immer hinter `message`“ bauen (Schlüsselreihenfolge ist 99,9 % gleich, aber nicht garantiert).

### B4 Agent-Dateien (Fenster: mtime ≥ mtime des Chats − 60 min)

| T | Agent-Ordner vorhanden | `agent-*.jsonl` gesamt | im Fenster | Größe min / Median / max (Byte) | Bytes bis erstes Zeilenende min / Median / max | `.meta.json` im Fenster | mit `finished` |
|---|---|---|---|---|---|---|---|
| T1 | ja | 33 | 0 | – | – | 0 | – |
| T2 | ja | 30 | 0 | – | – | 0 | – |
| T3 | ja | 29 | 7 | 292 460 / 423 504 / 1 170 442 | 2 266 / 2 644 / 3 967 | 7 | 5 |
| T4 | ja | 104 | 1 | 239 735 | 2 739 | 1 | 1 |
| T5 | ja | 47 | 5 | 318 743 / 768 023 / 915 871 | 1 978 / 2 848 / 3 113 | 5 | 5 |
| T6 | ja | 14 | 9 | 404 538 / 792 150 / 4 280 049 | 1 287 / 1 499 / 2 281 | 9 | 7 |
| T7 | ja | 22 | 3 | 240 023 / 401 957 / 488 292 | 2 258 / 2 444 / 2 589 | 3 | 3 |
| T8 | ja | 21 | 12 | 186 392 / 435 362 / 1 437 174 | 1 312 / 1 882 / 3 610 | 12 | 12 |
| **Σ** | | 300 | **37** | 186 392 … 4 280 049 | 1 287 … 3 967 | 37 | **33 (89 %)** |

- **`.meta.json`-Schlüssel (37 Dateien):** `agentType`, `isBuiltIn`, `launchedWithDefaults`, `description`, `toolUseId`, `spawnDepth`, `requestShape`,
  `requestNonInteractive`, `pickedEffortModel` je 37/37; `finished` 33/37 (Typ: bool; bei 4 fehlt er). **`model`: 0 von 37. `effort`: 0 von 37.**
  `pickedEffortModel` ist ein String (37/37), kein Objekt. Modell und Stufe stehen damit **nicht** im `.meta.json` als eigene Schlüssel.
- **Zeilen der 37 Agent-Dateien:** `assistant` 1 771, `user` 1 169 (alle mit `isSidechain:true`), `attachment` 450 (mit `isSidechain:true`), `api-request*` 2 103
  (ohne `isSidechain`). `effort` auf Tiefe 1: **1 771 von 1 771** `assistant`-Zeilen. Modellfamilie der `assistant`-Zeilen: `sonnet` 654, **`opus` 1 117**.
- Die erste Zeile (bis zum ersten Zeilenende) ist 1 287 … 3 967 Byte lang; ein Lesen von 4 KB am Anfang genügt für sie.

## C Lese-Grundkosten

`/usr/bin/time -l dd if=<T1> of=/dev/null bs=262144 skip=33 count=96`: die letzten 25 000 583 Byte (≈ 23,8 MiB) von T1, nach einem Aufwärmlauf, 3 Läufe:

| Lauf | Zeit | Durchsatz | Max-RSS |
|---|---|---|---|
| 1 | 0,0018 s | 14,1 GB/s | 1,59 MB (1 589 248 Byte) |
| 2 | 0,0015 s | 17,0 GB/s | 1,59 MB |
| 3 | 0,0014 s | 17,6 GB/s | 1,59 MB |

**Das ist nur I/O aus dem Seiten-Cache (warm), nicht Parsen und nicht JSON-Decodierung;** die Kosten für Parsen und Struktur-Scan misst K11. Zeit liegt
nahe an der Messgrenze von `time` (0,00 s real); die Durchsätze sind nur grob. Kaltes Lesen (nicht im Cache) wurde nicht gemessen.

## D Rechteabfrage (O2)

**D1 Werte im Programm.** Im installierten `claude`-Programm (Mach-O, arm64, 347 406 976 Byte) steht die Aufzählung der Sitzungs-`status`-Werte
(Quelltext, gekürzt auf die Werte): `["busy","shell","idle","waiting"]`; daneben steht eine Zuordnung `SESSION_TURN_STATE_BUSY → busy`, `…_WAITING → waiting`,
`…_REST → rest`, `…_LOST → lost` (Zustände des Fernsteuerungsdienstes, nicht der Sitzungsdatei). Für die Sitzungsdatei zählen damit die vier Werte
**`busy`, `shell`, `idle`, `waiting`**. Die Sitzungsdatei trägt die Schlüssel `pid`, `sessionId`, `cwd`, `startedAt`, `procStart`, `version`, `peerProtocol`,
`peerFeatures`, `kind`, `entrypoint`, `hostSessionId`, `pidDomain`, `asksForConvertedSkills`, `messagingSocketPath`, `name`, `nameSince`, `updatedAt`, `status`,
`statusUpdatedAt`, `bridgeSessionId` (5 Dateien, alle Schlüssel in allen 5).

**D2 Beobachtung.** 04:07:58–04:22:59, 449 Abfragen im 2-s-Takt (`plutil -extract status raw -o -`), 5 Sitzungsdateien (gleichbleibend), 0 Lesefehler,
2 245 Einzelwerte, 5 Wechsel:

| Wert | Anzahl Werte | Anteil |
|---|---|---|
| `busy` | 1 652 | 73,6 % |
| `idle` | 593 | 26,4 % |
| anderer Wert (`waiting`, `shell`, …) | **0** | 0 % |

Es wurde bewusst keine Rechteabfrage ausgelöst; im Fenster kam keine zufällig vor.

**O2: Wert gefunden: `waiting` (und `shell`) – nur im Programmtext, in den 15 min nicht beobachtet.** Ein dritter Wert wurde nicht beobachtet; ob `waiting`
während einer Rechteabfrage tatsächlich in die Sitzungsdatei geschrieben wird, ist nicht belegt (Zuordnung `waiting → awaiting-action` im Programmtext spricht
dafür). Default O2 bleibt, bis ein Lauf mit echter Rechteabfrage den Wert zeigt.

## Annahmen A1–A7

| # | Annahme | Urteil | Zahlen |
|---|---|---|---|
| A1 | Nutzereingaben tragen `origin.kind == "human"`, Meldungen von Hintergrund-Agenten nicht | **widerlegt (Stoppsignal)** | Teil 2 stimmt: Agent-Meldungen tragen `task-notification` (84 / 193 in 24 h), `peer` nur mit `isMeta`. Teil 1 nicht: ohne `origin`, `toolUseResult` und `isMeta` 11 `user`-Zeilen im Messumfang (41 mit `human`), in 24 h **59** gegen 175 `human` (44 nach Abzug von 15 Verdichtungen, 25 %). 20–27 der 44 tragen sonst dieselben Schlüssel wie `human`-Zeilen (`permissionMode`, `promptSource`, `turnPosition`, `turnOrigin`); über alle drei Versionsränge verteilt. Nicht gedeutet. |
| A2 | `effort` auf Tiefe 1 der `assistant`-Zeile | **bestätigt** | 2 435 / 2 440 (99,8 %), Rest = die 5 `<synthetic>`-Zeilen; in `message` 0; Agent-Dateien 1 771 / 1 771. Werte `high` und `medium` |
| A3 | `permissionMode` auf Tiefe 1 von `user`, Wert `plan` im Planmodus | **bestätigt (Planmodus selbst nicht geprüft)** | Tiefe 1 in allen 2 846 Zeilen mit dem Schlüssel (7 Tage), nie tiefer; `plan` kommt vor (2 `user`, 2 `permission-mode`). Nicht bestätigt: dass `plan` genau im Planmodus steht, und `permissionMode` steht nur an 13,6 % der `user`-Zeilen (Nutzereingaben), nicht an Werkzeugergebnissen. Zusätzlich eigener `type: permission-mode`. |
| A4 | `toolUseResult` auf Tiefe 1 bei Werkzeugergebnissen | **bestätigt** | 4 358 von 4 358 `user`-Zeilen mit `tool_result` im Inhalt tragen es auf Tiefe 1 (24 h), kein Gegenfall |
| A5 | Hauptchat-Zeilen ohne `isSidechain:true`, Agent-Dateien mit | **bestätigt** | Hauptchat: `true` 0 von 12 801 (`false` 5 625, fehlt 7 176). Agent: `user` 1 169 und `assistant` 1 771 alle `true`; ohne Feld nur `api-request*` |
| A6 | Zeitstempel ISO 8601 UTC mit `Z`, Millisekunden optional | **bestätigt** | 8 163 von 8 163: `dddd-dd-ddTdd:dd:dd.dddZ`. Millisekunden immer vorhanden (nicht nur optional). Rückwärts-Sprünge kommen vor (2–71 je Datei) |
| A7 | Agent-Dateien unter `<sid>/subagents/agent-<id>.jsonl` | **bestätigt, mit Zusatz** | Alle `agent-*.jsonl` unter `<Projekt>/<sid>/subagents/`: 3 228 direkt darin, **580 zwei Ebenen tiefer** (Unterordner unter `subagents`). Alle 8 Chats haben einen `subagents`-Ordner. `.meta.json` neben jeder `.jsonl` der 8 Chats (300 / 300) |

## Einschränkungen

- Stichprobe eines Geräts und eines Tages; T3, T6 und T8 wuchsen während der Messung (Größen eingefroren, Erweiterungen mit „24 h“ lesen den späteren Stand: 5 142 bzw.
  5 194 `user`-Zeilen). Die Versionsrang-Angaben sind Rangzahlen, keine Versionswerte.
- „60 min“ ist an die mtime gebunden; T2 zeigt, dass das keine Nachrichtenzeit ist (A, Fußnote 2).
- Rückwärts-Zeitstempel: im gelesenen Bereich gezählt, nicht über die ganze Datei.
- C misst nur warmes Lesen; Parsen und Scannen sind nicht gemessen (K11).
- D2 sah nur `busy`/`idle` in 5 Dateien über 15 min; ohne Rechteabfrage kein Beleg für `waiting`.
- Die Chats im Messumfang sind alle `sonnet` (Hauptchat); `opus` kam nur in Agent-Dateien vor, `haiku`, `fable` und `other` gar nicht.

## B5 Bench (K3b, 2026-11-17)

Bench-Tor für den Verlaufsleser (`TranscriptHistoryReader`, Test `testBenchRealTranscript`) am Release-Build. Weg: `HEADROOM_HISTORY_BENCH=<Datei> swift test -c release
-Xswiftc -enable-testing -Xswiftc -DDEBUG --filter TranscriptHistoryTests/testBenchRealTranscript`; der Build lief ohne Fehler (rc 0, 1 Test, 0 Fehler in allen 12 Läufen).
**Nur Zählwerte** (Dateien heißen B1…B3; kein Text, Pfad oder Kennung). Messzeit: 5 Transkripte mit mtime < 60 min, alle 5 mit letzter `timestamp`-Zeile
jünger als 60 min; gewählt die drei größten. Dateigrößen: B1 12,79 MB, B2 9,32 MB, B3 7,90 MB. Je Datei 4 Läufe: Lauf 0 baut, zählt nicht; Läufe 1–3 sind die
Messung (alle Mittel/Max unten über diese drei Läufe). 10 Kerne, keine anderen Builds parallel.

Der Test misst zwei Dinge: (1) Erstaufbau der 60-min-Spanne ohne Budget (`build`, `budget = Int.max`) → Bytes, ms, ms je 10 MB (10 000 000 Byte);
(2) denselben Aufbau mit Budget 4 MiB je Aufruf (ein `build`, dann `advance` bis `loaded`) → Zahl der Aufrufe und ms je Aufruf. Die Zahl „geschätzte Vorwärtsblöcke“
(statt der früheren „Sprünge“) ist die Anzahl 256-KB-Blöcke von `forwardStart` bis Dateiende, keine Rückwärtssprünge.

| B | gelesene Bytes der Spanne (MB) | Vorwärtsblöcke (geschätzt) | ms je 10 MB Mittel | ms je 10 MB Max | Aufrufe mit Budget | ms je Aufruf Mittel | ms je Aufruf Max |
|---|---|---|---|---|---|---|---|
| B1 | 2,10 | 5 | 85,0 | 85,5 | 1 | 17,6 | 17,9 |
| B2 | 6,29 | 13 | 81,3 | 82,3 | 2 | 24,4 | **32,9** |
| B3 | 1,57 | 4 | 85,4 | 86,8 | 1 | 13,4 | 13,7 |
| alle | – | – | 83,9 | **86,8** | – | – | **32,9** |

- Einzelwerte ms je 10 MB (Läufe 1–3): B1 85,5 / 85,2 / 84,4; B2 80,6 / 81,1 / 82,3; B3 86,8 / 84,5 / 84,8. Lauf 0 (baut, zählt nicht): B1 94,5; B2 78,7; B3 81,3.
  Mit Lauf 0 wäre das Max über alle Läufe 94,5 (B1); das Urteil bliebe gleich.
- ms je Aufruf, größter Einzelaufruf je Lauf (Läufe 1–3): B1 17,8 / 17,2 / 17,9; B2 32,9 / 31,2 / 32,7; B3 13,7 / 13,4 / 13,1. B2 braucht zwei Aufrufe (6 MiB gegen
  4-MiB-Budget); der Max-Wert ist der größere der beiden Aufrufe.
- Die Rate ist je Datei nahezu gleich (78–94 ms je 10 MB, ≈ 8,5 ms je MB); ein 4-MiB-Aufruf kostet damit rund 33–35 ms. Rechnerischer Hinweis, keine Änderung
  und keine Entscheidung: bei dieser Rate hielte ein Budget von rund 2,3 MB den Aufruf bei 20 ms.

**Eingaben-Zählung** (je B die `user`-Zeilen der Spanne ohne `isSidechain`, nach den Klassen des Tests):

| B | Eingaben mit `human` | Eingaben ohne `origin` | `compact` | anderes `origin` | Rest² |
|---|---|---|---|---|---|
| B1 | 0 | 0 | 0 | 13 | 57 |
| B2 | 0 | 0 | 1 | 14 | 162 |
| B3 | 0 | 0 | 0 | 4 | 43 |

- ² Rest = `user`-Zeilen, die weder Eingabe noch `compact` noch `origin` sind (Werkzeugergebnisse, `isMeta` und Ähnliches). Gezählte Zeilen in der Spanne: 504 / 1 235 / 410.
- Eingaben insgesamt 0 in allen drei Spannen, der Anteil „ohne `origin`“ ist damit 0 von 0 und nicht über 50 % (kein Vermerk für Offen 6 nötig). Die Zeilen
  mit `origin` ohne `human` (31 insgesamt) zählen nicht als Eingabe; `compact` kommt einmal vor (B2).

**Urteil:**

| Grenze | Wert (Max) | Urteil |
|---|---|---|
| ms je 10 MB ≤ 50 (Max über alle Läufe) | 86,8 (mit Lauf 0: 94,5) | **verfehlt** |
| ms je Aufruf mit Budget ≤ 20 (Max) | 32,9 (B2; B1 17,9 und B3 13,7 liegen darunter) | **verfehlt** |

Nach Karte K3b (Stoppsignal): nichts nachgebessert, Budget nicht angepasst, keine Grenze umgedeutet. Entscheidung beim Nutzer (Offen 2); K4 darf nicht starten.

**Entscheidung des Hauptchats (autonomer Lauf, rückholbar, vom Nutzer zu bestätigen):** `historyBytesPerRun` = 2 MiB (≈ 17 ms je Lauf); die Stillstandsgrenze ≤ 20 ms je Lauf bleibt bindend und wird in K11 am echten Takt belegt. „≤ 50 ms je 10 MB“ bleibt als **verfehlt** festgehalten (Gesamtkosten des Erstaufbaus ≈ 84 ms je 10 MB, verteilt über mehrere Läufe; die 50 waren eine Konzeptschätzung). Siehe Karten „Offen“ 2. K4 darf starten.

## E1 Bench am Release-Build (K11 Schritt 1, 2026-11-17)

Schritt 1 der Karte K11 (Bench am Release-Build, ohne laufende App und ohne Bildschirm). **Schritte 2–4 stehen aus (Mac gesperrt)**: `./build.sh`, 1 h angeheftet, Hover im Board und `sample` am laufenden Programm (Stillstand je Lauf am echten Takt) sind nicht gemessen; ebenso Footprint-Differenz und 1-h-Tabelle.

**Methode.** Befehl (je Lauf, Pfad der Messdatei nur über die Umgebungsvariable): `HEADROOM_HISTORY_BENCH=<Datei> swift test -c release -Xswiftc -enable-testing -Xswiftc -DDEBUG --filter TranscriptHistoryTests/testBenchRealTranscript`, mit `SOLO6_DATEN` auf einem Temp-Ordner. Je B 4 Läufe: Lauf 0 zählt nicht, Läufe 1–3 sind die Messung (Mittel/Max über diese drei). 10 Kerne, kein anderer Bau parallel, keine App gestartet. Der Bench gibt nur Zahlen aus (Bytes, ms, Zählwerte); nichts davon steht hier außer B1–B3 und Zahlen.

- **Auswahl nach Nachrichtenzeit (Abweichung 9):** Zu Messbeginn erfüllten **nur drei** Transkripte (von 543 Hauptchat-Dateien) die Regel „letzte Zeile mit `timestamp` jünger als 60 min“ (Alter 0,4 / 8,0 / 30,9 min; mtime-Alter gleich). Alle drei sind B1–B3, nach Größe geordnet; ein „nächstpassendes“ war nicht nötig. Es sind nicht dieselben Dateien wie in B5 (anderer Zeitpunkt).
- **Kopie je Lauf:** Das Transkript wird vor jedem Lauf in einen Temp-Ordner kopiert (B1 war ein laufender Chat und wuchs; so ist die Größe je Lauf gleich). Die Kopien liegen nur dort und wurden nicht ausgewertet außer durch den Bench.
- **Zwei Läufe-Sätze, weil der Test fest 4 MiB je Aufruf nutzt:** Satz A ist der unveränderte Test aus dem Repo (Budget **4 MiB** je Aufruf, wie B5; Quellcode und Test unverändert). Der Bench kennt `historyBytesPerRun` (2 MiB, `AgentSampler`) nicht und misst auch keinen Zuwachs. Für das Budget 2 MiB und den Zuwachs lief Satz B in einer **Scratch-Kopie** des Pakets außerhalb des Repos: dort ist das Budget im Bench 2 097 152 und nach dem Laden hängt eine Schleife 30× die letzte vollständige Zeile der Kopie an und ruft je Anhängen ein `advance` (= Zuwachs), danach ein `advance` ohne Neues (= Leerlauf). Das Repo wurde nicht geändert.
- Nicht gemessen und nicht aus dem Bench ableitbar: Stillstand je Lauf am echten Takt (`sample`, Schritt 1 zweiter Teil: nur am laufenden Programm).

**Größen.** Gesamtgröße der Datei und gelesene Spanne des Erstaufbaus (60 min, in 256-KB-Blöcken):

| B | Datei (MB) | gelesene Spanne (MB) | Aufrufe mit 4 MiB (Satz A) | Aufrufe mit 2 MiB (Satz B) |
|---|---|---|---|---|
| B1 | 16,87 | 3,15 | 1 | 2 |
| B2 | 9,77 | 1,57 | 1 | 1 |
| B3 | 1,25 | 0,52 | 1 | 1 |

**Tabelle (Läufe 1–3).**

| B | ms je 10 MB Mittel (A) | Max (A) | ms je 10 MB Mittel (B) | Max (B) | ms je Aufruf Mittel (2 MiB) | ms je Aufruf Max (2 MiB) | ms je Aufruf Max (4 MiB, A) | Zuwachs ms Mittel | Zuwachs ms Max |
|---|---|---|---|---|---|---|---|---|---|
| B1 | 75,1 | 75,7 | 80,2 | 82,8 | 11,0 | 13,3 | 22,7 | 0,025 | 0,184 |
| B2 | 100,1 | 101,7 | 108,6 | 113,5 | 15,6 | 15,9 | 15,8 | 0,042 | 0,081 |
| B3 | 56,5 | 58,4 | 58,5 | 62,3 | 2,8 | 2,9 | 2,9 | 0,023 | 0,068 |
| alle | 77,2 | 101,7 | 82,4 | **113,5** | – | **15,9** | 22,7 | – | **0,184** |

- Einzelwerte ms je 10 MB (Läufe 1–3), Satz A: B1 74,2 / 75,4 / 75,7; B2 101,7 / 98,5 / 100,0; B3 54,2 / 57,1 / 58,4. Satz B: B1 82,8 / 79,2 / 78,7; B2 109,0 / 103,2 / 113,5; B3 57,4 / 62,3 / 55,7. Lauf 0 (zählt nicht), A / B: B1 78,8 / 78,3; B2 106,2 / 115,6; B3 61,6 / 61,3.
- ms je Aufruf, größter Aufruf je Lauf (Läufe 1–3), 2 MiB: B1 13,3 / 12,5 / 12,6 (zwei Aufrufe, Mittel 11,5 / 10,9 / 10,8); B2 15,3 / 15,6 / 15,9; B3 2,8 / 2,9 / 2,8. Mit 4 MiB (Satz A, ein Aufruf je B): B1 22,7 / 22,0 / 22,6; B2 15,6 / 15,8 / 15,4; B3 2,8 / 2,9 / 2,8.
- Zuwachs: ein `advance` mit einer angehängten Zeile (Länge 726 / 2 448 / 688 Byte für B1 / B2 / B3), 30 Messungen je Lauf, Mittel aus drei Läufen, Max größter Einzelwert über 90 Messungen. Leerlauf-`advance` ohne Neues: Mittel 0,009 ms, Max 0,064 ms (alle B).
- Alle Läufe: 1 Test, 0 Fehler.

**Vergleich mit B5 (K3b, 4 MiB, andere Dateien).** B5: ms je 10 MB Mittel 83,9, Max 86,8, ms je Aufruf Max 32,9 (B2 mit 6,3 MB Spanne). Heute: ms je 10 MB Max 101,7 (A) / 113,5 (B), also je Datei zwischen 57 und 113 (B5: 78–94); die Spannen sind kleiner (0,5 bis 3,1 MB gegen 1,6 bis 6,3 MB), und die Rate je Byte streut stärker (B2 mit 441 Zeilen auf 1,57 MB am höchsten). Ein Aufruf kostet höchstens 15,9 ms mit 2 MiB (B5 mit 4 MiB: 32,9). B1 braucht mit 2 MiB zwei Aufrufe (ein Aufruf kostet dort höchstens 13,3 ms, beide zusammen rund 22 ms). Die Raten in Satz A und B sind je B gleich bis auf 4–9 %; Satz B lag je B höher. Das Urteil ändert das nicht.

**Urteil (Schritt 1):**

| Grenze | Wert (Max) | Urteil |
|---|---|---|
| Erstaufbau ≤ 50 ms je 10 MB | 113,5 (Satz B; Satz A 101,7; B3 allein 58,4 / 62,3) | **verfehlt** (wie in B5; gilt nach Offen 2 als verfehlt festgehalten) |
| Stillstand je Lauf ≤ 20 ms (größter Aufruf mit 2 MiB, Bench) | 15,9 (B2) | **erfüllt** im Bench; Beleg am echten Takt (`sample`) steht aus |
| Zuwachs < 1 ms | 0,184 (Max), Mittel 0,023–0,042 | **erfüllt** |
| Footprint-Spitze + < 1 MB je Erstaufbau, 1,5 % CPU, Footprint-Mittel ≤ 40 MB, Hover im Board | nicht gemessen | **offen (Schritte 2–4 stehen aus, Mac gesperrt)** |

Nach Karte K11 (Stoppsignal): nichts nachgebessert, keine Grenze umgedeutet, Budget (2 MiB, `historyBytesPerRun`) unverändert. Die verfehlte Grenze „≤ 50 ms je 10 MB“ ist unverändert eine Entscheidung des Nutzers (Offen 2). Schritte 2–4 stehen aus (Mac gesperrt).
