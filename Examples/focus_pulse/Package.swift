// swift-tools-version: 6.0

import Foundation
import PackageDescription

let localSDKOverride = ProcessInfo.processInfo.environment["MACHOO_LOCAL_SDK"]?
    .trimmingCharacters(in: .whitespacesAndNewlines)

let sdkDependency: Package.Dependency
let sdkPackageName: String

if let localSDKOverride, !localSDKOverride.isEmpty {

    sdkDependency  = .package(path: localSDKOverride)
    sdkPackageName = URL(fileURLWithPath: localSDKOverride)
        .standardizedFileURL
        .lastPathComponent

} else {

    // Public reproducible pin against MacHooSDK v2.1.0 (a71cbfa8fca9f6480acd3775133ffd202366b12d).
    // Set MACHOO_LOCAL_SDK=/path/to/MacHooSDK only when intentionally testing against a local checkout.
    sdkDependency  = .package(
        url: "https://github.com/unagys/MacHooSDK.git",
        exact: "2.1.0"
    )
    sdkPackageName = "MacHooSDK"

}

let package = Package(
    name: "FocusPulse",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "FocusPulseExtension",
            type: .dynamic,
            targets: ["FocusPulseExtension"]
        ),
        .executable(
            name: "FocusPulseHarness",
            targets: ["FocusPulseHarness"]
        )
    ],
    dependencies: [
        sdkDependency
    ],
    targets: [
        .target(
            name: "FocusPulseExtension",
            dependencies: [
                .product(name: "MacHooSDK", package: sdkPackageName)
            ]
        ),
        .executableTarget(
            name: "FocusPulseHarness",
            dependencies: [
                "FocusPulseExtension",
                .product(name: "MacHooSDK", package: sdkPackageName),
                .product(name: "MacHooSDKTesting", package: sdkPackageName)
            ]
        ),
        .testTarget(
            name: "FocusPulseTests",
            dependencies: [
                "FocusPulseExtension",
                .product(name: "MacHooSDK", package: sdkPackageName),
                .product(name: "MacHooSDKTesting", package: sdkPackageName)
            ]
        )
    ]
)
