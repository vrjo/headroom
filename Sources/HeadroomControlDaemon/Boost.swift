import Foundation

enum Fan: Int, CaseIterable { case first, second }

protocol Fans {
    func supported() -> Bool
    func mode(_ fan: Fan) -> UInt8?
    func target(_ fan: Fan) -> Float?
    func speed(_ fan: Fan) -> Float?
    func setMaximum(_ fan: Fan) -> Bool
    func setManual(_ manual: Bool, for fan: Fan) -> Bool
}

protocol Journal {
    func pending(_ fan: Fan) -> Bool
    func claim(_ fan: Fan) -> Bool
    func setSwitching(_ switching: Bool, for fan: Fan) -> Bool
    func switching(_ fan: Fan) -> Bool
    func clear(_ fan: Fan)
}

/// Alle Zugriffe, einschließlich Schlaf, Verbindungsende und Zeitablauf,
/// laufen auf derselben seriellen Queue. Ein Neustart übernimmt nie eine
/// Restlaufzeit, sondern prüft nur noch die Rückgabe an die Automatik.
final class Boost {
    static let maximum: Float = 7826
    private let fans: Fans
    private let journal: Journal
    private let now: () -> Duration
    private var deadline: Duration?
    private var sleeping = false
    private(set) var owner: UUID?
    private var failure = ""
    var message: String { recovering ? "Auto unconfirmed. Check other fan controls." : failure }
    var remaining: Int {
        guard let deadline else { return 0 }
        let delta = deadline - now()
        return max(0, Int(delta.components.seconds) + (delta.components.attoseconds > 0 ? 1 : 0))
    }
    var recovering: Bool { owner == nil && Fan.allCases.contains(where: journal.pending) }

    init(fans: Fans, journal: Journal, now: @escaping () -> Duration) {
        self.fans = fans
        self.journal = journal
        self.now = now
        tick()
    }

    private func running(_ fan: Fan) -> Bool {
        fans.mode(fan) == 1 && fans.target(fan) == Self.maximum
    }

    func start(for client: UUID) {
        guard owner == nil, !recovering else { return }
        guard !sleeping, fans.supported() else {
            failure = "Fan boost unavailable on this system."
            return
        }
        guard Fan.allCases.allSatisfy({ fans.mode($0) == 0 }) else {
            failure = "Both fans must already be in automatic mode."
            return
        }
        failure = ""
        let limit = now() + .seconds(60)
        for fan in Fan.allCases {
            // Der Controller muss das volle Ziel bereits im Automatikmodus
            // annehmen. Bei gesperrtem Ziel niemals auf Handbetrieb wechseln.
            guard journal.claim(fan) else {
                stop("Could not save fan recovery state.")
                return
            }
            guard fans.mode(fan) == 0 else {
                journal.clear(fan)
                stop("Fan settings changed during startup.")
                return
            }
            guard fans.setMaximum(fan), fans.target(fan) == Self.maximum,
                  fans.mode(fan) == 0, journal.setSwitching(true, for: fan),
                  fans.setManual(true, for: fan), running(fan),
                  journal.setSwitching(false, for: fan) else {
                stop("Fan control was blocked or could not be verified.")
                return
            }
        }
        deadline = limit
        owner = client
        tick()
    }

    func tick() {
        guard let deadline else {
            if recovering { restore() }
            return
        }
        let time = now()
        guard time < deadline else { stop(); return }
        guard Fan.allCases.allSatisfy(running) else {
            stop("Fan settings changed. Boost stopped.")
            return
        }
        if !Fan.allCases.allSatisfy({ fan in
            guard let rpm = fans.speed(fan), rpm <= Self.maximum * 1.1 else { return false }
            return time < deadline - .seconds(45) || rpm >= Self.maximum * 0.85
        }) {
            stop("Could not confirm both fan speeds. Boost stopped.")
        }
    }

    func stop(_ reason: String = "") {
        owner = nil
        deadline = nil
        failure = reason
        restore()
    }

    private func restore() {
        for fan in Fan.allCases where journal.pending(fan) {
            // Keine fremde manuelle Drehzahl zurücksetzen. Bei ungeklärtem
            // Zustand bleibt die Markierung bis zum bestätigten Auto-Lesewert.
            // Bei einem Teilfehler während des Umschaltens kann auch der
            // Zielwert fehlen. Dann die Automatik trotzdem sofort anfordern.
            if fans.mode(fan) == 0 {
                journal.clear(fan)
            } else if journal.switching(fan) || running(fan) {
                _ = fans.setManual(false, for: fan)
                if fans.mode(fan) == 0 { journal.clear(fan) }
            }
        }
    }

    func disconnect(_ client: UUID) {
        if owner == client { stop() }
    }

    func sleep() { sleeping = true; stop() }
    func wake() { stop(); sleeping = false }
}
