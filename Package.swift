// swift-tools-version: 6.4
import PackageDescription

let package = Package(
    name: "TaskManager",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "TaskManagerCore", targets: ["TaskManagerCore"]),
        .library(name: "TaskManagerSupport", targets: ["TaskManagerSupport"]),
        .executable(name: "TaskManager", targets: ["TaskManager"]),
        .executable(name: "TaskManagerHelper", targets: ["TaskManagerHelper"]),
        .executable(name: "tmprobe", targets: ["tmprobe"]),
    ],
    targets: [
        .target(
            name: "TaskManagerCore",
            path: "Sources/Core",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .target(
            name: "TaskManagerSupport",
            path: "Sources/Support",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "TaskManager",
            dependencies: ["TaskManagerCore", "TaskManagerSupport"],
            path: "Sources/App",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "TaskManagerHelper",
            dependencies: ["TaskManagerCore"],
            path: "Sources/Daemon",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "tmprobe",
            dependencies: ["TaskManagerCore"],
            path: "Sources/CLI",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(
            name: "CoreTests",
            dependencies: ["TaskManagerCore", "TaskManagerSupport"],
            path: "Tests/CoreTests",
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
    ]
)
