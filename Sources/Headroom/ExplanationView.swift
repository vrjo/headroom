import SwiftUI

/// Deliberately its own page rather than part of the main surface: this is read once,
/// and after that it is only in the way.
struct ExplanationView: View {
    /// The memory explanation uses this Mac’s current reading.
    let sample: MemorySample
    let back: () -> Void

    private var memorySummary: String {
        guard sample.vmAvailable else {
            return "The current memory reading is unavailable. Headroom shows a dash until it has a reading."
        }
        return "Your Mac is using **\(ByteFormat.string(sample.used))** of \(ByteFormat.string(sample.total)) " +
            "(\(Int(sample.usedPercent.rounded()))%). Headroom shows **\(Int(sample.pressurePercent.rounded()))% pressure**."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Derselbe Kopf wie in den Einstellungen: beide Seiten sind Unterseiten des
            // Fensters und sollen sich auch so lesen.
            PageHeader(title: "How it works", back: back)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 10) {
                        Topic(
                            title: "How do I compare a spike across charts?",
                            text: """
                            Hover to preview a reading. **Click the spike** or choose **Hold latest**, then switch tabs to compare the same moment. Recording continues. Opening Battery ends the comparison because it uses a separate timeline.

                            Program lists show the closest available recording. A gap means there was no reading at that time.
                            """
                        )
                        HistoryShortcuts()
                    }

                    Topic(
                        title: "Why can memory use be high while pressure is low?",
                        text: """
                        \(memorySummary)

                        **Used** includes app memory that macOS can compress when it needs space. Headroom calculates **pressure** from wired and compressed memory as a share of installed RAM. The two percentages measure different things.
                        """
                    )

                    Topic(
                        title: "What do the three dots mean?",
                        text: """
                        **RAM** reflects memory pressure. System warnings and active swap can turn the dot amber or red. A hollow centre means active swap.

                        **CPU** and **GPU** show their own smoothed utilisation. Each dot goes from cyan through green and yellow to red. A grey GPU dot means the reading is unavailable. Click a dot to open its tab.
                        """
                    )

                    Topic(
                        title: "Where do the watt figures come from?",
                        text: """
                        From the system management controller, the small chip that \
                        oversees power and charging. The same source iStat Menus and \
                        Stats read, and it needs no administrator rights — these \
                        machine-level figures come straight from hardware, not a model.

                        **System total** is what the machine draws, **DC In** what the \
                        adapter delivers. On mains with a full battery the two nearly \
                        coincide; while charging, DC In is the larger of the two.

                        Which key means what was verified rather than copied: the \
                        controller's voltage times its current matched the DC In figure \
                        to two decimal places in every sample.
                        """
                    )

                    Topic(
                        title: "How accurate is power per app?",
                        text: """
                        **System total** comes straight from the management controller and \
                        covers the entire machine — display, graphics, SSD, fans, \
                        voltage conversion and system services.

                        Headroom reserves a clearly marked **System / Display / Base (estimated)** \
                        row and distributes the remaining variable watts across active apps \
                        weighted by macOS per-process CPU energy and GPU queue counters, so \
                        the visible rows plus **Other (estimated)** sum cleanly to **System total**.

                        Click any app row to inspect its raw measured CPU watts and GPU \
                        queue time per subprocess.
                        """
                    )

                    Topic(
                        title: "What does the orange ↗ arrow mean?",
                        text: """
                        Orange marks sustained growth or load — never a one-second spike.

                        In **RAM**, an orange bar and **↗** flag a program whose memory \
                        footprint has been climbing steadily over time (possible memory leak).

                        In **CPU**, an orange bar and **↗** flag a program holding sustained \
                        high processor load.
                        """
                    )

                    Topic(
                        title: "What is 100 % measured against?",
                        text: """
                        Your physical memory, \(ByteFormat.string(ProcessInfo.processInfo.physicalMemory)). \
                        Both curves share that scale: \
                        100 % would be the entire installed memory.

                        The pressure curve practically never reaches it — that would \
                        require all memory to be wired or compressed at once. Values \
                        around 30 % are unremarkable; from roughly 70 % it gets tight.
                        """
                    )

