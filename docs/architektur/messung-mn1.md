# M-N1 Messung – ohne Host (A), Anleitung für Messung B und Gerätetest (Karte K8)

Karte: `docs/architektur/ai-dashboard-mn1-karten.md` (K8). Konzept: `ai-dashboard-mn1.md` (§9, §11, §12). Messhilfe:
`scripts/measure-mn1.sh <pid> <minuten> <ordner>` (alle 30 s eine Zeile `zeit,cpu,rss_kb,ssh_master`, am Ende `footprint <pid>`).
Rohdaten: `docs/architektur/messung-mn1/` (`reihe.csv`, `footprint.txt`, `footprint-bytes.txt`, `top-samples.txt`; der gestörte
erste Lauf unter `lauf1-gestoert/`).

## Aufbau (Messung A)

- HEAD 9bc3f66 (K0–K7 samt Nacharbeiten). `swift test` gesamt: `Executed 409 tests, with 6 tests skipped and 0 failures`.
- `./build.sh` (Release, Version 1.3.0), Exit 0, `==> Fertig`.
- Alte Instanz (PID 27820) per `osascript quit` beendet, neue per `open "Headroom.app"`.
- Kein Host aktiv: `defaults read com.headroom.app remoteHosts` → Schlüssel nicht vorhanden; `pgrep -fl "ssh .*hr-"` leer,
  `ssh_master` in jeder Zeile 0. Das Skript startet selbst nie ein `ssh`.
- Probelauf: 1 Minute gegen PID 1912 (3 Zeilen, `ssh_master` 0, Footprint 27 MB, Spitze 31 MB).
- Messung A: zwei Läufe zu je 10 Minuten (21 Zeilen), jeweils nach Neustart und rund 5 Minuten Ruhe (wie M-C1). Der erste Lauf
  (PID 1912, `lauf1-gestoert/`) ist gestört (siehe Auffälligkeiten) und nur zur Dokumentation aufgehoben; **maßgeblich ist Lauf 2**
  (PID 30606, Start 21:17:00, Messung 21:21:55–21:31:56, Footprint 21:32).
- Einstellungen des Nutzers unverändert; Dashboard-Fenster von mir nie geöffnet.

## Tabelle A – ohne Host (Einheit MB = MiB)

Ziel: CPU Mittel **< 0,3 %**, Footprint geschlossen **≤ 30 MB**.

| Lauf | CPU Mittel (`ps`, 21 Werte) | CPU Spitze | CPU Mittel, letzte 9 Werte (4 min) | Footprint MB | Footprint-Spitze MB | RSS Mittel / Spitze MB | `ssh_master` | Urteil |
|---|---|---|---|---|---|---|---|---|
| Probe 1 min (≈10 s nach Start) | 0,8 (3 Werte) | 1,0 | – | 27 | 31 | 76,5 / 82,6 | 0 | Anlauf, nicht gewertet |
| Lauf 1 (gestört) | 4,49 | 29,6 | – | 36 | 42 | 85,7 / 92,7 | 0 | nicht gewertet |
| **Lauf 2 (Messung A)** | **3,00** | **13,6** | **0,63** (Spitze 0,9) | **44** (46 187 432 B) | **110** (115 344 296 B) | 86,6 / 106,4 | **0** | **Ziel verfehlt** |

Weitere Werte zu Lauf 2:

| Messung | Wert |
|---|---|
| `top`-Samples nach dem Lauf (4 Samples à 10 s, ruhige Phase) | 0,0 / 0,6 / 1,0 / 0,8 % |
| `ps`-CPU im Verlauf | 4,5 – 13,6 % bis 21:25:25, danach fallend auf 0,4 % (21:31:56) |
| Gesamte CPU-Zeit nach 16:06 min Laufzeit | 15,9 s (≈ 1,6 % über die ganze Laufzeit) |

## Auffälligkeiten (ehrlich, nichts optimiert)

