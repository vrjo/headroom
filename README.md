<div align="center">

<img src="assets/preview.png" width="128" alt="Headroom icon">

# Headroom — RAM Management for macOS

**See memory pressure in your menu bar. Find what is eating your RAM. Quit it in one click.**

[![Download](https://img.shields.io/github/v/release/vrjo/headroom?label=Download&style=for-the-badge&color=2ec27e)](../../releases/latest)
[![Platform](https://img.shields.io/badge/macOS-14%2B-black?style=for-the-badge&logo=apple)](#requirements)
[![Size](https://img.shields.io/badge/Download-3.7%20MB-blue?style=for-the-badge)](../../releases/latest)
[![Memory](https://img.shields.io/badge/Uses-27%20MB%20RAM-blue?style=for-the-badge)](#how-lightweight-exactly)
[![License](https://img.shields.io/badge/License-MIT-blue?style=for-the-badge)](LICENSE)

A native macOS menu bar app that shows real memory pressure, groups every app's
processes together, detects memory leaks, and frees RAM without opening Activity
Monitor.

**Native Swift app · Local history · No third-party dependencies**

Monitoring requires no helper. The optional charge limit and fan controls
each use a separate privileged helper installed with your approval.

</div>

---

## The problem

macOS hides the one number that matters. Activity Monitor buries memory pressure
behind a tab, splits one app into twenty nameless helper processes, and forgets
everything the moment you close it.

Headroom groups two independent buttons in one compact menu bar item. They move together.
Click the left dot for RAM or the right dot for CPU. The GPU tab uses the same
menu bar position as CPU and has its own chart.

## Features

**🎛 Memory, processor, graphics, power, battery, temperature and fans in one window**
The tabs follow the icons from left to right. Command-drag the icons in macOS to
reorder them. Tabs without a visible icon come last. Scroll to the bottom of the
RAM program list to see the optional memory breakdown. Swipe horizontally
to follow the tab order. The panel stays put as you switch and the pointer
tracks the corresponding menu bar item.

**Fans**
In this local build for Mac17,9, choose **FANS → Set up once** to install
the fan and power helper. Setup does not start cooling or change either
power mode. A new local build can require approval again because the helper
checks the installed client signature.

**Start · 60s** requests the maximum speed reported by both fans for up to
one minute. Expect considerable noise. **Stop & restore** ends the run early.
The helper manages the timeout and checks the return to automatic control.
Do not run another manual fan controller at the same time. If the controller
rejects a request, check the message and the measured speeds in the chart.
This feature uses undocumented controls and has only been exercised with
simulated hardware. It does not set a speed cap or change sensor readings.

Power modes can be set separately for the power adapter and battery. Quiet
can reduce energy use, noise and performance. High allows higher fan speeds
under load. Power modes persist after quitting. The RPM slider in Settings
only sets the warning colour. The optional menu bar indicator opens FANS.

**Two load indicators**
The left dot tracks wired and compressed memory as a percentage of RAM. A macOS
pressure warning raises the colour to amber or red. The right dot follows the
busier of the CPU and GPU, so a busy GPU stays visible even when the CPU is idle.
Both dots change gradually from cyan to red. CPU and GPU have separate charts
and share one menu bar anchor.

CPU usage in Programs is measured against all logical cores. On an 18-core Mac,
one fully occupied core contributes about 5.6%. Process scans and system samples
use slightly different time windows.

**Battery history**
The battery chart follows recent charging and discharging phases separately from
the shorter system charts. These are changes in charge, not the battery's lifetime
cycle count. The local record is bounded to 14 days and 4,096 observations.

**⚡ Watts, measured not estimated**
What the adapter delivers and what the system draws — in the menu bar, where the
battery percentage beside them turns amber once the battery has been covering the
difference for ten seconds, and in a view of its own — with voltage, current, battery health, cycles, temperature and the
adapter's own figures. Read from the system management controller, the same chip
Stats and iStat Menus read, with no administrator rights. Which key means what was
verified against voltage times current before a single number reached the screen.

**System pressure alerts**
Headroom reads the normal, warning and critical states from `kern.memorystatus_vm_pressure_level`. The chart separately shows the share of wired and compressed memory.

**📊 Two curves, one scale**
Memory *pressure* and memory *used*, over 15 minutes to 4 hours. They are different
numbers and usually far apart. Seeing the gap is the entire point.

**📦 Apps, not processes**
Electron and Chromium apps spawn dozens of helpers. Headroom groups them without a
single hardcoded app name: it walks to the outermost `.app` bundle, then falls back to
macOS's own responsibility mapping, then the parent chain. `Codex (Renderer)` lands
under ChatGPT automatically — because it physically lives inside `ChatGPT.app`.

**📈 Memory leak detection**
Every program's history is recorded and run through a linear regression. Programs that
grow *steadily* rather than fluctuate get flagged: *743 MB → 1.03 GB in 3 h*. The CPU
view has its own counterpart: a program holding a full core for three minutes without
pause is flagged as a runaway.

**⏱ Scrub back in time**
Hover the chart and the list below reorders itself to the state at that moment —
including programs that have since quit. Click to hold it. Nothing else on macOS does
this.

**⚡️ Two-stage quit**
Quit a whole app group or a single helper. The first click asks every app in the row
politely, so each can still show its save dialog; click the X again within half a
minute to force quit, or hold ⌥ to force it on the first click. The list holds still
while the pointer is in it, so the second click hits what the first one did. Mark apps
as protected so you never hit them by accident.

**Quit all** closes every program — Apple's included, protected ones excepted — and
forces what is still open after six seconds; the Dock, Finder and the rest of the
system's own interface stay. Headroom reopens itself afterwards.

**🌡 Chip temperature and clock speed**
The hottest core over the hottest spot of the graphics unit, in the menu bar and in a
view of its own — with the breakdown by cluster and the average clock of both. The
chart there covers three minutes, not four hours: a thermal curve stretched over an
afternoon is a straight line.

Temperatures come from the management controller, clocks from IOReport. While the
temperature view is open both are read **twice a second** into a recording that starts
when you open it; close it and only the menu bar's temperature item is read, once a
second — and nothing at all when that item is off. Reading all 73 sensors costs
20–40 ms, so what nobody is looking at is not measured.

**🔋 Battery, in one glance**
Charge as plain text beside the watts — green while it holds or rises, amber once the
battery is paying for the load, red below 20 %. Health, cycles, temperature, the
adapter's own figures and the optional charge limit sit in the battery view.

**↗ One click to Activity Monitor**
Opens it on the matching tab — memory, processor or energy — for when you want the
full tree. Not in the graphics view: Activity Monitor has no GPU tab, so there is
nothing honest to link to.

**🔒 Zero data collection**
The app contains no networking code at all — not disabled, absent. Verify it yourself:
`grep -r URLSession Sources/` returns nothing.

## How lightweight, exactly

The table below records earlier measurements. Memory usage varies with the number of
processes and which views have been opened. These figures are not a budget for the current build.

| | Headroom | Typical menu bar monitor |
|---|---|---|
| Download | **3.7 MB** | 20–60 MB |
| Memory, idle | **25–29 MB** | 80–200 MB |
| CPU, window closed | **0.7 %** (measured with the Mac under full load) | 1–5 % |
| Wakeups, window closed | **under one every two seconds** | — |
| Background processes | **0** | 1–2 helpers |
| Third-party dependencies | **0** | Many |
| Continuous animation | **none** | Common |

Getting there took actual decisions, not luck:

- **No charting library.** Every chart is drawn by hand into a single `Canvas` pass
  instead of building a view hierarchy per data point.
- **No animation loops.** An earlier build had a drifting background at 60 fps. It
  looked lovely and kept the GPU busy forever, which for a resource monitor is the
  wrong trade. It is static now.
- **The icons alone cost 20 MB.** `NSWorkspace` hands out app icons at every
  resolution up to 1024², and setting `size` only changes how they *draw*. They are
  redrawn once at 20 pt and the originals dropped.
- **Everything is sampled once a second**, and it costs less than the four-second
  tick it replaced. The graphics query was the reason: `IORegistryEntryCreateCFProperties`
  builds the driver's entire property tree — hundreds of entries — to read five of
  them, at 6.8 ms a call. Reading the one key that matters takes 0.28 ms.
- **Process scans cost 4 ms** and run every 30 s when the window is closed, 3 s when
  open. The one-second tick is sensors only.
- **The menu bar draws nothing while idle.** Dot colours change on band thresholds
  with hysteresis, the watt figure only past a 0.75 W deadband. Measuring every
  second does not mean redrawing every second.
- **The menu bar dot observes only the colour**, not the whole model — otherwise
  SwiftUI would redraw it every few seconds, forever.

## Attention to detail

The things nobody asks for but everybody feels:

- **Values match Activity Monitor** to within sampling noise. Two traps sit in the
  way, and both are handled: Activity Monitor counts in **1024-based units** while
  writing "GB", and its *Memory Used* is `total − free − file-backed` — **not** app +
  wired + compressed, which is off by nearly a gigabyte.
- **Bars never change size on hover.** An early version brightened the whole bar; the
  faint left end became visible and the bar *looked* longer though its width never
  moved. Only the visible end brightens now.
- **Rows are pinned to one height**, so bars stay identical when the list switches
  between live and historical view.
- **Three colours, three roles.** State is the traffic-light colour, quantity is
  neutral white, warning is one amber. Colour that means nothing is noise.
- **Historical rows have no quit button.** Their process IDs are stale, and PIDs get
  reused — a signal could hit the wrong program.
- **`/usr/bin/top` runs only for system processes that refuse to report their own
  memory**, only when a view shows them, and at most every 10 seconds with the window
  open — every five minutes with it closed. One run costs nearly a second of CPU.
- **Honest about limits.** Per-tab browser memory is impossible on macOS, and the app
  says so instead of inventing numbers.

## Install

### Homebrew

```bash
brew install --cask vrjo/tap/headroom
```

Homebrew installs the same build as the download below, so macOS shows the same
Gatekeeper warning on first launch — follow the steps there once. The cask lives in
[vrjo/homebrew-tap](https://github.com/vrjo/homebrew-tap).

Before uninstalling, stop any boost and remove the fan helper in **Settings → FANS → Remove fan helper**.
If you set up the charge limit, remove its helper in **Settings → Charge limit →
Remove** before uninstalling. It runs as root and would otherwise outlive the app.

### Manual download

1. Download the latest **[`Headroom.dmg`](../../releases/latest)**
2. Open it and drag **Headroom** onto **Applications**
3. Launch it — a coloured dot appears in your menu bar

> **⚠️ "Apple could not verify Headroom is free of malware"**
>
> Headroom is not notarised by Apple. Notarisation requires a paid Apple Developer
> Program membership ($99/year), which this project does not have. The app is *not*
> unsafe — the entire source is in this repository and contains no networking code at
> all. macOS simply cannot tell the difference between "unknown developer" and
> "malicious".
>
> **macOS 15 Sequoia and later** — right-clicking no longer works:
> 1. Try to open the app once and dismiss the warning
> 2. **System Settings → Privacy & Security**
> 3. Scroll down to **Security** — *"Headroom was blocked to protect your Mac"*
> 4. Click **Open Anyway**, then confirm with Touch ID or your password
>
> **macOS 14 Sonoma** — right-click the app → **Open** → **Open**.
>
> **If the .dmg itself will not open**, remove the quarantine flag first:
> ```bash
> xattr -d com.apple.quarantine ~/Downloads/Headroom-<version>.dmg
> ```
> That command tells macOS you trust this particular file. Only run it on files you
> obtained from a source you trust — here, this repository's releases page.
>
> You only do any of this once.

### Build from source

No Xcode required — Command Line Tools are enough.

```bash
git clone https://github.com/vrjo/headroom.git
cd headroom
./build.sh      # → Headroom.app
./package.sh    # → dist/Headroom-<version>.dmg (version from the VERSION file)
swift test      # the unit tests
```

## Requirements

macOS 14 (Sonoma) or later · Apple Silicon. Every sensor key, IOReport table and the
charge gate were measured on Apple silicon; the build is arm64 only.

## Where the numbers come from

| Reading | Source |
|---|---|
| Pressure colour | `kern.memorystatus_vm_pressure_level` |
| Power, voltage, current | `AppleSMC` — keys `PSTR`, `PDTR`, `PPBR`, `VD0R`, `ID0R`, `VP0R` |
| Battery and adapter | `IOPSCopyPowerSourcesInfo` plus `AppleSmartBattery` |
| Graphics load | `IOAccelerator` → `PerformanceStatistics` |
| Memory breakdown | `host_statistics64` / `HOST_VM_INFO64` |
| Per-process memory | `proc_pid_rusage` → `phys_footprint` |
| Process list | `KERN_PROC_ALL` via `sysctl` |
| Swap | `vm.swapusage` plus swap-in/out deltas |

## FAQ

<details>
<summary><b>Why is pressure so much lower than memory used?</b></summary><br>

They measure different things. *Used* is everything currently occupied. *Pressure* is
only the part macOS can no longer reclaim — wired and compressed memory. Cached files
and still-compressible pages are occupied but instantly available again.

macOS deliberately keeps memory full: unused RAM is wasted RAM. Green at 70 % used is
normal and healthy.
</details>

<details>
<summary><b>Does it free memory automatically?</b></summary><br>

No, deliberately. "RAM cleaner" apps that purge caches make your Mac *slower* — they
throw away data macOS kept for a reason. Headroom shows what is using memory and lets
you decide. That is the honest version of the same job.
</details>

<details>
<summary><b>Why does quitting free less than promised?</b></summary><br>

Apps made of several processes share memory. Adding processes up counts the shared
part more than once, so a group total is an upper bound. Expanding a row lists each
process with its own size. Activity Monitor makes the same simplification in its tree
view.
</details>

<details>
<summary><b>Can it show memory per browser tab?</b></summary><br>

No — and neither can anything else. WebKit does not expose which content process
serves which tab, and the mapping is not one-to-one anyway: same-site tabs share a
process, suspended tabs have none. Headroom names processes by role instead, which
reveals things a tab view cannot — like an extension using more memory than every tab
combined.
</details>

<details>
<summary><b>Why is there no power figure per program?</b></summary><br>

Because macOS does not publish one. Power is measured at the machine, not per
process, and nothing public divides it up. Activity Monitor's *Energy Impact* is not
watts either — it is a score built from processor time, wakeups and similar, on a
scale Apple has never documented. Reprinting a number like that beside real
measurements would suggest a precision that does not exist.

Separate processor and graphics wattage is missing for the same kind of reason: this
Mac's management controller carries 2158 keys and not one of them reports it.
</details>

<details>
<summary><b>What is stored, and where?</b></summary><br>

Four files in `~/Library/Application Support/Headroom/`, all on this Mac:

- `pressure.json` — the system curves: memory, processor, graphics, power, battery and
  temperature per sample;
- `history.json` and `timeline.json` — memory per program, keyed by bundle identifier
  or process name, with the program's display name. Together they show which programs
  ran when, within the window you chose;
- `menubar.log` — a short diagnostic log of the menu bar items.

No document names, no window titles, no network. Everything is capped at the history
span you chose (15 minutes to four hours). Delete the folder any time; the app starts
over. The charge-limit helper keeps its settings in
`/Library/Application Support/Headroom/`.
</details>

## Comparison

| | Headroom | Activity Monitor | "RAM cleaner" apps |
|---|---|---|---|
| Menu bar pressure indicator | ✅ | ❌ | Sometimes |
| Groups helpers under their app | ✅ | Partly | ❌ |
| Memory leak detection | ✅ | ❌ | ❌ |
| Historical scrubbing | ✅ | ❌ | ❌ |
| Survives restart | ✅ | ❌ | — |
| Power draw in watts | ✅ | ❌ | ❌ |
| Own footprint | **27 MB** | ~150 MB | Varies |
| Sends data anywhere | **Never** | Never | Often |

## Contributing

Issues and pull requests welcome. The codebase is about 12,400 lines of Swift with no
dependencies, heavily commented — see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how process
grouping, the leak radar and time travel actually work.

## License

MIT — see [LICENSE](LICENSE).

---

<div align="center">
<sub>

macOS memory monitor · RAM monitor for Mac · menu bar memory usage · memory pressure
indicator · macOS memory leak detection · free up RAM on Mac · Activity Monitor
alternative · Apple Silicon memory usage · lightweight macOS system monitor ·
SwiftUI menu bar app

</sub>
</div>
