// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "SettingsRestart",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(name: "MacHooSDK", path: "../..")
    ],
    targets: [
        .executableTarget(
            name: "SettingsRestart",
            dependencies: [
                .product(name: "MacHooSDK", package: "MacHooSDK")
            ]
        )
    ]
)