                    Topic(
                        title: "What do the RAM chart colours mean?",
                        text: """
                        The colour is not computed here. It comes straight from the \
                        kernel — the very value macOS itself uses to decide whether it \
                        must reclaim memory.

                        **Green** — normal, nothing to do.
                        **Amber** — the system is already reclaiming.
                        **Red** — memory is tight and programs are being held back.
                        """
                    )

                    Topic(
                        title: "Why do a program's two curves look different?",
                        text: """
                        They look back different distances. The small trend line in a row \
                        covers the last \(MonitorModel.sparklineMinutes) minutes (or the \
                        whole span, if that is shorter); the \
                        large chart shown when a row is expanded covers the entire \
                        recorded history — up to four hours.

                        On top of that, each is stretched to its own low and high. A \
                        spike that looks tiny across three hours fills the whole height \
                        of a 40-minute line.
                        """
                    )

                    Topic(
                        title: "Why is less freed than the figure promises?",
                        text: """
                        Programs made of several processes share memory between them. \
                        Adding the processes up counts that shared part more than once, \
                        so a group total is an upper bound. Expanding a row lists each \
                        process with its own size. Activity Monitor makes the same \
                        simplification in its tree view.
                        """
                    )

                    Topic(
                        title: "What is swap activity?",
                        text: """
                        The amount of swap in use says little on its own — it may be left \
                        over from yesterday. What matters is movement: when pages are \
                        continuously written out and read back, the machine is waiting on \
                        the disk, and that is exactly what feels sluggish. Hence the rate \
                        in MB/s next to the swap figure.
                        """
                    )

                    Topic(
                        title: "What do CPU and GPU measure?",
                        text: """
                        **CPU** is the share of all cores' time spent working, 0–100 %. \
                        Each program uses the same scale. On an 18-core Mac, one busy core is about 5.6 %. Sampling windows differ slightly. A program flagged with an arrow has \
                        been holding at least one full core for three minutes without \
                        pause: short bursts are normal, a stuck loop is not.

                        **GPU** is the device utilisation the graphics driver itself \
                        reports. On Apple Silicon, Headroom also reads per-process GPU \
                        queue time directly from the graphics accelerator without admin \
                        rights, grouping apps in ms/s with expandable subprocesses — \
                        or showing a plain fallback if the hardware exposes no counters.
                        """
                    )

                    Topic(
                        title: "What sets the CPU and GPU chart colours?",
                        text: """
                        The thermal state of the machine — the system's own judgement, \
                        not a threshold invented here. Amber means the Mac is getting \
                        warm; red means macOS is already slowing things down to cool \
                        off. The menu bar dots show current RAM, CPU and GPU load; \
                        thermal state is shown separately in the temperature view.
                        """
                    )
                }
                .padding(.trailing, 10)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.visible)
            .scrollIndicatorsFlash(onAppear: true)
        }
        .padding(18)
        .frame(width: 384, height: FloatingWindow.clampedSecondaryHeight(preferred: 600))
    }
}

/// Pair each shortcut with its action so VoiceOver reads them together.
private struct HistoryShortcuts: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            shortcut("⌘L", "Command L", "Hold the preview or latest sample")
            shortcut("←   →", "Left and right arrow keys", "Step through held readings")
            shortcut("⌘1–⌘7", "Command 1 to Command 7", "Select a tab from left to right")
            shortcut("Esc", "Escape", "Return to Live")
        }
    }

    private func shortcut(_ keys: String, _ spoken: String, _ action: String) -> some View {
        HStack(spacing: 10) {
            Text(keys)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Nebula.ink)
                .frame(width: 56, height: 20)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            Text(action)
                .font(.system(size: 12))
                .foregroundStyle(Nebula.body)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(spoken), \(action)")
    }
}

private struct Topic: View {
    let title: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Nebula.ink)
            Text(attributed)
                .font(.system(size: 12))
                .foregroundStyle(Nebula.body)
                .fixedSize(horizontal: false, vertical: true)
                .lineSpacing(2)
        }
    }

    /// Allows **bold** inside the running text.
    private var attributed: AttributedString {
        (try? AttributedString(
            markdown: text,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)
    }
}
