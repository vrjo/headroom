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
        .target(name: "ControlShared"),
        .executableTarget(name: "HeadroomControlDaemon", dependencies: ["ControlShared"]),
        .executableTarget(
            name: "Headroom",
            dependencies: ["ChargeLimitShared", "ControlShared"],
            path: "Sources/Headroom"
        ),
        // Der privilegierte Helfer. Läuft als Root, kennt nur SMC und XPC.
        .executableTarget(
            name: "HeadroomChargeDaemon",
            dependencies: ["ChargeLimitShared"],
            path: "Sources/HeadroomChargeDaemon"
        ),
        .testTarget(
            name: "HeadroomTests",
            dependencies: ["Headroom", "ChargeLimitShared", "ControlShared", "HeadroomControlDaemon"],
            path: "Tests/HeadroomTests"
        )
    ]
)
