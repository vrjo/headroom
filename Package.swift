// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Headroom",
    platforms: [.macOS(.v14)],
    targets: [
        // Das XPC-Protokoll teilen sich Programm und Daemon. Ein eigenes Ziel, weil
        // SwiftPM dieselbe Datei nicht in zwei Zielen erlaubt — und zwei Kopien einer
        // Schnittstelle laufen früher oder später auseinander.
        .target(
            name: "ChargeLimitShared",
            path: "Sources/ChargeLimitShared"
        ),
        .executableTarget(
            name: "Headroom",
            dependencies: ["ChargeLimitShared"],
            path: "Sources/Headroom"
        ),
        // Headroom Mini: nur die Watt in der Menüleiste und das Ladelimit — reines
        // AppKit, kein SwiftUI, kein Combine. Baut mit `build-mini.sh`.
        .executableTarget(
            name: "HeadroomMini",
            dependencies: ["ChargeLimitShared"],
            path: "Sources/HeadroomMini"
        ),
        // Der privilegierte Helfer. Läuft als Root, kennt nur SMC und XPC.
        .executableTarget(
            name: "HeadroomChargeDaemon",
            dependencies: ["ChargeLimitShared"],
            path: "Sources/HeadroomChargeDaemon"
        )
    ]
)
