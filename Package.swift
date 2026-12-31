// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "MacHooSDK",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "MacHooUI", targets: ["MacHooUI"]),
        .library(name: "MacHooSDK", targets: ["MacHooSDK"]),
        .library(name: "MacHooSDKTesting", targets: ["MacHooSDKTesting"]),
        .library(name: "MacHooSimulator", targets: ["MacHooSimulator"]),
        .executable(name: "machoo", targets: ["MacHooCLI"]),
        .executable(name: "machoo-dev", targets: ["MacHooCLI"]),
        .executable(name: "machoo-sim", targets: ["MacHooSimulatorApp"])
    ],
    targets: [
        .target(name: "MacHooUI"),
        .target(name: "MacHooSDK", dependencies: ["MacHooUI"]),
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
            dependencies: ["MacHooUI", "MacHooSDK", "MacHooSDKTesting", "MacHooSimulator", "PomodoroPlugin", "HelloActivityPlugin"]
        ),
        .testTarget(
            name: "MacHooProjectIntegrationTests",
            dependencies: ["MacHooSDK", "MacHooSDKTesting"],
            path: "Tests/Integration"
        )
    ]
)
