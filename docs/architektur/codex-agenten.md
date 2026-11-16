# Codex- und agy-Läufe als Agenten (M-X1)

Stand 2026-11-16. Anlass: Nutzer sieht im Dashboard die Codex-Sitzung (`Mac-Windows-LLM-Setup · Building`) als einzelne, nicht
aufklappbare Zeile. Wörtlich: „Die Codex-Sitzung wird überhaupt nicht als Agent angezeigt. Also der Hauptchat ist zu sehen,
Mac, Windows, LLM, Setup, aber ich kann es nicht aufklicken und dann einen Agent sehen. Und wenn jetzt ein Projekt mehrere
Agents parallel laufen lässt, dann will ich das natürlich auch sehen können.“

## Befund (Diagnose, nur gelesen)
- Der Aufklapp-Pfeil hängt an `AgentChat.runningAgents > 0` (`AgentsView.swift` ~675). `runningAgents`/`subagents` setzt nur der
  Sampler und nur für Claude-Chats (`AgentSampler.swift` `countAgents`, `annotate`, aus `<slug>/<sessionId>/subagents/`).
- `AgentClassifier.classify` (Schleife über `roots`, ~Z. 306–334) legt jede eigenständige `codex`-/`agy`-Wurzel als eigene Zeile an
  (`id = "<tool>:<pid>:<start>"`). Mehrere parallele Läufe im selben Ordner werden zu N einzelnen Zeilen, nie zu einer Gruppe.
- Codex selbst startet keine Subagenten (alle Rollouts `thread_source: "user"`). Eine echte Agentenquelle für Codex ist nur
  „mehrere `codex exec`-Prozesse im selben Projekt“. Die Läufe entstehen aus dem Solo-Starter und lösen sich vom Prozessbaum des
  startenden Claude-Chats ab (`start_new_session`); eine Zuordnung zum Claude-Chat über den Prozessbaum ist nicht möglich.

## Entscheidung (autark vom Hauptchat getroffen, Nutzer kann umlenken)
**Gruppieren je (Werkzeug, Projekt)** statt je Prozess – kleine Änderung, nur Prozessliste, kein Dateizugriff, leicht:
- Alle Codex-/agy-**Wurzeln mit gefundenem Projekt** (`found != nil`) und gleichem `(tool, project.path)` werden **eine** Zeile.
  Wurzeln ohne Projekt bleiben je Prozess eine Zeile (nicht gruppierbar).
- Die Zeile ist **aufklappbar ab einem laufenden Lauf** (Nutzerwunsch „bei laufenden Agenten“): `runningAgents = Anzahl Läufe`.
  Aufgeklappt eine Agentenzeile je Lauf (`SubagentInfo`: `id` = `"<pid>:<start>"`, `type` = `"codex exec"` bzw. `"agy"`,
  `description` = „since HH:mm“ (Startzeit lokal, ≤ 40 Zeichen, nur Anzeige), sortiert nach Start, dann PID).
- Chat-Werte: `id = "codex-run:<projektpfad>"` bzw. `"agy-run:<projektpfad>"` (nicht `codex:<pfad>`: das ist die ChatGPT-Server-
  Gruppe!), `rootPID` = kleinste PID, `rootStartMicroseconds` = deren Start, `memberPIDs` = Vereinigung, `footprint` und
  `cpuPercent` = Summe, `title` = Projektname wie heute, `status` wie heute (Codex/agy: nil).
- **Nicht** Teil von M-X1: Modell/Stufe je Lauf (stehen nur in den Startargumenten; Lesen kostet), Zuordnung der Läufe zum
  startenden Claude-Chat (bräuchte eine Markierung von `starter.py` im Solo-Projekt, wird von hier aus nicht geändert).
  Beides ist als Vorschlag in der Übergabe vermerkt.

## Folgen, die die Karte abdecken muss
1. Die Chat-`id` ändert sich (einmaliges Springen von aufgeklappt/eingefroren-Zuständen; kein Datenverlust).
2. Quit geht nur für `.leftRunning` (`AgentsLayout.quitTarget`): unverändert, Codex-Gruppen haben keinen Quit.
3. Der Sampler darf `runningAgents`/`subagents` für Nicht-Claude-Chats nicht zurücksetzen (heute: `guard` überspringt sie) –
   mit Test absichern.
4. `AgentReport.subagentCount` (Menüleisten-Zähler „agents working“) zählt die Läufe mit: gewollt (es sind laufende Agenten).
5. Abfrage-Socket (`QueryState.agents`): `subagents` ist nur die Zahl (E21), keine Namen/Beschreibung: unverändert sicher.
6. Leichtgewicht: nur Schleife über bereits vorhandene Wurzeln, keine neuen Lesezugriffe, keine neuen Timer.

## Tests (Soll)
- Zwei `codex`-Wurzeln gleiches Projekt → 1 Chat, `runningAgents == 2`, 2 `subagents`, Footprint = Summe, `memberPIDs` vereint.
- Gegenprobe: zwei verschiedene Projekte → 2 Chats, je `runningAgents == 1`.
- Eine Wurzel ohne Projekt bleibt eine Einzelzeile (id wie bisher `<tool>:<pid>:<start>`), `runningAgents == 0`.
- ChatGPT-Server-Gruppe (id `codex:<pfad>`) bleibt unverändert und kollidiert nicht mit `codex-run:<pfad>`.
- agy wie Codex.
- Layout/Ansicht: aufgeklappte Codex-Gruppe zeigt die Agentenzeilen (bestehende Layout-Tests für Claude als Vorbild).
- Sampler: Zustand eines Codex-Chats wird durch einen Sampler-Durchlauf nicht zurückgesetzt.
