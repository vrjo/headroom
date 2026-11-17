import XCTest

// sRGB, D65 und CIE-Lab; Simulation nach Machado, Oliveira, Fernandes (2009), Stärke 1,0.
enum ToneContrast {
    typealias RGB = (Double, Double, Double)
    enum View: String, CaseIterable { case normal, protan, deutan, tritan }

    static func linear(_ value: Double) -> Double {
        value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
    }
    static func lab(_ rgb: RGB, view: View = .normal) -> RGB {
        let input = [linear(rgb.0), linear(rgb.1), linear(rgb.2)]
        let matrix: [[Double]]
        switch view {
        case .normal: matrix = [[1,0,0], [0,1,0], [0,0,1]]
        case .protan: matrix = [[0.152286,1.052583,-0.204868], [0.114503,0.786281,0.099216], [-0.003882,-0.048116,1.051998]]
        case .deutan: matrix = [[0.367322,0.860646,-0.227968], [0.280085,0.672501,0.047413], [-0.011820,0.042940,0.968881]]
        case .tritan: matrix = [[1.255528,-0.076749,-0.178779], [-0.078411,0.930809,0.147602], [0.004733,0.691367,0.303900]]
        }
        let v = matrix.map { row in min(1, max(0, zip(row, input).reduce(0) { $0 + $1.0 * $1.1 })) }
        let x = (0.4124564*v[0] + 0.3575761*v[1] + 0.1804375*v[2]) / 0.95047
        let y = 0.2126729*v[0] + 0.7151522*v[1] + 0.0721750*v[2]
        let z = (0.0193339*v[0] + 0.1191920*v[1] + 0.9503041*v[2]) / 1.08883
        func f(_ t: Double) -> Double { t > pow(6.0/29, 3) ? cbrt(t) : t / (3 * pow(6.0/29, 2)) + 4.0/29 }
        return (116*f(y)-16, 500*(f(x)-f(y)), 200*(f(y)-f(z)))
    }
    static func deltaE(_ a: RGB, _ b: RGB, view: View) -> Double {
        let x = lab(a, view: view), y = lab(b, view: view)
        return sqrt(pow(x.0-y.0,2) + pow(x.1-y.1,2) + pow(x.2-y.2,2))
    }
    static func rgb(_ hex: Int) -> RGB {
        (Double((hex >> 16) & 255)/255, Double((hex >> 8) & 255)/255, Double(hex & 255)/255)
    }

}

final class ToneContrastTests: XCTestCase {
    private let models: [(String, ToneContrast.RGB)] = [
        ("Fable", ToneContrast.rgb(0xF2EAFF)), ("Opus", ToneContrast.rgb(0xEE66C8)),
        ("Sonnet", ToneContrast.rgb(0x56D2EC)), ("Haiku", ToneContrast.rgb(0x4B3FC4)),
        ("Other", ToneContrast.rgb(0x686E7A))]
    private let codex = ToneContrast.rgb(0x10A37F), agy = ToneContrast.rgb(0x4285F4)
    private let void: ToneContrast.RGB = (0.043, 0.043, 0.067)

    func testLabKnownValues() {
        XCTAssertEqual(ToneContrast.lab((1,1,1)).0, 100, accuracy: 0.1)
        XCTAssertEqual(ToneContrast.lab((0,0,0)).0, 0, accuracy: 0.1)
    }

    func testToolTonesContrast() {
        func valid(_ a: ToneContrast.RGB, against others: [ToneContrast.RGB]) -> Bool {
            ToneContrast.deltaE(a, void, view: .normal) >= 43 && others.allSatisfy { b in
                ToneContrast.View.allCases.allSatisfy { view in
                    ToneContrast.deltaE(a, b, view: view) >= (view == .normal ? 30 : 14)
                }
            }
        }
        let tones = models + [("Codex",codex), ("agy",agy)]
        print("K6-TABELLE-ANFANG")
        print("\n## K6 Farbprüfung\n")
        print("sRGB → lineares RGB → XYZ (D65) → CIE-Lab; ΔE 1976. Machado, Oliveira, Fernandes 2009, Stärke 1,0; simuliertes lineares RGB auf [0, 1] begrenzt.")
        print("\nGrenzen: normal ≥ 30 für Paare mit Codex oder agy, Simulationen ≥ 14; alle sieben Töne zu Nebula.void normal ≥ 43. Codex #10A37F und agy #4285F4 bleiben unverändert. Keine Aufhellung nötig.")
        print("\nBegründung: Das schwächste Paar der bestehenden Claude-Palette liegt bei 11,9 (Opus/Sonnet Deutan); 14 liegt darüber.")
        print("| Paar | Normal | Protan | Deutan | Tritan |\n|---|---:|---:|---:|---:|")
        for i in tones.indices {
            for j in tones.indices where j > i {
                let values = ToneContrast.View.allCases.map { String(format: "%.1f", ToneContrast.deltaE(tones[i].1, tones[j].1, view: $0)) }
                print("| \(tones[i].0) / \(tones[j].0) | \(values.joined(separator: " | ")) |")
            }
        }
        for tone in tones {
            print(String(format: "| %@ / Nebula.void | %.1f | – | – | – |", tone.0, ToneContrast.deltaE(tone.1, void, view: .normal)))
        }
        let codexOK = valid(codex, against: models.map(\.1) + [agy])
        let agyOK = valid(agy, against: models.map(\.1) + [codex])
        let backgroundsOK = tones.allSatisfy { ToneContrast.deltaE($0.1, void, view: .normal) >= 43 }
        print("\nUrteil: \(codexOK && agyOK && backgroundsOK ? "erfüllt mit Grenze 14 (Nutzerentscheidung 2026-11-17)" : "Grenzen verfehlt; Freigabe einer geänderten Vorgabe erforderlich.")")
        print("K6-TABELLE-ENDE")
        XCTAssertTrue(codexOK, "Codex verfehlt die geforderten Grenzen")
        XCTAssertTrue(agyOK, "agy verfehlt die geforderten Grenzen")
        XCTAssertTrue(backgroundsOK, "Abstand zu Nebula.void unter 43")
    }
}
