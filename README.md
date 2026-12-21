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

Monitoring is read-only and requires no privileged helper.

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
The tabs follow the icons from left to right. Reorder them directly in **Settings → Menu Bar** (or Command-drag in macOS) and the tab strip stays in sync. Tabs without a visible icon come last. Expand any app row in RAM, CPU, GPU or Power to inspect its subprocesses, and swipe horizontally to follow the tab order. The panel stays put at a fixed 384 pt width as you switch and the pointer tracks the corresponding menu bar item.

**Fan history**

FANS shows measured speeds for up to two physical fans. **Off** means the
tachometer reported zero. A dash means the reading was unavailable. Hover to
inspect a sample or click to hold its timestamp. The summary shows each fan’s
observed peak and when it was last seen running.

History continues with the panel closed. The selected window (15 minutes to
4 hours) sets the sampling interval (about 2 to 32 seconds). Gaps mark missing
measurements. Short bursts between samples can be missed. Enable **Settings →
Menu Bar → Show fans in menu bar** for the highest available RPM. The tooltip
flags partial readings, and Macs reporting no fans have no fan item.

**Two load indicators**
The left dot tracks wired and compressed memory as a percentage of RAM. A macOS
pressure warning or active swapping can raise the colour to amber or red.
A hollow centre signals active swapping. Swap can stay allocated after activity
stops, so allocation alone leaves the dot solid. The right dot follows the
busier of the CPU and GPU, so a busy GPU stays visible even when the CPU is idle.
Both dots change gradually from cyan to red. CPU and GPU have separate charts
and share one menu bar anchor.

CPU usage in Programs is measured against all logical cores. On an 18-core Mac,
one fully occupied core contributes about 5.6%. Process scans and system samples
use slightly different time windows.

**Battery history**
The battery chart follows recent charging and discharging phases separately from
the shorter system charts, with **12h**, **24h**, **3d** and **7d** timeframe pills
directly above the graph. These are changes in charge, not the battery's lifetime
cycle count. The local record is bounded to 14 days and 4,096 observations.

**⚡ Transparent Power breakdown & rootless GPU processes**
What the adapter delivers and what the system draws — read directly from the SMC with no administrator rights — decomposed into a fixed **System / Display Base** row plus variable app-attributed watts weighted by measured CPU energy (`ri_energy_nj`) and active GPU share, summing cleanly to the actual System total. Expand any row for exact raw CPU watts and per-process GPU queue time (read rootlessly from Apple Silicon `AGXDeviceUserClient` without spawning `ioreg`).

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

**⏱ Scrub back in time across RAM, CPU, GPU and Power**
Hover any chart and the list below reorders itself to the exact state at that moment —
including programs that have since quit, marked accordingly. Click to hold it, and click
**Return to Live** when done. Nothing else on macOS does this.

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
The menu bar shows the hottest CPU core above the hottest GPU sensor. The
temperature chart tracks both maxima over your selected span of 15 minutes to
4 hours.

While the Temperature view is open, Headroom reads detailed temperatures from
the management controller and cluster clocks from IOReport **twice a second**.
With the view closed, the visible menu bar item updates once a second. If you
hide the item, Headroom takes just one temperature sample per chart point in
the background. History reuses live or menu bar readings whenever available.

**🔋 Battery, in one glance**
Charge as plain text beside the watts — green while it holds or rises, amber once the
battery is paying for the load, red below 20 %. The battery view shows health, cycles,
temperature and the adapter's own figures.

**Battery → Charge Limit** (macOS 27)
One slider sets the target from 50–80% (default 60%). Choose **Enable** to
apply it. With power connected, lowering the target from 70% to 60% asks
macOS to let the battery drain to 60% and hold there. Raise it to 75% to
request charging again. A single status line shows what Headroom can confirm.
**Disable** automatically restores the previous Apple setting, whether that
was an 80% limit or charging to 100%.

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
| Background processes (monitoring only) | **0** | 1–2 helpers |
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

**Upgrading from a version with a fan helper installed?** Before replacing the
old app, use that version to confirm automatic cooling for both fans and choose
**Settings → FANS → Remove fan helper…**. If recovery is pending or removal
fails, keep the old app and its recovery records until resolved. A stopped
fan alone cannot confirm automatic mode. This release has no fan controls
and cannot remove a previously installed service.

### Homebrew

```bash
brew install --cask vrjo/tap/headroom
```

Homebrew installs the same build as the download below, so macOS shows the same
Gatekeeper warning on first launch — follow the steps there once. The cask lives in
[vrjo/homebrew-tap](https://github.com/vrjo/homebrew-tap).

If you upgraded from an earlier version that had the removed legacy battery
charge helper installed, you can remove it manually in Terminal (without
affecting your battery history):

```bash
sudo launchctl bootout system/com.headroom.chargehelper 2>/dev/null || true
sudo rm -f /Library/LaunchDaemons/com.headroom.chargehelper.plist "/Library/Application Support/Headroom/HeadroomChargeDaemon"
```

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

### Optional Charge Limit helper

Starting Headroom and opening Battery never prompt for administrator access.
Enable asks for approval when it needs to install `HeadroomLimitHelper` at
`/Library/PrivilegedHelperTools/com.headroom.limithelper`. The helper saves
the original settings in an ownership journal before changing the native
macOS 27 MCL preferences in `com.apple.smartcharging.topoffprotection`.
It posts `com.apple.smartcharging.defaultschanged` so macOS can act on them.

Quit Headroom first. For standalone recovery, run just the first command.
For a full uninstall, run the whole block. The commands stop on failure so
you can retry with the helper and its ownership journal intact.

```bash
sudo /Library/PrivilegedHelperTools/com.headroom.limithelper --restore-and-exit &&
{ ! sudo launchctl print system/com.headroom.limithelper >/dev/null 2>&1 || sudo launchctl bootout system/com.headroom.limithelper; } &&
sudo rm -f /Library/LaunchDaemons/com.headroom.limithelper.plist \
  /Library/PrivilegedHelperTools/com.headroom.limithelper \
  "/Library/Application Support/Headroom/charge-limit-journal.json" \
  "/Library/Application Support/Headroom/limithelper-auth.json"
```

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

macOS 14 (Sonoma) or later · Apple Silicon. The build is arm64 only.

## Where the numbers come from

| Reading | Source |
|---|---|
| Pressure colour | `kern.memorystatus_vm_pressure_level` |
| Fan count and speeds | `AppleSMC` — `FNum`, `F0Ac`, `F1Ac` (read-only) |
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
<summary><b>How are per-program power figures calculated?</b></summary><br>

macOS measures total machine power at the SMC (`PSTR`), not per process. Headroom
decomposes that real System total transparently: a fixed **System / Display Base**
row accounts for display, platform and idle draw, while the remaining variable budget
is attributed across active apps weighted by their measured CPU energy
(`ri_energy_nj` from `proc_pid_rusage`) and active Apple Silicon GPU queue share
(`AGXDeviceUserClient`). Every app row plus the base row sums cleanly to the actual
System total, and expanding any app reveals its exact raw measured CPU watts and
per-subprocess GPU queue time.

Separate processor and graphics SMC wattage is still not exposed by the controller,
so per-app watts are clearly marked as estimated attribution rather than separate
hardware rails.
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
over.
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
