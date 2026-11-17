# M-X2 K5 – Gerätetest und Messung (2026-11-17)

Gemessen an der echten App (Release, gebaut mit `./build.sh` aus HEAD 23a1b58, frisch gestartet, 10 s gewartet; 7 Claude-Chats offen).
Abfrage: `headroom-query --agents`, hier gekürzt auf Werkzeug, Projekt, `subagents` (und `status`/`procs`); Chat-Namen und alle Kennungen fehlen
bewusst. Attrappen: Kopien von `/bin/sleep` als `codex` und `claude` im Scratch-Ordner (ad-hoc neu signiert), Laufzeit 900 s, alle beendet.
`CLAUDE_PID` war in der Umgebung dieser Sitzung gesetzt (nur Vorhandensein geprüft); die Attrappen erbten sie wie ein Lauf aus der Bash des Chats.
Die Zählung `subagents` des Chats „Ram Monitor Mac“ enthält Claude-Subagenten, die gleichzeitig laufen (Grundwert schwankte zwischen 1 und 2,
darunter dieser Umsetzer); die Fälle sind darum als **Zählschritt + keine Codex-Zeile** zu lesen, nicht als absoluter Wert.

## Fälle 3–7

| Fall | Aufbau | `--agents`-Auszug (Chat „Ram Monitor Mac“ / Codex-Zeilen) | Urteil |
|---|---|---|---|
| 3 Direkt | `"$S/codex" 900 &` im Repo (Umgebung vom Chat geerbt) | vorher claude `subagents=1`, Codex-Zeilen 0; nachher claude `subagents=2`, Codex-Zeilen 0 | **erfüllt** |
| 4 Abgelöst | `abloesen.py`: Python mit `start_new_session=True` startet `codex 900` im Repo, äußerer Prozess endet (ppid des inneren: 1 über Zwischenprozess) | claude `subagents=3`, Codex-Zeilen 0 | **erfüllt** (zwei Agentenzeilen, wie erwartet) |
| 5 Fremd | `env -i PATH=/usr/bin:/bin HOME="$HOME" "$S/codex" 900 &` im Repo | claude bleibt `subagents=3`; **neue** Zeile tool=codex project=Ram Monitor Mac `subagents=1` | **erfüllt** ([O1]: bleibt eigene Zeile) |
| 6 Chat endet | `"$S/claude" 900 &` im Repo (ohne Sitzungsdatei); Lauf abgelöst mit `CLAUDE_PID=<Attrappe>`; dann Attrappe beendet | mit Attrappe: zweite Zeile tool=claude project=Ram Monitor Mac `subagents=1`, Codex-Zeile weiter `subagents=1`. Nach Ende der Attrappe (3 Abfragen im 6-s-Abstand): nur noch ein claude (`subagents=3`), Codex-Zeile `subagents=2` (Lauf trat zum Fremdlauf, gleicher Pfad) | **erfüllt** |
| 7 Echter Solo-Lauf | beobachtet, nicht gestartet: zwei laufende Solo-Wurzeln (`starter.py _arbeit`, ppid 1) und deren `codex`-Wurzeln | beide: `CLAUDE_PID` vorhanden, Chat lebt (Projekte „Mac-Windows-LLM-Setup“ und „Shooter“), Codex-Zeilen gesamt 0; Chat-Zeilen `subagents=1` bzw. `3` | **erfüllt** (Läufe gehörten zu anderen Chats als dem Hauptchat; Beleg: lebender Chat + keine Codex-Zeile, nicht getrennt von dessen Claude-Subagenten zählbar) |

Fall 6, Anmerkung zum Testaufbau: Der erste Versuch gab dem Lauf auch die `CLAUDE_CODE_SESSION_ID` des Hauptchats mit (Umgebung des Skripts
kopiert). Nach dem Ende der Attrappe stand der Lauf dann **unter dem Hauptchat** (`subagents` +1; nach Beenden des Laufs wieder −1), nicht als eigene
Zeile – das ist Regel 2 aus §2 (genau eine lebende Wurzel mit dieser `sessionId`) und kein Fehler. Gezählt wird der zweite Versuch ohne diese Variable.
Folge für die Praxis: Endet der Chat und läuft er per Fortsetzen unter derselben `sessionId` weiter, bleibt der Lauf gefaltet; das ist erwünscht.