- **Beide Ziele werden in diesem Lauf verfehlt:** CPU Mittel 3,0 % (Ziel < 0,3 %), Footprint 44 MB (Ziel ≤ 30 MB). Die ruhige
  Phase am Ende (letzte 4 Minuten) liegt bei 0,4–0,9 % (`ps`) beziehungsweise 0,0–1,0 % (`top`), also ebenfalls nicht unter 0,3 %.
  `ps`-CPU ist ein gleitender Wert; die Spitzen ziehen den Mittelwert weit nach oben.
- **Kein ssh im Spiel:** `ssh_master` war in allen 45 Zeilen 0, es gab keinen Host. Die Last stammt also nicht aus der
  Fernabfrage. Ob sie von Neuerungen aus M-N1 (Reiterleiste, Fern-Items im Verborgenen, Beobachter) oder von der Umgebung kommt,
  ist aus diesen Läufen **nicht** zu trennen.
- **Lastspitze mit Speicherzuwachs in beiden Läufen, jeweils etwa 6 Minuten nach dem Start:** Lauf 1 ab 21:07:48 (CPU bis 29,6 %,
  RSS 73 → 95 MB, bis 21:15:49), Lauf 2 ab 21:23:55 (CPU bis 13,6 %, RSS 80 → 109 MB, bis 21:25:55). Danach fällt der Footprint
  nicht zurück (Lauf 2: 44 MB, Spitze 110 MB; Probe 1 min: 27/31 MB). Ursache nicht ermittelt. Mögliche Auslöser, **nicht
  belegt:** ein von außen geöffnetes Dashboard (M-L1 maß offen 34 MB, geschlossen 24,2 MB), wechselnde Agentenlast auf diesem
  Mac (zur Messzeit etwa 49 Prozesse mit „claude“ im Befehl, Last 3,5–5), oder eine periodische Arbeit der App. Das Fenster wurde
  von mir nie geöffnet; ob der Nutzer es öffnete, ist unbekannt.
- **Nachtrag (Diagnose, 2026-11-16, belegt):** Die Spitzen fallen exakt auf **Öffnen des Fensters per Klick auf ein Statusitem**
  (Unified Log, `/usr/bin/log show --predicate 'processID == <pid>'`: `trackMouse send action on mouseUp`, danach
  `_kLSApplicationWouldBeTerminatedByTALKey=0` = Fenster offen, `=1` = zu). Lauf 1: Fenster offen 21:07:04–21:14:48 und
  21:15:10–21:15:45, RSS fiel um 21:15:49; Lauf 2: Klicks 21:22:58, 23:47, 24:16, 24:18, 24:51, 25:23, zu 21:25:45. Die „6 Minuten“ sind nur der Zeitpunkt,
  an dem jemand klickte. Kein M-N1-Pfad, kein RemoteMonitor (`ssh_master` immer 0). Der Rest nach dem Schließen (44 MB, MALLOC_SMALL 30 MB dirty,
  153 CG-image-Regionen) ist derselbe Befund wie M-L1 (54 MB nach offenem Dashboard, Leck oder nicht zurückgegebener Heap unbelegt).
  **Läufe mit Klick sind ungültig; Messung A muss bei garantiert geschlossenem Fenster wiederholt werden.** Ruhe-Grundlast gemessen
  (Differenz `ps -o time`, Fenster zu, Systemlast 5,1): **1,17 % über 60 s**. M-C1 hatte per `top` 0,0–1,1 %: ungefähr dasselbe, das Ziel < 0,3 % wurde vermutlich nie
  erreicht (1-s-Takt, Agent-Sampler alle 15 s, Scan alle 30 s bei ~49 `claude`-Prozessen; unbelegt) → Zielfrage und Optimierung gehören in M-L2.
  Gegenmessung alt/neu (Schritte, nicht ausgeführt): `git worktree add /tmp/hr-63c313f 63c313f`, dort `./build.sh`; abwechselnd A/B/A/B
  (alt = 63c313f, neu = HEAD): `osascript quit`, `open <app>`, 5 min Ruhe, 10 min Messung; je Lauf `pgrep -c claude`, `uptime` und Log auf `trackMouse`
  prüfen (Lauf mit Klick verwerfen); CPU als Differenz der kumulierten `ps -o time=` je 30 s. Bleibt alt ≈ neu ≈ 1 %, kommt die Grundlast nicht aus M-N1.
  Wichtig für Messungen im Gerätetest: das Fenster nicht öffnen und nicht gleichzeitig bauen/testen.
