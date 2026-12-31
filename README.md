# MacHooSDK

A lightweight, zero-dependency Swift 6 SDK for building macOS 14+ notch, Dynamic Island, Shelf, Menu Bar, Launcher, Action Ring, Lock Screen, and MCP extensions with **live, zero-relaunch hot-reload** and **Ed25519 signed `.machooext` bundles**.

`MacHooSDK` keeps extensions out-of-process over same-user Unix domain sockets (`AF_UNIX`, `0600`, `getpeereid` verified) so plugins can hot-reload in ~1–2 seconds while the host app stays open, cannot crash the host process, and never share memory with host internals.

## Requirements

- macOS 14.0+
- Swift 6.0+ (strict concurrency enabled)
- Zero external dependencies (`Foundation`, `SwiftUI`, `CryptoKit`, and POSIX sockets only)

## Installation (Swift Package Manager)

```swift
dependencies: [
    .package(url: "https://github.com/unagys/MacHooSDK.git", from: "2.0.0")
]
```

## Products

| Product | Type | Purpose |
| --- | --- | --- |
| `MacHooUI` | Library | Modular declarative native UI AST (`MacHooViewNode`), semantic design tokens (`MacHooColorToken`, `MacHooTransitionHint`, `MacHooFloatingSurfacePolicy`, `MacHooSurfaceHandoffPolicy`), localization (`MacHooLocalizedText`), zero-IPC `.liveTimer`/`.timedLyrics`, atomic keyed `MacHooNodePatch`, and generic `MacHooTemplates` |
| `MacHooSDK` | Library | Re-exports `MacHooUI` plus `MacHooPlugin`, declarative `@MacHooSetting` / `MacHooDeclarativePlugin`, 13 host surfaces, Media v2 confirmed readback, 28+ default-deny capabilities (Keychain Secrets, OAuth2 PKCE, Global Hotkeys, Window Control, File Dialog, Devices, On-Device AI, Extension Intents), on-demand hibernation, Seatbelt SBPL compiler, telemetry watchdog, Ed25519 signing + signed CRL, and Unix socket IPC |
| `MacHooSDKTesting` | Library | `MockHostContext`, `MockHostCapabilities`, `MockClock`, `PluginTestHarness`, and 2× `MacHooSnapshotRenderer` with CI `assertCameraKeepoutClearance` |
| `MacHooSimulator` | Library | `MacHooNotchPreview` and `MacHooSimulatorView` v2 for Hardware Notch, Dynamic Island, and Notchless with interactive event simulation and camera-keepout collision detection |
| `machoo-dev` | CLI | Live hot-reload watcher, bundler, Ed25519 keygen/signer/verifier, doctor, local installer, logs, and templates (`dev`, `doctor`, `install`, `uninstall`, `logs`, `pack`, `validate`, `keygen`, `sign`, `verify-signature`, `test`, `status`, `init --template`) |
| `machoo-sim` | CLI / App | Standalone simulator host listening on a local Unix socket for host-free plugin development |
| `sdks/python` & `sdks/typescript` | Polyglot Thin Clients | Zero-dependency Python 3 and Node/Bun/TypeScript thin clients speaking `schemas/wire-protocol-v2.schema.json` over same-user `AF_UNIX` NDJSON |

## 13 Supported Extension Surfaces

1. **Live Activities & Dynamic Island** (`compact`, `banner`, `expanded`, camera-cutout safe)
2. **Expanded Notch Panels** (`MacHooSurfaceKind.expandedPanel` with `MacHooUI` live hot-reload)
3. **Shelf Widgets & File Drop Zones** (`MacHooSurfaceKind.shelfWidget` + `MacHooDropZone` + scoped `dropToken` leases)
4. **Menu Bar Extras & Popovers** (`MacHooSurfaceKind.menuBarExtra`)
5. **Lock Screen Widgets** (`MacHooSurfaceKind.lockScreenWidget`)
6. **Dynamic Settings Forms** (`MacHooSurfaceKind.settingsForm` rendered live inside host Preferences)
7. **Floating Popovers & Interactive Cards** (`MacHooSurfaceKind.floatingPopover` + `MacHooFloatingSurfacePolicy` + `MacHooSurfaceHandoffPolicy`)
8. **HUD Toasts** (`MacHooSurfaceKind.hudToast` for transient system-style feedback pills)
9. **Compact Notch Wings** (`MacHooSurfaceKind.compactWing` flanking the camera cutout)
10. **Command Center Tiles** (`MacHooSurfaceKind.commandCenterTile` interactive grid controls)
11. **Pinned Mini Widgets** (`MacHooSurfaceKind.pinnedMiniWidget` always-on-top mini desktop cards)
12. **Launcher Live Search, Action Ring & Notch Drop Actions** (`LauncherItemContribution`, `LauncherQueryEvent`, `ActionRingItemContribution`, `NotchDropActionContribution`)
13. **MCP Tools, Extension Intents & Deep-Link URL Routes** (`MCPToolContribution`, `ExtensionIntentContribution`, `URLRouteEvent`)

## Live Hot-Reload (Zero Host Restart)

Write declarative native UI using `MacHooUI` (`MacHooGlassCard`, `MacHooCameraRow`, `MacHooVStack`, `MacHooSparkline`, `MacHooGauge`, `MacHooButton`, `MacHooToggle`, `MacHooSlider`, `MacHooPicker`, `MacHooTextField`, `MacHooDropZone`), implement `captureReloadState()` / `restoreReloadState(_:in:)`, and run `machoo-dev dev`. Every save compiles only your plugin target (~1–2s), hands off state via `SIGUSR1`, and updates the live host surfaces without restarting the host app.

## Signed Distribution (Ed25519 + SHA-256)

```bash
swift run machoo-dev keygen --key-id publisher-2026 --output publisher.key.json
swift run machoo-dev pack --id com.example.tool --name "Tool" --binary .build/debug/ToolRunner --output dist/Tool.machooext
swift run machoo-dev sign --bundle dist/Tool.machooext --key-file publisher.key.json
swift run machoo-dev verify-signature --bundle dist/Tool.machooext --key-id publisher-2026 --public-key <base64>
```

## Documentation

- [Architecture](docs/architecture.md)
- [Host Capabilities](docs/capabilities.md)
- [Live Hot-Reload](docs/hot_reload.md)
- [`.machooext` Bundle Format & Ed25519 Signing](docs/bundle_format.md)
- [Changelog](CHANGELOG.md)
- [Examples](Examples/)

## License

`MacHooSDK` is released under the MIT License. See [LICENSE](LICENSE) for details.
