// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "OpenMedia",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "OpenMedia", targets: ["OpenMedia"]),
        .executable(name: "OpenMediaHUDGuard", targets: ["OpenMediaHUDGuard"]),
    ],
    targets: [
        .systemLibrary(name: "CNotify"),
        .target(name: "OpenMediaCore", dependencies: ["CNotify"]),
        .target(name: "PlayerBridge", linkerSettings: [.linkedFramework("ScriptingBridge")]),
        .target(name: "KeyboardBacklight"),
        .target(name: "HeadphoneBridge", linkerSettings: [.linkedFramework("IOBluetooth")]),
        .executableTarget(name: "OpenMedia", dependencies: ["OpenMediaCore", "PlayerBridge", "KeyboardBacklight", "HeadphoneBridge"]),
        .executableTarget(name: "OpenMediaHUDGuard", dependencies: ["OpenMediaCore"]),
        .testTarget(name: "OpenMediaCoreTests", dependencies: ["OpenMediaCore"]),
        .testTarget(name: "OpenMediaTests", dependencies: ["OpenMedia", "OpenMediaCore"]),
    ]
)
