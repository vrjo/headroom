import SwiftUI

/// Deliberately its own page rather than part of the main surface: this is read once,
/// and after that it is only in the way.
struct ExplanationView: View {
    /// Der aktuelle Messwert — die erste Antwort rechnet mit den Zahlen dieses Macs statt
    /// mit einem Beispiel, das auf jedem anderen falsch wäre.
    let sample: MemorySample
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Derselbe Kopf wie in den Einstellungen: beide Seiten sind Unterseiten des
            // Fensters und sollen sich auch so lesen.
            PageHeader(title: "How it works", back: back)

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Topic(
                        title: "Why is pressure so much lower than memory used?",
                        text: """
                        These are two different quantities, and they almost always sit \
                        far apart.

                        **Used** is everything currently in use — right now \
                        \(Int(sample.usedPercent.rounded())) %, \(ByteFormat.string(sample.used)) of \
                        \(ByteFormat.string(sample.total)). **Pressure** is at \
                        \(Int(sample.pressurePercent.rounded())) %.

                        **Pressure** is only the part the system can no longer take \
                        back: wired memory that cannot be paged out, plus compressed \
                        memory. Everything else — cached files, anything still \
                        compressible — is occupied but available again the instant a \
                        program needs it.

                        That is why the indicator can stay green with most of the \
                        memory in use. It is not a fault but the normal state: macOS \
                        deliberately keeps memory full, because unused memory is wasted \
                        memory. Activity Monitor behaves exactly the same way.
                        """
                    )

                    Topic(
                        title: "What do the three dots mean?",
                        text: """
                        **RAM** shows wired and compressed memory as a share of installed RAM. System warnings and active swap can raise the colour to amber or red. A hollow centre means active swap.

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
                        title: "What do the colours mean?",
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
                        title: "What colours CPU and GPU?",
                        text: """
                        The thermal state of the machine — the system's own judgement, \
                        not a threshold invented here. Amber means the Mac is getting \
                        warm; red means macOS is already slowing things down to cool \
                        off. The menu bar dots show current RAM, CPU and GPU load; \
                        thermal state is shown separately in the temperature view.
                        """
                    )

                    Topic(
                        title: "Going back in time",
                        text: """
                        Point at the chart and the list below shows the state at that \
                        moment, reordered by what each program used then — including \
                        programs that have since quit, marked accordingly. Click to hold \
                        the moment so you can move the pointer down to the list; click \
                        again to return to live.
                        """
                    )
                }
                .padding(.bottom, 8)
            }
            .scrollIndicators(.never)
        }
        .padding(18)
        .frame(width: 384, height: FloatingWindow.clampedSecondaryHeight(preferred: 600))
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
