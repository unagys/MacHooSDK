# MacHooSDK

A lightweight, zero-dependency Swift 6 SDK for building macOS 14+ notch, Dynamic Island, and overlay extensions with live, zero-relaunch hot-reload.

`MacHooSDK` provides strongly typed SwiftUI and Foundation contracts for both **compile-time SwiftPM modules** and **out-of-process runtime extensions** (over same-user Unix domain sockets / NDJSON IPC), plus host-multiplexed capabilities so plugins never duplicate global OS monitors or polling timers.

## Requirements

- macOS 14.0+
- Swift 6.0+ (strict concurrency enabled)
- Zero external dependencies (`Foundation`, `SwiftUI`, `CryptoKit`, and standard POSIX sockets only)

## Installation (Swift Package Manager)

```swift
dependencies: [
    .package(url: "https://github.com/unagys/MacHooSDK.git", from: "0.2.0")
]
```

Add `MacHooSDK` to your feature target and `MacHooSDKTesting` to your test target:

```swift
.target(
    name: "MyFeature",
    dependencies: [
        .product(name: "MacHooSDK", package: "MacHooSDK")
    ]
),
.testTarget(
    name: "MyFeatureTests",
    dependencies: [
        "MyFeature",
        .product(name: "MacHooSDK", package: "MacHooSDK"),
        .product(name: "MacHooSDKTesting", package: "MacHooSDK")
    ]
)
```

## Products

| Product | Type | Purpose |
| --- | --- | --- |
| `MacHooSDK` | Library | Core `MacHooPlugin` protocol, `MacHooRegistry`, 11 host-multiplexed capabilities, camera-cutout metrics, scoped storage, backup schema, `.machooext` bundle tools, and Unix socket IPC |
| `MacHooSDKTesting` | Library | `MockHostContext`, `MockHostCapabilities`, `MockClock`, `PluginTestHarness`, and 2× `MacHooSnapshotRenderer` with Dynamic Island camera-keepout checks |
| `MacHooSimulator` | Library | `MacHooNotchPreview` and `MacHooSimulatorView` SwiftUI preview surfaces for Hardware Notch and Dynamic Island |
| `machoo-dev` | CLI | Fast SwiftPM file watcher, live hot-reload orchestrator, and `.machooext` bundler (`dev`, `pack`, `validate`, `test`, `status`, `init`) |
| `machoo-sim` | CLI / App | Standalone simulator host listening on a local Unix socket so extensions can be developed and hot-reloaded without launching a full host app |

## Architecture

| Layer | Folder | Key Types |
| --- | --- | --- |
| **Plugin & Bundles** | `Sources/MacHooSDK/plugin/` | `MacHooPlugin`, `PluginManifest`, `PluginPermission`, `PluginCommand`, `PluginReloadEnvelope`, `PluginHotSwapResult`, `ExtensionBundleManifest`, `ExtensionBundleTool`, `MacHooDynamicBundleLoader` |
| **Host & Capabilities** | `Sources/MacHooSDK/host/` | `MacHooHostContext`, `MacHooRegistry`, `HostCapabilities`, `DefaultHostCapabilities`, `MacHooSignal`, `MacHooSubscription`, `SystemEventsCapability`, `NotificationBridgeCapability`, `TransferCapability`, `MediaCapability`, `WeatherCapability`, `VPNCapability`, `NetworkCapability`, `DriveCapability`, `SleepAssertionCapability`, `OverlayCapability`, `HapticsCapability` |
| **Surfaces** | `Sources/MacHooSDK/notch/` | `NotchActivity`, `NotchContent`, `NotchViewSlot`, `CameraCutoutMetrics`, `CameraCutoutLayout`, `OverlaySurfaceDescriptor`, `WidgetSurfaceDescriptor` |
| **Settings & Storage** | `Sources/MacHooSDK/settings/` | `SettingsPage`, `PluginStorage`, `PluginBackupSchema` |
| **IPC & Live Runner** | `Sources/MacHooSDK/ipc/` | `MacHooWireMessage`, `MacHooWireCodec`, `MacHooIPCServer`, `MacHooIPCClient`, `MacHooOutOfProcessRunner` |

## Live Hot-Reload (Zero Host Restart)

Implement `captureReloadState()` and `restoreReloadState(_:in:)` on your `MacHooPlugin`:

- **In-process:** `try await registry.hotSwap(pluginID: id, with: replacement)` captures ephemeral state, deactivates the previous instance, activates the replacement, restores state, and increments `reloadGeneration`.
- **Out-of-process:** Run `machoo-dev dev --package <path> --product <runner>` against a running host socket (or `swift run machoo-sim`). On every save, `machoo-dev` rebuilds only the plugin target with SwiftPM, sends `SIGUSR1` so the runner saves an atomic `0600` reload envelope and emits `reload.notice(phase: .prepare)`, and swaps in the new binary without restarting the host app.

## Security & Wire Contracts

- **Same-user IPC:** Unix domain sockets use owner-only (`0600`) permissions and `getpeereid` verification.
- **Request-bound tokens:** `NotificationRequestEvent.instanceToken` binds interactive consent actions (`notification.respond`) to a single host-issued request instance, and `MountedDriveEvent.connectionToken` binds `drive.eject` commands to a specific mount epoch so stale or replayed commands are rejected by strict hosts.
- **Signed/Hashed `.machooext` bundles:** `ExtensionBundleTool.validateBundle(at:)` enforces `extension.json` schema checks, symlink rejection, path-traversal protection, executable bit checks, and SHA-256 verification.

## Documentation

- [Architecture](docs/architecture.md)
- [Host Capabilities](docs/capabilities.md)
- [Live Hot-Reload](docs/hot_reload.md)
- [`.machooext` Bundle Format](docs/bundle_format.md)
- [Changelog](CHANGELOG.md)
- [Examples](Examples/)

## Build & Test

```bash
swift test
swift build --product machoo-dev
swift build --product machoo-sim
```

## License

`MacHooSDK` is released under the MIT License. See [LICENSE](LICENSE) for details.
