<div align="center">

<img src="assets/preview.png" width="128" alt="Headroom icon">

# Headroom — RAM Management for macOS

**See memory pressure in your menu bar. Find what is eating your RAM. Quit it in one click.**

[![Download](https://img.shields.io/github/v/release/vrjo/headroom?label=Download&style=for-the-badge&color=2ec27e)](../../releases/latest)
[![Platform](https://img.shields.io/badge/macOS-14%2B-black?style=for-the-badge&logo=apple)](#requirements)
[![Size](https://img.shields.io/badge/Download-1.7%20MB-blue?style=for-the-badge)](../../releases/latest)
[![Memory](https://img.shields.io/badge/Uses-21%20MB%20RAM-blue?style=for-the-badge)](#how-lightweight-exactly)
[![License](https://img.shields.io/badge/License-MIT-blue?style=for-the-badge)](LICENSE)

A native macOS menu bar app that shows real memory pressure, groups every app's
processes together, detects memory leaks, and frees RAM without opening Activity
Monitor.

**1.7 MB download · 21 MB resident · 0.05 % CPU · no daemon · no network code.**

</div>

---

## The problem

macOS hides the one number that matters. Activity Monitor buries memory pressure
behind a tab, splits one app into twenty nameless helper processes, and forgets
everything the moment you close it.

Headroom puts a coloured dot in your menu bar — green, amber, red — using the exact
value the kernel uses to decide whether it must reclaim memory. Click it and you see
where your RAM went: grouped by program, sorted by size, ready to quit.

## Features

**🎛 RAM, CPU and GPU in one window**
A three-way switch at the top. All three views share the same time axis, the same
chart and the same design — switching never loses your place. CPU per program rides
on the scan the app already does for memory, so it costs nothing extra. The menu bar
dot shows the worse of memory pressure and thermal state.

**🟢 Real memory pressure, not a guess**
Driven by `kern.memorystatus_vm_pressure_level` — the same value macOS consults
internally. Not a formula someone invented.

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

**⚡️ One-click quit**
Quit a whole app group or a single helper. Apps are asked politely and can still show
save dialogs; hold ⌥ to force quit. Mark apps as protected so you never hit them by
accident.

**🔒 Zero data collection**
The app contains no networking code at all — not disabled, absent. Verify it yourself:
`grep -r URLSession Sources/` returns nothing.

## How lightweight, exactly

Most "system monitors" cost more than what they monitor. Measured numbers, not
adjectives:

| | Headroom | Typical menu bar monitor |
|---|---|---|
| Download | **1.7 MB** | 20–60 MB |
| Memory, idle | **21 MB** | 80–200 MB |
| CPU, window closed | **0.05 %** | 1–5 % |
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
- **Scans cost 4 ms** and run every 30 s when the window is closed, 3 s when open.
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
- **`/usr/bin/top` is called at most every 10 seconds**, and only for system processes
  that refuse to report their own memory.
- **Honest about limits.** Per-tab browser memory is impossible on macOS, and the app
  says so instead of inventing numbers.

## Install

### Homebrew (no security warning)

```bash
brew install --cask vrjo/tap/headroom
```

Homebrew strips the download quarantine flag, so the app just opens without the
Gatekeeper warning below. This is the recommended route. The cask lives in
[vrjo/homebrew-tap](https://github.com/vrjo/homebrew-tap).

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
> xattr -d com.apple.quarantine ~/Downloads/Headroom-1.0.0.dmg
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
./package.sh    # → dist/Headroom-1.0.0.dmg
```

## Requirements

macOS 14 (Sonoma) or later · Apple Silicon or Intel

## Where the numbers come from

| Reading | Source |
|---|---|
| Pressure colour | `kern.memorystatus_vm_pressure_level` |
| Memory breakdown | `host_statistics64` / `HOST_VM_INFO64` |
| Per-process memory | `proc_pid_rusage` → `phys_footprint` |
| Process list | `KERN_PROC_ALL` via `sysctl` |
| Swap | `vm.swapusage` plus swap-in/out deltas |

## FAQ

<details>
<summary><b>Why is pressure 30 % when 11 of my 16 GB are used?</b></summary><br>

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
part more than once, so a group total is an upper bound. The tooltip names the largest
single process too. Activity Monitor makes the same simplification in its tree view.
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
<summary><b>What is stored, and where?</b></summary><br>

Three JSON files in `~/Library/Application Support/Headroom/`, containing memory
history only — no file names, no window titles, no identifiers. Capped at four hours,
configurable down to 15 minutes. Delete the folder any time; the app starts over.
</details>

## Comparison

| | Headroom | Activity Monitor | "RAM cleaner" apps |
|---|---|---|---|
| Menu bar pressure indicator | ✅ | ❌ | Sometimes |
| Groups helpers under their app | ✅ | Partly | ❌ |
| Memory leak detection | ✅ | ❌ | ❌ |
| Historical scrubbing | ✅ | ❌ | ❌ |
| Survives restart | ✅ | ❌ | — |
| Own footprint | **21 MB** | ~150 MB | Varies |
| Sends data anywhere | **Never** | Never | Often |

## Contributing

Issues and pull requests welcome. The codebase is small (~3000 lines of Swift) and
heavily commented — see [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) for how process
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
