// swift-tools-version: 6.0
import Foundation
import PackageDescription

let sdk = ProcessInfo.processInfo.environment["MACHOO_LOCAL_SDK"] ?? "../../.."
let package = Package(
    name: "ReloadProbe", platforms: [.macOS(.v14)],
    dependencies: [.package(name: "MacHooSDK", path: sdk)],
    targets: [
        .target(name: "Shared"),
        .executableTarget(
            name: "ReloadProbe", dependencies: ["Shared", .product(name: "MacHooSDK", package: "MacHooSDK")]
        )
    ]
)