- Zum Vergleich M-C1 (`messung-mc1.md`, Stand vor M-N1): 25,9 MB nach 5 Minuten, Spitze 31,7 MB, `top` 0,0–0,9 %.
- **Folge:** Zahlen so eintragen; Optimierung ist nicht Teil von K8. Kandidat **M-L2**: Footprint-Spitze und CPU-Last bei
  Agentenlast untersuchen und gegen den Stand vor M-N1 gegenmessen (z. B. alten Build in getrenntem Ordner bauen).

## Messung B (Nutzer)

Macht der Nutzer selbst; kein Agent ruft `ssh` auf, auf `mbp` ist Headroom nicht installiert (Befund 10). Ohne Headroom auf `mbp`
endet jede Abfrage mit Exit 127 je 15 s; das misst die reinen ssh-Kosten.

1. Host einschalten: `defaults write com.headroom.app remoteHosts -array mbp`, danach Headroom neu starten (oder in
   Settings → Remote `mbp` einschalten).
2. Rund 5 Minuten warten, dann messen: `scripts/measure-mn1.sh "$(pgrep -x Headroom)" 10 /tmp/mn1-b`
3. Während des Laufs und danach: `pgrep -fl "ssh .*hr-"` – genau **ein** Master. Headroom beenden und erneut prüfen – **keiner**.
4. Aufräumen: `defaults delete com.headroom.app remoteHosts` beziehungsweise den Schalter in Settings → Remote ausschalten.
5. Werte aus `/tmp/mn1-b/reihe.csv` und `/tmp/mn1-b/footprint.txt` in Tabelle B eintragen. Mittel und Spitze der CPU:
   `awk -F, 'NR>1{s+=$2;n++;if($2>m)m=$2} END{printf "mean %.2f max %.1f\n",s/n,m}' /tmp/mn1-b/reihe.csv`;
   Footprint: `grep phys_footprint /tmp/mn1-b/footprint.txt`. Die Rohdaten nach `docs/architektur/messung-mn1/b/` kopieren.

### Tabelle B – mit Host `mbp` (Exit 127, Headroom dort nicht installiert)

Ziel wie A: CPU Mittel < 0,3 %, Footprint ≤ 30 MB.

| Lauf | CPU Mittel | CPU Spitze | Footprint MB | Footprint-Spitze MB | `ssh_master` (Mitte / nach Beenden) | Urteil |
|---|---|---|---|---|---|---|
| Fern-Gruppe sichtbar, Dashboard zu (Takt 15 s) | Nutzer | Nutzer | Nutzer | Nutzer | Nutzer | Nutzer |
| Dashboard offen, Reiter All (Takt 5 s, siehe Gerätetest) | Nutzer | Nutzer | Nutzer | Nutzer | Nutzer | Nutzer |

## Gerätetest (Nutzer, nach Installation mit Ja)

Voraussetzung: Der Hauptchat fragt einmal ausdrücklich nach der Installation auf `mbp` (Konzept §9); erst bei „Ja“ wird installiert
(Autostart per LaunchAgent ist eine weitere, getrennte Frage). Ergebnisse jeweils hier eintragen (Spalte „Ergebnis“).

Zwei Hinweise vorab:

