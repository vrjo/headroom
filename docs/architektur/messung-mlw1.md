# M-LW1 – Messung Lightweight-Modus

Rohdaten: `docs/architektur/messung-mlw1/` (`reihe.csv`, `teile.csv`, `footprint-*.txt`, `sample-*.txt`, `draw-*.log`, `k0b-ablauf.log`).
Auswertung: `scripts/auswerten-mlw1.sh docs/architektur/messung-mlw1`.

## Vorher (K0b, 2026-11-17 23:31 – 2026-11-18 01:12)

Release-Bau aus `bfaaa86` (HEAD + K0a), App 23:20 frisch gestartet. Je Zustand 20 Fenster zu 30 s, danach `sample <pid> 10`.
Blase und Reiter ohne Handarbeit per System Events (`click menu bar item 3 of menu bar 2`, Reiter: `click button <n> of group 1 of window 1`;
Knopf 2 RAM, 3 CPU, 4 GPU, 5 TEMP, 6 BATTERY, 7 POWER – die Leiste folgt nicht `metricOrder`).

**Einstellungen des Nutzers (Abweichungen vom Konzept-Standard fett):** Watt-, Akku-, AI-Item an, Temperatur-Item aus, `showEverything` aus,
**Board angeheftet** (`agentsBoardPinned = 1`, „Keep chats expanded“ an). Das Board ist damit in jedem Zustand sichtbar und misst im Takt
„angeheftet“; Z8 (Klick auf das AI-Item) holt nur das Board nach vorn und unterscheidet sich darum kaum von Z1. Während der Messung liefen
auf dem Rechner weitere Chats (Fremdlast nicht kontrolliert).

| Z | Zustand | CPU s je 30 s: Mittel | Median | Max | Std.-Abw. | ≈ % eines Kerns | `top`-Läufe |
|---|---|---|---|---|---|---|---|
| Z1 | Blase zu, Standard | 0,296 | 0,290 | 0,34 | 0,024 | 0,99 | 0 |
| Z2 | Blase zu, Temperatur-Item an (**teils bei gesperrtem Bildschirm**, s. u.) | 0,278 | 0,290 | 0,34 | 0,039 | 0,93 | 0 |
| Z3 | Blase offen, RAM | 1,141 | 1,150 | 1,26 | 0,066 | 3,81 | 0 |
| Z4 | Blase offen, CPU | 0,927 | 0,915 | 1,07 | 0,060 | 3,09 | 50 |
| Z5 | Blase offen, GPU | 0,608 | 0,605 | 0,69 | 0,040 | 2,03 | 0 |
| Z7 | Blase offen, TEMP (Rohdaten-Label `Z6`) | 1,318 | 1,335 | 1,52 | 0,095 | 4,39 | 0 |
| – | Blase offen, BATTERY (Rohdaten-Label `Z7`, zusätzlich) | 0,664 | 0,660 | 0,76 | 0,047 | 2,21 | 0 |
| Z8 | AI-Item geklickt, Board angeheftet | 0,269 | 0,270 | 0,38 | 0,037 | 0,90 | 0 |
| Z6 | Blase offen, POWER | **Messlücke** | | | | | |

`cpu_kinder_s` (`ps -S`) ist in allen Fenstern gleich `cpu_s`: die CPU der `top`-Kinder taucht dort nicht auf (`/usr/bin/top` ist setuid root).

**Inhaltswechsel der Menüleiste je 10 min:**

| Z | Punkte | Watt | Temperatur | Akku | AI | Summe |
|---|---|---|---|---|---|---|
| Z1 | 78 | 563 | – | 0 | 3 | 644 |
| Z2 | 122 | 310 | 476 | 0 | 5 | 913 |
| Z3 | 83 | 401 | – | 0 | 10 | 494 |
| Z4 | 64 | 550 | – | 0 | 13 | 627 |
| Z5 | 105 | 561 | – | 0 | 9 | 675 |
| Z7 (TEMP) | 72 | 410 | – | 0 | 16 | 498 |
| BATTERY | 86 | 338 | – | 0 | 2 | 426 |
| Z8 | 92 | 318 | – | 0 | 4 | 414 |

**Footprint (`phys_footprint`, 11 Stichproben je Zustand):** Blase zu 71 MB im Mittel (Max 112), Blase offen 126–136 MB (Max 134–143),
Z8 78 MB (Max 124). Prozess-Höchstwert `phys_footprint_peak` 167–174 MB – seit App-Start, keinem Zustand zuordenbar. Die Werte liegen deutlich
über den Vergleichswerten des Konzepts (25–37 MB); das angeheftete Board mit aufgeklappten Chats ist der naheliegende, hier nicht belegte Grund.

### Messlücken und Abweichungen von der Karte

- **Z6 (POWER) fehlt.** Im ersten Durchlauf lag unter Knopf 5/6 TEMP/BATTERY statt POWER/TEMP. Die Nachmessung (Label `Z6-POWER`, 01:01–01:12)
  ist **ungültig**: der Bildschirm war inzwischen gesperrt (`CGSSessionScreenIsLocked`), die Blase ließ sich nicht öffnen, `metric` blieb `ram`.
- **Z2** lief 00:48–00:59; in dieser Zeit wurde der Bildschirm gesperrt (Fensterzahl danach 0). Die CPU-Werte passen zu Z1, die
  Inhaltswechsel sind nur eingeschränkt belastbar.
- **CPU je `top`-Lauf** ist mit `ps -S` nicht messbar (s. o.). Ersatz: direkte Messung desselben Aufrufs,
  `LC_ALL=C /usr/bin/time -p /usr/bin/top -l 2 -s 1 -stats pid,mem,cpu`, fünf Läufe: user 0,05 s + sys 0,45–0,47 s = **0,50–0,52 s CPU je Lauf**
  (Laufzeit 1,5 s). In Z4 waren es 50 Läufe in 10 min, also ≈ 26 s CPU außerhalb des Headroom-Prozesses – mehr als Headroom selbst in
  derselben Zeit verbraucht (18,6 s).
- Folge für K5/K5b: Messungen mit offener Blase brauchen einen entsperrten, wachen Bildschirm (`caffeinate -d` für die Dauer der Messung).

## Tor

- `top je Lauf: 0,51 s CPU` (direkt gemessen, nicht über `ps -S`)
- `L3: bauen`
- `L10: ja` (Z1: Watt-Item 563 von 644 Inhaltswechseln = 87 %)
