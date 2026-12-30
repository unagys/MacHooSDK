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
        .executable(name: "machoo-dev", targets: ["MacHooCLI"])
    ],
    targets: [
        .target(name: "MacHooSDK"),
        .target(name: "MacHooSDKTesting", dependencies: ["MacHooSDK"]),
        .target(name: "MacHooSimulator", dependencies: ["MacHooSDK"]),
        .executableTarget(name: "MacHooCLI", dependencies: ["MacHooSDK"]),
        .target(
            name: "PomodoroPlugin",
            dependencies: ["MacHooSDK"],
            path: "Examples/pomodoro_plugin"
        ),
        .testTarget(
            name: "MacHooSDKTests",
            dependencies: ["MacHooSDK", "MacHooSDKTesting", "MacHooSimulator", "PomodoroPlugin"]
        )
    ]
)
