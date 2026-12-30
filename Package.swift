// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "MacHooSDK",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MacHooSDK", targets: ["MacHooSDK"]),
        .library(name: "MacHooSDKTesting", targets: ["MacHooSDKTesting"]),
        .library(name: "MacHooSimulator", targets: ["MacHooSimulator"]),
        .executable(name: "machoo-dev", targets: ["MacHooCLI"]),
        .executable(name: "machoo-sim", targets: ["MacHooSimulatorApp"])
    ],
    targets: [
        .target(name: "MacHooSDK"),
        .target(name: "MacHooSDKTesting", dependencies: ["MacHooSDK"]),
        .target(name: "MacHooSimulator", dependencies: ["MacHooSDK"]),
        .executableTarget(name: "MacHooCLI", dependencies: ["MacHooSDK"]),
        .executableTarget(name: "MacHooSimulatorApp", dependencies: ["MacHooSDK", "MacHooSimulator"]),
        .target(
            name: "PomodoroPlugin",
            dependencies: ["MacHooSDK"],
            path: "Examples/pomodoro_plugin"
        ),
        .target(
            name: "HelloActivityPlugin",
            dependencies: ["MacHooSDK"],
            path: "Examples/hello_activity",
            exclude: ["README.md"]
        ),
        .testTarget(
            name: "MacHooSDKTests",
            dependencies: ["MacHooSDK", "MacHooSDKTesting", "MacHooSimulator", "PomodoroPlugin", "HelloActivityPlugin"]
        )
    ]
)
