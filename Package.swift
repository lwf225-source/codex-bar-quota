// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "CodexBar",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(name: "CodexBarCore", targets: ["CodexBarCore"]),
        .executable(name: "CodexBar", targets: ["CodexBar"]),
    ],
    targets: [
        .target(
            name: "CodexBarCore",
            path: "Sources/CodexBarCore",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
            ]),
        .executableTarget(
            name: "CodexBar",
            dependencies: ["CodexBarCore"],
            path: "Sources/CodexBar",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
            ]),
        .executableTarget(
            name: "CodexBarWidget",
            dependencies: ["CodexBarCore"],
            path: "Sources/CodexBarWidget",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
            ]),
        .testTarget(
            name: "CodexBarTests",
            dependencies: ["CodexBarCore", "CodexBarWidget"],
            path: "Tests/CodexBarTests",
            swiftSettings: [
                .enableUpcomingFeature("StrictConcurrency"),
                .enableExperimentalFeature("SwiftTesting"),
            ]),
    ])
