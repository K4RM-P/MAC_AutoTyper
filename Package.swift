// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "HumanTyper",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "HumanTyper", targets: ["HumanTyper"]),
        .library(name: "HumanTyperEngine", targets: ["HumanTyperEngine"]),
    ],
    targets: [
        // Pure logic: no AppKit. Optimised even in debug so the 100k-character performance test is meaningful.
        .target(
            name: "HumanTyperEngine",
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]
        ),
        .executableTarget(name: "HumanTyper", dependencies: ["HumanTyperEngine"]),
        .testTarget(
            name: "HumanTyperEngineTests",
            dependencies: ["HumanTyperEngine"],
            resources: [.copy("Resources")]
        ),
    ]
)
