# MacHooSDK

A lightweight, zero-dependency Swift 6 SDK for building macOS 14+ notch, Dynamic Island, Shelf, Menu Bar, Launcher, Action Ring, Lock Screen, and MCP extensions with **live, zero-relaunch hot-reload** and **Ed25519 signed `.machooext` bundles**.

`MacHooSDK` runs extensions in separate processes over same-user Unix domain sockets. Edit and
reload one extension while the host stays open. Build and reload time depends on the project.

**[Build your first extension](docs/first_extension.md)** walks through a battery panel using the
public SDK, a test harness and an isolated simulator. It includes packaging and validation.

**[Develop native SwiftUI features](Tools/native/README.md)** creates a standalone Swift package
with an editable extension, Core Animation, Settings, focused tests and a local development app.
You can iterate without building a product host. This workflow runs SwiftUI locally with simulated services.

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
| `machoo` / `machoo-dev` | CLI | [Standalone projects](docs/projects.md), build, test, preview, inspection, hot reload, packaging, signing and validation |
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

## Floating media cards (wire 1.7)

Request `.mediaRead` for a display or `.mediaControl` for transport commands. Request `.mediaLyrics` and
`.audioDevice` separately for timed lyrics and output choices. Provider flags describe available controls.
An absent flag means unknown. A control still requires the corresponding host grant.

```swift
import MacHooSDK

func progress(for sample: MediaPlaybackSnapshot) -> MacHooViewNode {

    .presentation(
        style: .init(fillWidth: true, compactProgress: true),
        child: .mediaProgress(
            clockAnchorEpoch: sample.clockAnchorEpoch ?? 0,
            elapsedAtAnchor: sample.elapsed,
            duration: sample.duration,
            playbackRate: sample.playbackRate ?? 0,
            isPlaying: sample.isPlaying,
            seekActionID: sample.canSeek == true ? "seek" : nil
        )
    )

}
```

Replace the sample on a new track, session or `discontinuitySequence`. Forward the measured rate, including zero
during a stall. The host advances the timeline locally. Seek and lyric-tap actions carry `seconds` as a string.
For writes, supply `expectedTrackID` and `expectedSessionID` from the displayed sample and check the command result.
Send output IDs from `AudioDeviceSnapshot.outputDevices` to `.selectOutputDevice(id:)`.

- Wrap `.timedLyrics` with `lyricLines: 1` or `2` for an overlay, or omit the count for scrolling lyrics.
  Use `lyricSeekActionID` to enable taps. Set `liveSpectrum` on a waveform to request host-provided bands.
- Pass the current `artworkMotionReference` through to `.mediaArtwork` unchanged. Keep a static image for fallback.
  `backdropData` accepts base64 image bytes up to 64 KiB decoded. Use `dialog: .popover` or `.alert` with a
  `detail` subtree to anchor an action to its visible trigger.
- Set `fullScreenAuxiliary` explicitly to override the default Space behavior. Request `desktopBackdrop` only on
  a desktop-level card. The host controls visibility and rendering. The simulator previews static samples and actions.
- To request a floating player handoff, also declare `.surfaceOverride` and either `.floatingPopover` or
  `.pinnedMiniWidget`. After separate approval, publish the surface with
  `MacHooSurfaceHandoffPolicy(domain: "floatingMediaPlayer", preserveAuxiliaryHostSurfaces: true)`.
  If denied, publish without a handoff policy. The lock screen remains independent.

## Live Hot-Reload (Zero Host Restart)

Write declarative native UI using `MacHooUI`, implement `captureReloadState()` and
`restoreReloadState(_:in:)`, and run `machoo dev` from a [standalone project](docs/projects.md).
The watcher rebuilds the runner and affected dependencies. The host remains open during replacement.

## Signed Distribution (Ed25519 + SHA-256)

```bash
swift run machoo-dev keygen --key-id publisher-2026 --output publisher.key.json
swift run machoo-dev pack --id com.example.tool --name "Tool" --binary .build/debug/ToolRunner --output dist/Tool.machooext
swift run machoo-dev sign --bundle dist/Tool.machooext --key-file publisher.key.json
swift run machoo-dev verify-signature --bundle dist/Tool.machooext --key-id publisher-2026 --public-key <base64>
```

## Documentation

- [Build Your First Extension](docs/first_extension.md)
- [Architecture](docs/architecture.md)
- [Standalone Extension Projects](docs/projects.md)
- [Host Capabilities](docs/capabilities.md)
- [Capability Replies](docs/capability_replies.md)
- [Declarative Overlay Content](docs/overlay_content.md)
- [Focused Panel Keys](docs/focused_keys.md)
- [Simulator & Development Inspector](docs/simulator.md)
- [Live Hot-Reload](docs/hot_reload.md)
- [`.machooext` Bundle Format & Ed25519 Signing](docs/bundle_format.md)
- [Wire Compatibility](docs/wire-compatibility.md)
- [Changelog](CHANGELOG.md)
- [Examples](Examples/)

## License

`MacHooSDK` is released under the MIT License. See [LICENSE](LICENSE) for details.
