// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Headroom",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "ChargeLimitCore", path: "Sources/ChargeLimitCore"),
        .executableTarget(
            name: "Headroom",
            path: "Sources/Headroom"
        ),
        .testTarget(
            name: "HeadroomTests",
            dependencies: ["Headroom", "ChargeLimitCore"],
            path: "Tests/HeadroomTests"
        )
    ]
)