Beobachtung: Zweimal von etwa 35 Abfragen kam kurz eine unvollständige Antwort (einmal eine leere Agentenliste, einmal ohne die vorhandene Codex-Zeile);
die jeweils nächste Abfrage war vollständig. Ursache nicht untersucht (Takt-Übergang vermutet).

## [G1] Ist die `sessionId` stabil und gleich der `CLAUDE_CODE_SESSION_ID` der Läufe?

Skript `g1.py`, Ausgabe nur Zählwerte. t = 0 und t = 900 s, 7 lebende `claude`-Prozesse (alle mit Sitzungsdatei und `sessionId`):

| Zeitpunkt | Codex-Wurzeln | Paare gleich | Paare verschieden | ohne Variablen |
|---|---|---|---|---|
| t = 0 | 2 | 2 | 0 | 0 |
| t = 15 min | 7 (davon 3 Attrappen) | 6 | 0 | 1 (Fremdlauf mit `env -i`) |

- Paare gesamt: **gleich 6, verschieden 0** (4 echte Läufe, 2 Attrappen mit geerbter Umgebung); Sitzungen **geändert k = 0** von 7 über 15 min.
- **Urteil [G1]: stabil** (nach dem Kriterium der Karte: ≥ 3 Paare, m = 0, k = 0). Vorbehalt: In den 15 min wurde kein `/clear` und kein Fortsetzen
  ausgelöst; dass die `sessionId` darüber stabil bleibt, ist nicht belegt (nur Unit-Tests). K5b schaltet damit `requireSessionMatch` ein; wer das
  Risiko „/clear löst den Lauf vom Chat“ scheut, sollte vorher ein `/clear` am Gerät beobachten.

## [G2] Setzt Claude Code im Terminal `CLAUDE_PID`?

- **Terminal-Chat: nicht prüfbar** – alle 7 lebenden Chats haben `CLAUDE_CODE_ENTRYPOINT=claude-desktop`; Kategorien `cli` und `andere`: 0.
- Desktop (zur Information, nicht die Frage): 7 Chats; bei 4 davon liegt die Bash-Shell (`/bin/zsh`) als direktes Kind; ihre Umgebung ist über `ps -E`
  lesbar (≈ 0,9 KB), aber die Zählung `CLAUDE_PID` = eigene PID war am Shell-Kind nicht belastbar (Befehlstext der Werkzeug-Shell mischt sich in die
  `ps -E`-Ausgabe). Über nicht-SIP-Nachfahren: mit passender `CLAUDE_PID` 3 Chats, ohne 1 (vermutlich nur Nachfahren, die der Chat selbst startet, z. B. Hilfsdienste, nicht über die Shell), nicht prüfbar 3 (keine Nachfahren).
  Die Umgebung dieser Sitzung selbst trägt `CLAUDE_PID` (gleich der PID ihres Chats).

## [G3] Trägt ein aus einem Claude-Chat gestartetes `agy` die Variablen?

**nicht prüfbar:** Es läuft ein `agy` (Projekt „gab“), ohne `claude`-Vorfahren und ohne `CLAUDE_PID`; ein aus einem Chat gestartetes gab es nicht (kein echter agy-Lauf gestartet, Kosten).

## Kosten (Blase zu)

Headroom-PID fest; CPU = Differenz `ps -o cputime` über ein 30-s-Fenster je Minute, `footprint` je Minute. Das Popover wurde nicht geöffnet.
Phase 1: Attrappen aus Fall 3–5 (3 Stück: direkt, abgelöst, fremd); Phase 2: ohne Attrappen.

| Phase | Fenster | CPU Mittel | CPU Median | CPU Max | Footprint |
|---|---|---|---|---|---|
| mit 3 Attrappen (10 min) | 10 | **0,54 %** | 0,57 % | 0,77 % | 25–28 MB |
| ohne Attrappen (10 min) | 10 | **0,52 %** | 0,47 % | 0,83 % | 26–28 MB |

