// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Headroom",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ChargeLimitCore", path: "Sources/ChargeLimitCore"),
        .executableTarget(
            name: "HeadroomLimitHelper",
            dependencies: ["ChargeLimitCore"],
            path: "Sources/HeadroomLimitHelper",
            linkerSettings: [.linkedLibrary("bsm")]
        ),
        .executableTarget(
            name: "Headroom",
            dependencies: ["ChargeLimitCore"],
            path: "Sources/Headroom"
        ),
        .testTarget(
            name: "HeadroomTests",
            dependencies: ["Headroom", "ChargeLimitCore", "HeadroomLimitHelper"],
            path: "Tests/HeadroomTests"
        )
    ]
)
