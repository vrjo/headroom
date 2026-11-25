import XCTest
@testable import Headroom

final class WorkerHoverPrivacyTests: XCTestCase {
    func testWorkerTaskChecksFullDescriptionBeforeTruncating() {
        let lead = "Umfangreiche Kontrolle der Anzeigen "
        XCTAssertNil(AgentsLayout.workerTask(lead + "sk-AbCd1234567890", role: nil))
        XCTAssertNil(AgentsLayout.workerTask(lead + "im Hauptfenster mit Kundendaten", role: nil))
        XCTAssertNil(AgentsLayout.workerTask(lead + "im Hauptfenster /tmp/beispiel", role: nil))

        let safe = lead + "im Hauptfenster bei kleiner Ansicht"
        let expected = String(safe.prefix(40))
        XCTAssertEqual(AgentsLayout.workerTask(safe, role: nil), expected)
        XCTAssertEqual(AgentsLayout.workerTask("Worker:\t" + safe, role: "worker"), expected)
    }
}
