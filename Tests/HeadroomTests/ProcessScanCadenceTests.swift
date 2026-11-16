import XCTest
@testable import Headroom

/// M-Ü0: Nur die RAM- und die CPU-Ansicht zeigen die Programmliste und brauchen den schnellen Scan.
/// Beleg: `sample` bei offenem Dashboard (Ansicht Agenten), 66 ms je 10 s im Prozess-Scan, ohne dass ihn die Ansicht zeigt.
@MainActor
final class ProcessScanCadenceTests: XCTestCase {
    func testClosedNeverScansFast() {
        for metric in Metric.allCases {
            XCTAssertFalse(MonitorModel.wantsFastProcessScan(popoverOpen: false, metric: metric), "\(metric)")
        }
    }

    func testListViewsScanFastWhenOpen() {
        XCTAssertTrue(MonitorModel.wantsFastProcessScan(popoverOpen: true, metric: .ram))
        XCTAssertTrue(MonitorModel.wantsFastProcessScan(popoverOpen: true, metric: .cpu))
    }

    func testAgentsAndOtherViewsDoNotScanFast() {
        for metric in Metric.allCases where metric != .ram && metric != .cpu {
            XCTAssertFalse(MonitorModel.wantsFastProcessScan(popoverOpen: true, metric: metric), "\(metric)")
        }
    }
}