- (a) Nach dem ersten Start mit M-N1 können die Headroom-Items einmalig an anderer Stelle stehen oder ausgeblendet sein (AppKit merkt Lage nach Erzeugungsreihenfolge) – Items danach mit Cmd-Ziehen neu ordnen.
- (b) Leiste voll machen (viele Items/schmaler Bildschirm): die Punkte bleiben, die Fern-Gruppe verschwindet, Settings → Remote zeigt den Hinweis; notieren, was macOS tatsächlich verdrängt.

Der Hinweis in Settings → Remote lautet: „Remote Macs are hidden in the menu bar to make room for Headroom's dots. Switch a Mac off and on again to retry.“

| # | Prüfpunkt (Konzept §11 und Zusätze) | Ergebnis |
|---|---|---|
| 1 | Mit Headroom auf `mbp`: Abschnitt zeigt dessen Chats, die Gruppe in der Menüleiste zeigt Punkte und Watt. | Nutzer |
| 2 | Verbindung trennen (WLAN aus/Tailscale aus): nach 2 Abfragen grau, Ursache in Settings → Remote; **kein** hängender `ssh` (`pgrep -fl "ssh .*mbp"` zeigt höchstens den Master). | Nutzer |
| 3 | `ps`: Headroom-CPU mit Fern-Gruppe, Dashboard zu, < 0,3 %; Footprint ≤ 30 MB (Zahlen in Tabelle B). | Nutzer |
| 4 | Erster Aufruf nach dem Start startet den ControlPersist-Master und kehrt zurück (kein Hängen auf Pipes); `pgrep -fl "ssh .*hr-"` zeigt danach genau einen Master je Host, nach Beenden von Headroom (`-O exit`) keinen. | Nutzer |
| 5 | Fernpfad auf Unsinn setzen: Feld rot, nichts gespeichert; falscher Hostschlüssel: Hinweis, keine Annahme. | Nutzer |
| O1 | `target ssh` (Konzept §12, A5): Liegt die Sitzungsdatei des Fernrechners dort, wo das Headroom auf `mbp` sie sucht? Ergebnis hier notieren. | Nutzer |
| T | Takt 5 s offen messen: Dashboard auf Reiter All öffnen und offen lassen, `scripts/measure-mn1.sh "$(pgrep -x Headroom)" 10 /tmp/mn1-b-offen`; CPU und Footprint in Tabelle B (zweite Zeile). Ist die CPU zu hoch, ist der Takt änderbar (Konzept §5). | Nutzer |
| a | Satz (a) oben: Stehen die Items nach dem ersten Start an anderer Stelle oder fehlen sie? Mit Cmd-Ziehen neu ordnen; danach Neustart: bleibt die Anordnung? | Nutzer |
| a2 | „Anordnung nach Start übernommen“: Die Start-Übernahme der Item-Anordnung läuft bei etwa 7,25 s nach dem Start. Beim Start auf Sprünge oder Neuordnung der Items achten; notieren, ob die Anordnung nach etwa 8 s steht. | Nutzer |
| a3 | Beim Start auf Layout-Warnungen oder einen Absturz achten (Konsole, `Headroom` filtern; Absturzberichte unter „Absturzberichte“ in der Konsole). | Nutzer |
| b | Satz (b) oben: Leiste voll machen. Bleiben die Punkte, verschwindet die Fern-Gruppe, erscheint der Hinweis in Settings → Remote? Notieren, was macOS tatsächlich verdrängt. | Nutzer |
| c | Im Reiter All erscheint oben ein leerer Streifen (Reserve der Last-Zeile). Prüfen, ob das stört. | Nutzer |
| d | Fern-Abschnitt bei unerreichbarem Host: Er zeigt „Can’t reach <alias>“ (beim ersten Mal ohne Erfolg mit dem Hinweis, `ssh <alias>` einmal im Terminal auszuführen, um den Rechner zu vertrauen). | Nutzer |
