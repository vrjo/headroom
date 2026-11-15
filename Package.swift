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
            dependencies: ["ChargeLimitShared", "ProcessCore"],
            path: "Sources/Headroom"
        ),
        // Der privilegierte Helfer. Läuft als Root, kennt nur SMC und XPC.
        .executableTarget(
            name: "HeadroomChargeDaemon",
            dependencies: ["ChargeLimitShared"],
            path: "Sources/HeadroomChargeDaemon"
        ),
        // Reine Mess-Funktionen für die leichte Agenten-App. Kennt weder AppKit noch
        // SwiftUI; „Headroom“ und „Headroom Agents“ hängen daran.
        .target(
            name: "ProcessCore",
            path: "Sources/ProcessCore"
        ),
        // Headroom Agents: reine AppKit-Menüleisten-App, bewusst ohne SwiftUI.
        .executableTarget(
            name: "HeadroomAgents",
            dependencies: ["ProcessCore"],
            path: "Sources/HeadroomAgents"
        ),
        .testTarget(
            name: "ProcessCoreTests",
            dependencies: ["ProcessCore"],
            path: "Tests/ProcessCoreTests"
        ),
        .testTarget(
            name: "HeadroomTests",
            dependencies: ["Headroom", "ChargeLimitShared", "ProcessCore"],
            path: "Tests/HeadroomTests",
            exclude: ["Fixtures"]
        )
    ]
)
