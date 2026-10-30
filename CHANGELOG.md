# Changelog

## Unreleased — Headroom Mini

- **Headroom Mini** (`./build-mini.sh`): only the watt readout in the menu bar plus
  the charge limit in a plain menu. Pure AppKit, a two-second tick that pauses while
  the screen sleeps, redrawn only when a number changes, and the readout follows a
  light or dark menu bar.
- The charge helper (protocol 7) accepts Headroom Mini as well as Headroom. An older
  helper turns Mini away; Mini then offers to update it.
- The charge helper (protocol 8) also limits charging on older firmware, which has
  no `CHTE` but the `CH0B`/`CH0C` pair (M1–M3). As with `CHTE`, the limit stays off
  until the gate check has seen the charging current actually stop. Mini offers to
  update a helper older than itself.
- The key search (protocol 9) also looks for a charge gate: a key after which the
  adapter stays connected, the charging current drops to zero and comes back once
  the key is restored. It waits for the current instead of a fixed four seconds and
  tries every candidate. Mini offers it on Macs with no known gate — an M1 on
  macOS 27 has neither `CHTE` nor `CH0B`/`CH0C`.

## 1.2.0 — Power, and three dots

- **Three dots in the menu bar** instead of one: memory, processor, graphics, in the
  order the window's switch uses. Clicking a dot opens that view; clicking the same
  one again closes it. The window does not move when you switch — the bubble's arrow
  slides along the menu bar instead.
- The processor and graphics dots show **load**, not warnings: green below 60 %,
  amber to 85 %, red above, with a five-point hysteresis so a load hovering at a
  threshold does not flicker. The memory dot keeps its old meaning. Thermal state is
  no longer folded into the menu bar; it stays behind the curves in the window.
- **A power view.** System draw in watts over the same time axis, plus power,
  voltage, current, battery and adapter — read from the system management
  controller, the same source Stats and iStat Menus use, with no administrator
  rights and nothing estimated. Which key means what was verified against voltage
  times current before anything was wired up.
- **A watt readout in the menu bar**: what the adapter delivers on top, what the
  system draws below, both in plain white. The figure only changes once the reading is
  more than 0.75 W away from it, so it does not flicker.
- **A battery percentage** beside it, as plain text rather than a second battery
  symbol next to the system's own. It carries the colour, so the state is stated in one
  place: green while charge holds or rises, amber once the battery has been covering
  the load for ten seconds straight — which happens on mains too, whenever the draw
  exceeds what the adapter can supply — and red below 20 %.
- Menu bar type is the system's own interface font, the one the clock uses, sized
  against it: the percentage matches the system's battery figure exactly, and the watt
  lines sit slightly larger than the equivalent readout in Stats.
- Menu bar items are exactly as wide as what they draw. Nothing is padded out to a
  worst-case width, so there is no empty click area beside a figure, and both readouts
  sit on the same optical centre as the system's own items.
- Each dot and the watt readout can be switched off in Settings. The last remaining
  one is locked — a menu-bar-only program without a menu bar item cannot be reached.
- **Everything is measured once a second** now, not every four. It costs less than
  the old four-second tick did: the graphics query was rebuilt to read one key
  instead of the driver's entire property tree, which took 6.8 ms per call.
- **A link to Activity Monitor** in the corner of the window, opening it on the tab
  that matches the view: memory, processor or energy. There is none in the graphics
  view — Activity Monitor has no GPU tab, and a button that quietly went somewhere
  else would be worse than no button.
- **Battery is its own view now**, separate from power: the percentage in the menu bar
  opens charge, capacity, health, cycles and the adapter, the watt readout opens draw,
  voltage and current. Clicking from one to the other switches between them instead of
  closing the window.
- Fixed a crash when dragging the window taller. The window took its size from SwiftUI,
  which resizes it from inside its own layout pass and across several frames; a drag
  changes the height far faster than that settles, and the passes piled up until the
  stack gave out. The window now measures itself, once per change.
- No power figure per program, and none per processor or graphics unit on Apple
  silicon — macOS publishes neither. The window says so instead of guessing.
- Fixed: *Quit all* counted and terminated every process group rather than the ones
  on screen. The confirmation offered to quit 307 programs beside a list of 22.
  Nothing outside your own account was ever reachable, but the button now touches
  exactly what the list shows.
- History from 1.0.0 and 1.1.0 stays readable; the power curve simply starts where
  the measurements do.

## 1.1.0 — CPU and GPU

- A three-way switch at the top of the window: RAM, CPU, GPU. All three share the
  same time axis, history window, chart and design.
- **CPU**: total usage and 1-minute load, P/E core split on Apple Silicon, and a
  per-program list sorted by processor share — computed from the same
  `proc_pid_rusage` call the app already makes for memory, so it adds no syscalls.
  Programs holding a full core for three minutes without pause are flagged as
  runaways, the CPU counterpart to the memory leak radar.
- **GPU**: device, renderer and tiler utilisation plus driver memory, read from the
  graphics driver's own `PerformanceStatistics`. Deliberately no per-program list —
  macOS only exposes that through private interfaces, and a guessed list would be
  worse than none. The panel says so.
- CPU and GPU state colours come from the system's thermal state; the menu bar dot
  now shows the worse of memory pressure and thermal state.
- History files from 1.0.0 remain readable; the new curves simply start at zero.


## 1.0.0 — first release

The first public build. Everything below is new.

### Memory

- Menu bar dot driven by `kern.memorystatus_vm_pressure_level`, the value macOS
  itself uses — green, amber, red.
- Chart showing memory pressure and memory used on one scale, 15 minutes to 4 hours,
  surviving restarts.
- Full breakdown matching Activity Monitor to within sampling noise, including the two
  traps most reimplementations fall into: 1024-based units labelled "GB", and
  *Memory Used* being `total − free − file-backed`.
- Swap size and, more usefully, swap *activity* in MB/s.

### Programs

- Helper processes grouped under their app through a four-stage cascade — outermost
  `.app` bundle, macOS responsibility mapping, parent chain, executable name — with no
  hardcoded app names anywhere.
- Optional grouping by developer signature (Team ID).
- Apple background services filtered out by path plus activation policy, so the list
  shows programs rather than daemons.
- Quit a group or a single process; hold ⌥ to force quit; mark programs as protected.
- Quit-all with an in-window confirmation.

### History

- Leak radar: linear regression over each program's history flags steady growth.
- Time travel: hover the chart to see the program list as it stood at that moment,
  including programs that have since quit. Click to hold.
- Jump attribution: when one program caused a step change, it is named.

### Interface

- Single dark surface with a strict colour rule — state, quantity, warning, one colour
  each.
- Resizable program list, bounded by actual content.
- Floating "keep on top" window without system chrome.
- Settings and explanation pages in the app's own visual language.

### Footprint

- 1.7 MB download, ~21 MB resident, 0.05 % CPU with the window closed.
- No background daemon, no helper process, no third-party dependencies.
- No networking code of any kind.
