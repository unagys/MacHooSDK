# Build Your First Extension

This walkthrough builds, tests, previews headlessly in an isolated simulator, and packages a minimal out-of-process `MacHooSDK` extension. The extension observes live battery readings through a typed host service and renders a declarative `MacHooUI` panel.

## Prerequisites

- macOS 14.0+ and Swift 6.0+
- A checkout of the public SDK containing this guide

Start at the root of the SDK checkout. Keep the tools and generated project on the same SDK
revision, including when an older template points to a previous public release.

```bash
export MACHOO_LOCAL_SDK="$PWD"
swift build --product machoo
swift build --product machoo-dev
swift build --product machoo-sim
export PATH="$(swift build --show-bin-path):$PATH"
cd ..
```

## 1. Scaffold a Standalone Project

Create a new project from the `notch` template:

```bash
machoo create battery-watch --template notch
cd battery-watch
```

Because this extension reads host battery events in addition to publishing an expanded panel, add `"systemEvents"` to `manifest.requiredPermissions` in `machoo.project.json`:

```json
"requiredPermissions": ["ipc", "expandedPanel", "systemEvents"]
```

For all templates, `machoo.project.json` fields, and remote vs. `MACHOO_LOCAL_SDK` resolution, see [Standalone Extension Projects](projects.md).

## 2. Implement the Extension

Replace `Sources/BatteryWatchPlugin/battery-watch.plugin.swift` with the code below. The generated `Sources/BatteryWatchRunner/runner.entry.swift` already boots `BatteryWatchPlugin()` over `MacHooOutOfProcessRunner`.

```swift
import MacHooSDK

@MainActor
public final class BatteryWatchPlugin: MacHooPlugin {

    public let manifest = PluginManifest(
        id: "dev.machoo.ext.battery-watch",
        name: "Battery Watch",
        version: "0.1.0",
        summary: "Shows live battery charge in an expanded panel.",
        requiredPermissions: [.ipc, .systemEvents, .expandedPanel]
    )

    private var services: MacHooServices?
    private var surfaceTask: Task<Void, Never>?

    public init() {}

    public func activate(in context: any MacHooHostContext) async throws {

        if services != nil { await deactivate() }
        let services = MacHooServices(context: context, permissions: manifest.requiredPermissions)
        self.services = services

        var batterySub: MacHooSubscription?
        let refresh: @MainActor () -> Void = { [weak self, weak services] in

            guard let self, let services else { return }
            let allowed = (try? services.require(.systemEvents)) != nil
                && (try? services.require(.expandedPanel)) != nil
            if allowed, batterySub != nil { return }
            batterySub?.disconnect()
            batterySub = nil
            guard allowed else {

                self.updateSurface {

                    try? await services.surfaces.dismissSurface(id: "battery", kind: .expandedPanel)

                }
                return

            }
            batterySub = services.power.battery.observe { [weak self, weak services] sample in

                guard let self, let services, let sample else { return }
                let card = MacHooGlassCard {

                    MacHooText("\(sample.percentage)%", style: .headline)
                    MacHooProgress(
                        Double(sample.percentage) / 100,
                        label: sample.isCharging ? "Charging" : "On Battery"
                    )

                }
                self.updateSurface {

                    try? await services.show(.expandedPanel, id: "battery", title: "Battery", node: card)

                }

            }

        }
        services.permission(.expandedPanel).changes.connect { _ in refresh() }
        services.permission(.systemEvents).observe { _ in refresh() }

    }

    public func deactivate() async {

        surfaceTask?.cancel()
        surfaceTask = nil
        let active = services
        services = nil
        active?.lifetime.disconnect()
        try? await active?.surfaces.dismissSurface(id: "battery", kind: .expandedPanel)

    }

    private func updateSurface(_ work: @escaping @MainActor () async -> Void) {

        surfaceTask?.cancel()
        surfaceTask = Task { @MainActor in

            guard !Task.isCancelled else { return }
            await work()

        }

    }

}
```

The example observes both the battery source and the destination panel permissions. Losing
either disconnects the battery listener and dismisses the panel. Restoring both replays the
current reading. An older host may report `.unknown` and still authorize each request.
See [Typed System & Workspace Services](system_services.md) and [Host Capabilities](capabilities.md).

The host publishes readings and renders the card below the camera. No polling timer is needed.
Deactivation cancels pending updates, disconnects the service lifetime and dismisses the panel.

## 3. Test Through Public API

Replace `Tests/BatteryWatchPluginTests/battery-watch.tests.swift` with a Swift Testing regression using `PluginTestHarness`:

