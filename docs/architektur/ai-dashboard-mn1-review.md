# M-N1 zweitblick auf das Detailkonzept (2026-11-16)

Befunde: 14 (hoch: 0). Alle 14 sind in `ai-dashboard-mn1.md` eingearbeitet; die Stellen tragen den Vermerk „Review n“.

1. mittel – ControlPath-Länge: +17 Byte Zufallssuffix → Name `~/.ssh/hr-%C`, Ausweichweg `ControlMaster=no`, `~/.ssh` muss dem Nutzer gehören (E4).
2. mittel – stderr wird gleichzeitig mit stdout gelesen und über 4 KB verworfen (E3).
3. mittel – `terminationHandler` statt `kill` auf möglicherweise wiederverwendete PID (§5).
4. mittel – E2 gestrichen, `Include` unter `~/.ssh` wird gelesen (E1, E2, O3).
5. mittel – Fernpfad: zwei Türen (Defaults + Runner), Test „manipulierte Defaults“ (E6, §10A).
6. mittel – `AgentText.clean`: `maxLength` als Parameter, Zl/Zp entfernen, Kürzung auch nach Unicode-Scalars (§4.7).
7. mittel – drei Fern-Item-Plätze beim Start vor den lokalen Items, nur ein-/ausblenden (E9).
8. mittel – Punktreihenfolge wie lokal über `DotLayout` (§6).
9. mittel – echte Prozesstests (hängend, SIGTERM ignoriert, stderr-Flut, > 2 MB stdout) und Gerätetest „Master startet“ (§10C, §11).
10. niedrig – eine Klickzone je Fern-Item (§6, Abweichung von NETZ vermerkt).
11. niedrig – eigener Zeilentyp `AgentRow`, Fern-Zeilen nie `AgentChat` (E10).
12. niedrig – bei Exit 0 und 1 dekodieren, Fehlerantwort kommt mit Exit 1 (§4.4).
13. niedrig – Vertrauensgrenze Nutzer-Config vermerkt; `UpdateHostKeys=no`, `LogLevel=ERROR` ergänzt (E3).
14. niedrig – Bildschirmsperre/-schlaf, 5 s statt 3 s als Entscheidung markiert, Test „kein `--since`“ (§5, E5/E8, §10A).

Bestätigt vom Prüfer: `StrictHostKeyChecking=yes` (E3) und der eigene ControlPath unter `~/.ssh` (E4) sind richtig.
Nicht geprüft: Testzahl 313, Zahlenbereiche §4.6 gegen den Encoder (Aufgabe der Karten).
Offen: kurzer zweiter Blick auf E4, §5 und §6 nach den Karten.