Je Minute mit Attrappen: 0,57 / 0,57 / 0,70 / 0,57 / 0,57 / 0,50 / 0,77 / 0,47 / 0,37 / 0,37; ohne: 0,37 / 0,23 / 0,27 / 0,33 / 0,43 / 0,70 / 0,83 / 0,73 / 0,80 / 0,47.
- **Urteil gegen 1 % CPU (Blase zu): erfüllt** (Mittel 0,54 %, größtes Fenster 0,83 %). Der Unterschied mit/ohne Attrappen (+0,02 Punkte) liegt unter der
  Schwankung zwischen den Fenstern; mit Attrappen in drei Gruppen ist der Mehraufwand der Zuordnung nicht messbar. Die Grundlast (0,7 %, M-Ü0) wird nicht überschritten.
- Footprint 25–28 MB, wie die Grundlast in `messung-ml2.md` (26–27 MB).
- Nicht gemessen: 1 h angeheftet mit Läufen (M-Ü1 K11, [G4]).

## Einschränkungen

- **SIP-Befund:** Systemprogramme (z. B. `/bin/sleep`) geben über `KERN_PROCARGS2` **keine Umgebung** heraus (gemessen: 34 Byte, nur Pfad und Argumente).
  „Umgebung lesbar“ gilt daher nur für die kopierten Attrappen (Kopie außerhalb des Systempfads) und für echte Nicht-System-Programme wie Codex und agy.
  Ein Lauf, dessen Codex-Programm unter einem geschützten Pfad läge, würde nicht zugeordnet.
- **Attrappen sind keine echten Läufe:** `sleep` hat keine Kindprozesse (kein `codex-code-mode-host`), keine Argumente wie `exec -m …`; Modell/Stufe (K4) und
  Tätigkeit wurden nicht geprüft. Die Attrappen erbten `CLAUDE_PID` aus der Umgebung dieser Sitzung (kein Start über `env CLAUDE_PID=…` nötig).
- **Zählwerte:** Der Grundwert `subagents` des Chats schwankte durch gleichzeitige Claude-Subagenten; Fälle sind als Schritt gelesen. Fall 7 ist aus
  Prozess- und Zeilenlage geschlossen, nicht aus einem getrennten Zähler.
- **PID-Wiederverwendung und `/clear` nur in Unit-Tests** (K2/K2b); am Gerät weder eine neue Chat-PID mit alter PID noch ein `/clear` ausgelöst.
- **mbp nicht Teil:** Fernläufe und Fern-Mac-Faltung ([O3], Konzept §9) wurden nicht gemessen.
- **[G2]/[G3] offen** (kein Terminal-Chat, kein agy aus einem Chat); die Kategorie-Zählung bei [G2] ist wegen der Werkzeug-Shells nur eingeschränkt belastbar.
- Kosten nur Blase zu, 2 × 10 min, auf einem Gerät mit laufender Last (Chats, Solo-Läufe); nicht ohne Störeinflüsse.
- Die Instanz von Headroom wurde für die Messung neu gebaut und gestartet (HEAD 23a1b58); ein zweites Programm „Headroom Agents“ lief unabhängig weiter und wurde nicht angefasst.

## Entscheidungen nach der Messung (Hauptchat)

- **K5b entfällt vorerst:** [G1] ist nach dem Kartenkriterium „stabil“, aber ein `/clear` wurde am Gerät nicht beobachtet. `requireSessionMatch` bliebe damit ungeprüft: Ändert `/clear` die `sessionId`, würde der Lauf vom Chat gelöst (sichere Richtung, aber sichtbar falsch). Die PID-Regel plus die strengere Regel für Läufe direkt unter launchd (K2b) genügt. Nachholen, wenn ein `/clear` beobachtet wurde (Nutzer/Gerät).
- **Last-Aufteilung (Review K3b, Befund 2):** `report.load` entsteht vor dem Falten und bleibt es: das Last-Panel zeigt die Prozesse, wie sie laufen (Codex-Wurzel unter „Other“); die Chat-Zeile zählt den Lauf mit. Bewusst so, kein Fehler.
- **Beobachtung unvollständiger Abfragen (2 von ~35):** vermutlich Takt-Übergang beim Abfragen von `headroom-query`; beim 1-h-Lauf (M-Ü1 K11) mitzählen.