```swift
import BatteryWatchPlugin
import MacHooSDK
import MacHooSDKTesting
import Testing

@Suite("Battery Watch")
@MainActor
struct BatteryWatchTests {

    @Test("Respects grant, updates panel on battery events, and cleans up on teardown")
    func grantUpdateAndTeardown() async throws {

        let harness = PluginTestHarness()
        harness.capabilities.simulatePermissions([.ipc, .expandedPanel])
        try await harness.load(BatteryWatchPlugin())

        harness.capabilities.simulateBattery(.init(percentage: 42, isCharging: false))
        #expect(harness.capabilities.system.onBatteryChanged.listenerCount == 0)
        #expect(harness.capabilities.publishedSurfaces.isEmpty)

        harness.capabilities.simulatePermissions([.ipc, .systemEvents, .expandedPanel])
        harness.capabilities.simulateBattery(.init(percentage: 64, isCharging: true))
        let deadline = ContinuousClock.now + .seconds(2)
        while harness.capabilities.publishedSurfaces.isEmpty && ContinuousClock.now < deadline {

            try await Task.sleep(for: .milliseconds(5))

        }
        let surface = try #require(harness.capabilities.publishedSurfaces.first { $0.surfaceID == "battery" })
        try surface.validate()

        await harness.tearDown()
        #expect(harness.capabilities.publishedSurfaces.isEmpty)
        #expect(harness.capabilities.system.onBatteryChanged.listenerCount == 0)

    }

}
```

Run the test target:

```bash
machoo test
```

See [`Tests/MacHooSDKTests/first_extension.tests.swift`](../Tests/MacHooSDKTests/first_extension.tests.swift) for the SDK's full regression covering revocation, re-grant, `.unknown` older-host compatibility, and `.expandedPanel` denial.

## 4. Preview and Inspect Headlessly

Static inspection reads project metadata. The preview commands use an isolated simulator socket.

```bash
# Inspect project metadata, permissions, and bundle status without launching UI
machoo inspect --static --json

# Build and verify isolated simulator startup + deterministic battery scenario headlessly
machoo preview --self-check --scenario battery

# Run the extension and headless simulator together (stop cleanly with Ctrl-C or SIGTERM)
machoo preview --headless --scenario battery
```

If `machoo-sim` is not next to `machoo` or on `PATH`, pass `--sim-bin /path/to/machoo-sim` or export `MACHOO_SIM_BIN`. For the interactive simulator window, the opt-in Development Inspector, all 21 deterministic scenarios, and live hot-reload against a running host, see [Simulator & Development Inspector](simulator.md) and [Live Hot-Reload](hot_reload.md).

## 5. Package and Validate

Build, pack, and SHA-256-verify the `.machooext` bundle:

```bash
machoo pack
machoo validate
```

This creates `dist/BatteryWatch.machooext` with `extension.json`, `bin/BatteryWatchRunner`, `LICENSE.txt`, and `README.md`. For Ed25519 signing, signature verification, and `--persistent-data`, see [`.machooext` Bundle Format & Ed25519 Signing](bundle_format.md).

## 6. Troubleshooting

| Symptom | Cause & Fix |
| --- | --- |
| `Missing simulator binary` on `preview` / `simulate` | Build `machoo-sim` alongside `machoo`, or set `MACHOO_SIM_BIN` / `--sim-bin <path>`. |
| Remote fetch fails offline or `--no-build` cannot find the binary | Export `MACHOO_LOCAL_SDK=/path/to/MacHooSDK` for local checkouts, and keep `MACHOO_BUILD_SYSTEM`, `MACHOO_BUILD_DIR`, and `MACHOO_BUILD_JOBS` consistent across `build`, `test`, `preview`, and `pack`. |
| Battery readings do not arrive or `services.show` does not publish | Confirm `.systemEvents` and `.expandedPanel` are declared in both `PluginManifest.requiredPermissions` and `machoo.project.json`, and granted by the host (`machoo-sim` auto-grants local fixture permissions; production hosts are default-deny). |
| `machoo pack` refuses to overwrite the bundle directory | `pack` protects edited, signed, or non-matching directories. Remove stray files or pass a new `--output <path>.machooext`. |
| `machoo validate` fails before packing or after source edits | Pass `machoo validate --project-only` before packing, or re-run `machoo pack` after updating the manifest or source. |
| Permission status stays `.unknown` on an older host | Older hosts that do not negotiate `permissionsChanged` report `.unknown` instead of `.granted`. Accept `.granted || .unknown` and let the host authorize requests on receipt; see [Wire Compatibility](wire-compatibility.md). |

## Related Documentation

- [Architecture](architecture.md)
- [Standalone Extension Projects](projects.md)
- [Typed System & Workspace Services](system_services.md)
- [Host Capabilities](capabilities.md)
- [Capability Replies](capability_replies.md)
- [Declarative Overlay Content](overlay_content.md)
- [Focused Panel Keys](focused_keys.md)
- [Simulator & Development Inspector](simulator.md)
- [Live Hot-Reload](hot_reload.md)
- [`.machooext` Bundle Format & Ed25519 Signing](bundle_format.md)
- [Persisted Extension Storage](persistence.md) and [Environment Storage Opening & Legacy Import](storage_import.md)
- [Automatic Native Settings Forms](settings_forms.md)
- [Wire Protocol](wire-protocol.md) and [Wire Compatibility](wire-compatibility.md)
