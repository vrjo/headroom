import Foundation
import IOKit
import IOKit.ps
import IOKit.pwr_mgt

// Die drei Meldungen aus <IOKit/pwr_mgt/IOPMLib.h>. In Swift tauchen sie nicht auf —
// sie stammen aus einem C-Makro, und Swift übernimmt nur echte Konstanten.
private let messageCanSystemSleep: UInt32 = 0xE0000270
private let messageSystemWillSleep: UInt32 = 0xE0000280
private let messageSystemHasPoweredOn: UInt32 = 0xE0000300

/// Die Augen des Daemons: wann sich die Stromversorgung ändert, und wann der Mac
/// schlafen geht.
///
/// ## Warum beides und nicht nur ein Timer
///
/// Ein Ladelimit, das nur alle dreißig Sekunden hinsieht, überschreitet sich um bis zu
/// dreißig Sekunden Ladung. Die Meldungen des Systems kommen dagegen genau dann, wenn
/// sich etwas ändert — Netzteil an, Netzteil ab, Ladestand einen Punkt weiter. Der
/// Timer bleibt als Rückfall, falls eine Meldung ausbleibt; er ist der Gurt, nicht der
/// Motor.
///
/// ## Der Schlaf ist der kritische Teil
///
/// Schläft der Mac, sieht niemand mehr nach, und ein offenes Gatter lädt stundenlang
/// weiter — genau die Anforderung, die nicht verletzt werden darf. Deshalb meldet sich
/// dieser Wächter **vor** dem Einschlafen: der Daemon schließt das Gatter, solange er
/// noch handeln kann. Beim Aufwachen entscheidet er neu.
///
/// `IORegisterForSystemPower` braucht normalerweise einen Runloop; der Daemon hat
/// keinen, er lebt in `dispatchMain()`. Deshalb hängt der Meldungs-Port an einer
/// Warteschlange statt an einem Runloop — dafür gibt es
/// `IONotificationPortSetDispatchQueue`.
// IOKit hält die Rückrufzeiger, während die Instanz für die gesamte Lebensdauer des
// Daemons lebt. Die eigenen Felder werden nur beim Start beziehungsweise auf ihren
// zugeordneten Warteschlangen berührt.
final class PowerWatch: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.headroom.chargedaemon.power")

    private var connection = io_connect_t()
    private var notifier: io_object_t = 0
    private var port: IONotificationPortRef?
    private var sourceTimer: DispatchSourceTimer?
    private var powerSource: CFRunLoopSource?
    private var runLoop: CFRunLoop?

    /// Etwas an der Stromversorgung hat sich geändert.
    var onChange: (@Sendable () -> Void)?
    /// Der Mac geht schlafen. Läuft **bevor** das System wegdämmert; was hier nicht
    /// erledigt wird, wird es für Stunden nicht.
    var onWillSleep: (@Sendable () -> Void)?
    var onDidWake: (@Sendable () -> Void)?

    func start() {
        startSleepWatch()
        startPowerSourceWatch()
        startBackstop()
    }

    // MARK: Schlaf und Aufwachen

    private func startSleepWatch() {
        // Der Kontext trägt `self` weiter — die C-Rückrufe kennen kein Swift-Objekt.
        let context = Unmanaged.passUnretained(self).toOpaque()
        var notifier: io_object_t = 0
        let callback: IOServiceInterestCallback = { context, _, messageType, argument in
            guard let context else { return }
            let watch = Unmanaged<PowerWatch>.fromOpaque(context).takeUnretainedValue()
            switch messageType {
            case messageCanSystemSleep:
                // **Nur zustimmen, sonst nichts.** Das ist die Frage „darf ich?", und
                // sie wird oft gestellt, ohne dass daraus Schlaf wird: eine Mausbewegung
                // genügt, und der Ruhezustand ist abgesagt. Wer hier das Gatter schließt,
                // schließt es auch in diesem Fall — und niemand macht es wieder auf, weil
                // kein Aufwachen kommt. Bis zu dreißig Sekunden ohne Ladung, aus dem
                // Nichts. Gehandelt wird deshalb erst beim Punkt ohne Rückkehr.
                IOAllowPowerChange(watch.connection, Int(bitPattern: argument))
            case messageSystemWillSleep:
                // Jetzt ist es entschieden. Hier bleiben ein paar Sekunden, um zu
                // handeln, bevor das System wegdämmert.
                watch.onWillSleep?()
                IOAllowPowerChange(watch.connection, Int(bitPattern: argument))
            case messageSystemHasPoweredOn:
                watch.onDidWake?()
            default:
                break
            }
        }

        // **Keinen eigenen Port anlegen.** `IORegisterForSystemPower` erzeugt ihn selbst
        // und reicht ihn hier heraus; ein zuvor erzeugter blieb übrig und wurde nie
        // freigegeben — ein Leck bei jedem Start, und der Zweig, der ihn benutzt hätte,
        // war unerreichbar.
        connection = IORegisterForSystemPower(context, &self.port, callback, &notifier)
        guard connection != 0, let port = self.port else { return }
        self.notifier = notifier
        IONotificationPortSetDispatchQueue(port, queue)
    }

    // MARK: Meldungen der Stromquelle

    private func startPowerSourceWatch() {
        // `IOPSNotificationCreateRunLoopSource` liefert nur an einen Runloop. Der
        // Daemon hat keinen, also bekommt dieser Wächter einen eigenen Faden mit einem —
        // ein schlafender Thread kostet nichts, und die Meldung kommt sofort statt beim
        // nächsten Timer.
        let thread = Thread { [weak self] in
            guard let self else { return }
            let context = Unmanaged.passUnretained(self).toOpaque()
            let callback: IOPowerSourceCallbackType = { context in
                guard let context else { return }
                Unmanaged<PowerWatch>.fromOpaque(context).takeUnretainedValue().onChange?()
            }
            guard let source = IOPSNotificationCreateRunLoopSource(callback, context)?
                .takeRetainedValue() else { return }
            self.powerSource = source
            self.runLoop = CFRunLoopGetCurrent()
            CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .defaultMode)
            CFRunLoopRun()
        }
        thread.name = "com.headroom.chargedaemon.powersource"
        thread.start()
    }

    /// Der Gurt: alle dreißig Sekunden ohnehin nachsehen. Kostet einen Registry-Blick
    /// und rettet den Fall, in dem eine Meldung ausbleibt.
    ///
    /// **Nur, wenn er etwas retten kann** — bei eingeschaltetem Limit am Netzteil. Auf
    /// Akku oder mit ausgeschaltetem Limit lässt sich nichts überladen; der Helfer soll
    /// dann nicht zweimal je Minute aufwachen. Die Regel schaltet ihn mit
    /// `setBackstopActive` an und ab.
    private func startBackstop() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 30, repeating: 30, leeway: .seconds(5))
        timer.setEventHandler { [weak self] in self?.onChange?() }
        timer.resume()
        sourceTimer = timer
        backstopActive = true
    }

    /// Nur auf `queue` berührt — `resume` und `suspend` müssen paarweise bleiben.
    private var backstopActive = false

    func setBackstopActive(_ active: Bool) {
        queue.async { [weak self] in
            guard let self, let timer = self.sourceTimer, self.backstopActive != active else { return }
            self.backstopActive = active
            if active { timer.resume() } else { timer.suspend() }
        }
    }
}
