# MacHooSDK

A lightweight, zero-dependency Swift 6 SDK for building notch, Dynamic Island, and overlay plugins on macOS 14+ with live, zero-relaunch hot-reload.

`MacHooSDK` provides strongly typed SwiftUI and Foundation contracts for both **compile-time SwiftPM plugins** and **out-of-process runtime plugins** (over local Unix domain sockets / NDJSON IPC), plus host-multiplexed capabilities so plugins never duplicate global OS monitors.

## Requirements

- macOS 14.0+
- Swift 6.2+ (strict concurrency enabled)
- Zero external dependencies (`Foundation`, `SwiftUI`, and standard POSIX sockets only)

## Products

| Product | Purpose |
| --- | --- |
| `MacHooSDK` | Core plugin protocol, host registry, typed capabilities, camera-cutout metrics, scoped storage, backup schema, and Unix socket IPC transport |
| `MacHooSDKTesting` | `MockHostContext`, `MockHostCapabilities`, `MockClock`, `PluginTestHarness`, and 2× `MacHooSnapshotRenderer` with camera-keepout checks |
| `MacHooSimulator` | `MacHooNotchPreview` SwiftUI preview wrapper for Hardware Notch and Dynamic Island `#Preview` canvases |
| `machoo-dev` | Fast SwiftPM file watcher & live hot-reload orchestrator (`dev`, `status`, `init`) |

## Architecture

| Layer | Folder | Key Types |
| --- | --- | --- |
| **Plugin** | `Sources/MacHooSDK/plugin/` | `MacHooPlugin`, `PluginManifest`, `PluginPermission`, `PluginCommand`, `PluginReloadEnvelope`, `PluginHotSwapResult`, `PluginReloadStateStore` |
| **Host & Capabilities** | `Sources/MacHooSDK/host/` | `MacHooHostContext`, `MacHooRegistry`, `HostCapabilities`, `DefaultHostCapabilities`, `MacHooSignal`, `MacHooSubscription`, `SystemEventsCapability`, `NotificationBridgeCapability`, `TransferCapability`, `MediaCapability`, `WeatherCapability`, `HapticsCapability` |
| **Surfaces** | `Sources/MacHooSDK/notch/` | `NotchActivity`, `NotchContent`, `NotchViewSlot`, `CameraCutoutMetrics`, `CameraCutoutLayout`, `OverlaySurfaceDescriptor`, `WidgetSurfaceDescriptor` |
| **Settings** | `Sources/MacHooSDK/settings/` | `SettingsPage`, `PluginStorage`, `PluginBackupSchema` |
| **IPC & Live Runner** | `Sources/MacHooSDK/ipc/` | `MacHooWireMessage`, `MacHooWireCodec`, `MacHooUnixSocketServer` (`MacHooIPCServer`), `MacHooIPCClient`, `MacHooOutOfProcessRunner` |

## Live Hot-Reload (Zero Host Restart)

Implement `captureReloadState()` and `restoreReloadState(_:in:)` on your `MacHooPlugin`.

- **In-process:** `try await registry.hotSwap(pluginID: id, with: replacement)` captures ephemeral state, deactivates the old instance, activates the replacement, restores state, and increments `reloadGeneration`.
- **Out-of-process:** Run `machoo-dev dev --package <path> --product <runner>` against a running host socket. On every save, `machoo-dev` rebuilds only the plugin target with SwiftPM, sends a reload prepare notice so the host holds visuals without flicker, transfers the atomic state envelope, and swaps in the new binary without restarting the host app.

## Running Tests

```bash
swift test
swift build --product machoo-dev
```

## License

`MacHooSDK` is released under the MIT License. See [LICENSE](LICENSE) for details.
