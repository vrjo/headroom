# Changelog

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
