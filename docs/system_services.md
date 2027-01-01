# Typed System & Workspace Services

`MacHooServices` exposes declaration- and lifetime-scoped facades over existing host capabilities without shadowing any `HostCapabilities` dynamic-member property (such as `services.system`, `services.devices`, `services.clipboard`, `services.network`, `services.vpn`, or `services.drives`).

The manifest lists requested permissions in `services.permissions`. Use `services.status(for:)` for the current decision.
Hosts that negotiate `permissionsChanged` report the effective grants before activation. Older hosts leave
the status `.unknown` and authorize each request on receipt. An unavailable provider may still reject a granted command.

## Handling permission changes

```swift
services.permission(.systemEvents).observe { status in
    guard status == .granted || status == .unknown else { return }
    services.power.battery.observe { sample in
        guard let sample else { return }
        try? services.show("\(sample.percentage)%", id: "power")
    }
}
```

The outer observer spans the activation. Revoking the grant disconnects the inner subscription, cancels
pending waits and debounce work, and clears cached readings. A new grant creates a new service lifetime.
Obtain the state again inside the callback. An old state cannot read a later lifetime's data.
Other service subscriptions remain active. Permission-aware commands distinguish `.denied`, `.undeclared`,
and `.inactive`. A player-specific handoff can be checked with `services.permitsPlayerHandoff`. It only covers
the floating player on a floating popover or pinned widget that preserves auxiliary host surfaces.

Low-level listeners retain their registration across a permission change. Revocation clears a populated
playback, lyrics, weather, VPN, or sleep assertion snapshot with `nil`, and clears a nonempty device or
calendar list with `[]`. Repeating the same denial does not send another clear. For nonoptional readings
such as the battery, observe the permission status to hide the last reading. The SDK never substitutes a
fictitious reading.
Rebuild older clients against this SDK to receive these callbacks. Clients already shipped with an older
implementation keep that implementation until they are updated.

A revocation ends the affected service subscriptions before permission callbacks run, even when a callback
immediately regrants access. Subscribe again after a new grant. If a callback publishes a newer snapshot,
remaining consumers receive the newer value without a stale delivery after it. Ordinary event streams
retain nested event ordering.

Use `MockHostCapabilities.simulatePermissions(_:)` in tests. A local `MacHooIPCServer` can provide
`resolvePermissions` for the initial decision and call `setGrantedPermissions(_:for:)` for later changes.
The local server leaves decisions unknown when no provider is configured.

## Service Map

| Accessor on `MacHooServices` | Type | Required Declaration | Capabilities Covered |
| --- | --- | --- | --- |
| `services.power` | `MacHooPower` | `.systemEvents`, `.sleepAssertion` | Battery (`below`, `atOrAbove`, charging, Low Power Mode), Caps Lock, screen lock, display sleep, stay-awake assertions (`sleepAssertion`, `preventSleep`, `allowSleep`) |
| `services.stats` | `MacHooSystemStats` | `.systemStats` | CPU percent, memory usage ratio, `MacHooThermalState`, threshold crossings |
| `services.accessories` | `MacHooDevices` | `.devices` | Connected/disconnected accessory diffs, `kind`/`id`/predicate filters, per-device `batteryBelow` |
| `services.connectivity` | `MacHooNetwork` | `.network` | Online/offline crossings, interface kind, internet reachability, expensive path |
| `services.vpnConnection` | `MacHooVPN` | `.vpn` | Tunnel connected/disconnected/dropped crossings, `connectedDuration(at:)`, `refresh()` |
| `services.volumes` | `MacHooDrives` | `.drives` | Mount/eject/failure/unexpected-unmount streams and mount-epoch `eject(_:)` |
| `services.workspace.activeApp` / `services.frontmostApp` | `MacHooActiveApp` | `.activeApp` | Frontmost activation transitions (`ActiveAppTransition`), `entered(bundleID:)`, `left(bundleID:)`, full-screen toggles |
| `services.workspace.clipboard` / `services.pasteboard` | `MacHooClipboard` | `.clipboard` | Non-concealed updates, `textChanges`, redacted `ClipboardMetadata`, bounded `copy(_:)` (`<= 64 KiB`) |
| `services.workspace.focus` / `services.focusMode` | `MacHooFocus` | `.focus` | Focus activation/deactivation crossings and name filters |
| `services.workspace.weather` / `services.weatherConditions` | `MacHooWeather` | `.weather` | Cached conditions, [optional forecasts](weather.md), Celsius/Fahrenheit, temperature threshold crossings |
| `services.workspace.calendar` / `services.schedule` | `MacHooCalendar` | `.calendar` | Upcoming/ongoing queries, lookahead window, validated `nextMeeting(at:)`, `nextEventChanged` |
| `services.workspace` | `MacHooWorkspace` | Per action (`.openURL`, `.windowControl`, `.runShortcuts`, `.haptics`, `.audioCue`, `.notifications`, `.transfer`) | `openURL`, `openApplication`, `activeWindowFrame`, `snapWindow`, `runShortcut`, `playHaptic`, `playSoundCue`, `postNotification`, `revealFile` |

The convenience states `services.battery` and `services.connectedDevices` enforce the same permissions
as `services.power.battery` and `services.accessories.all`.

The provider reports active charging and adapter connection independently. A full battery or an
optimized charging pause can have `isPlugged == true` and `isCharging == false`. Use
`services.power.pluggedChanged` for cable transitions and `chargingChanged` for charging transitions.
An older host may omit the adapter state. In that case `isPlugged` stays nil and
`below(_:onlyWhileDischarging:)` falls back to the older charging flag. When available,
`chargeFraction` preserves the unrounded reading and `timeRemainingSeconds` estimates time on battery.
Neither field starts a second power observer.

`services.power.sleepAssertion` exposes the session's stay-awake lease as `MacHooState<SleepAssertionState?>`.
Out-of-process extensions declaring `.sleepAssertion` opt into `sleepAssertionChanged` using the optional
`sleepAssertionEvents` handshake flag. The SDK keeps the new name out of older servers' closed event lists.
After a live grant, hosts that push authoritative lease updates (including host-assigned `expiresAt`
and `null` on release or expiration) drive `sleepAssertion.changes` directly without synthetic client-side
emissions. Older hosts that only reply with `ack` keep updating `activeSleepAssertion` / `sleepAssertion.current`
after `preventSleep` and `allowSleep` without emitting synthetic provider signals.

Use `withSleepAssertion(id:reason:operation:)` for scoped work. The SDK awaits cleanup even when the
operation throws a cancellation error. In the standard runner an older scope cannot release a replacement
acquired under the same ID. A custom provider that does not implement event delivery should use distinct
IDs for overlapping operations. After revocation, subscribe again when the permission is granted.
The typed API trims the ID and reason. For low-level requests to a host providing snapshots, send a nonempty
ID without surrounding whitespace, line breaks or NUL, and a nonblank reason, each at most 128 characters.

## Subscription lifetime

- **Lazy subscriptions:** Constructing facades or chained projections attaches zero listeners to host signals until `.connect`, `.once`, `.connectAsync`, `.wait`, or `.observe` is called.
- **Shared upstream relays:** Multiple derived streams over the same capability share a single registration via `lifetime.shared(_:)` and detach automatically when the last token disconnects or `lifetime.disconnect()` runs.
- **Raw signal tokens unchanged:** Subscribing directly to `services.system.onBatteryChanged.connect(...)` preserves its independent token lifetime.
- Inactive, denied and undeclared services return `nil` or `[]`. Connecting adds no listeners and `wait()` fails with `MacHooEventError.inactive`.

## Examples

### Battery Threshold, Power Assertions, and System Stats

```swift
import Foundation
import MacHooSDK

@MainActor
func configurePowerMonitor(services: MacHooServices) {

    services.power.battery.below(20, onlyWhileDischarging: true).connect { snapshot in
        _ = snapshot.percentage
    }

    services.stats.cpuAbove(85).connect { sample in
        _ = sample.parsedThermalState.isElevated
    }

    services.power.screenLocked.changes.compactMap { $0 }.connect { locked in
        _ = locked
    }

}

@MainActor
func runExportWhileAwake(services: MacHooServices) async throws {

    let expiry = Date(timeIntervalSinceNow: 600)
    try await services.power.withSleepAssertion(
        id: "export-job",
        mode: .display,
        reason: "Exporting project archive",
        expiresAt: expiry
    ) {
        try await services.workspace.postNotification(
            LocalNotificationRequest(id: "export-done", title: "Export Complete")
        )
    }

}
```

### Accessories, Connectivity, VPN, and External Drives

```swift
import Foundation
import MacHooSDK

@MainActor
func configureHardwareWatchers(services: MacHooServices) {

    services.accessories.connected(kinds: ["headphones", "speaker"]).connect { device in
        _ = device.name
    }

    services.accessories.disconnected.connect { device in
        _ = device.isConnected
    }

    services.accessories.batteryBelow(15).connect { device in
        _ = device.batteryPercentage
    }

    services.connectivity.becameOffline.connect { snapshot in
        _ = snapshot.interfaceKind
    }

    services.vpnConnection.dropped.connect { vpn in
        _ = vpn.name
    }

    services.volumes.mounted.connectAsync { drive in
        guard drive.isRemovable else { return }
        _ = drive.connectionToken
    }

}
```

### Active App Transitions, Redacted Clipboard, Focus, Weather, and Calendar

```swift
import Foundation
import MacHooSDK

@MainActor
func configureWorkspaceAutomation(services: MacHooServices) {

    services.workspace.activeApp.transitions.connect { transition in
        _ = transition.previous?.bundleID
        _ = transition.current.bundleID
    }

    services.workspace.clipboard.metadataUpdates.connect { metadata in
        // Safe for diagnostics: metadata.description never includes copied text.
        _ = metadata.description
    }

    services.workspace.focus.activated(named: "Work").connect { focus in
        _ = focus.symbolName
    }

    services.workspace.weather.temperatureBelow(4).connect { weather in
        _ = weather.temperatureCelsius
    }

    if let meeting = services.workspace.calendar.nextMeeting() {
        _ = meeting.url
    }

}
```

## Notes & Limitations

- **Devices transport metadata:** `ConnectedDeviceSnapshot` exposes host-reported `kind`, `id`, `name`, `batteryPercentage`, `isCharging`, and `isConnected` without a transport enum (Bluetooth vs. USB vs. Thunderbolt). Filter by real `kind` or predicate rather than assuming transport.
- **Active app semantics:** `MacHooActiveApp` reflects frontmost application activations reported by the host, not background process launches or terminations. `windowTitle` may be `nil` when redacted or unavailable.
- **Redacted fields:** `ClipboardEntrySnapshot.sourceBundleID`, `ActiveAppSnapshot.windowTitle`, `NetworkStatusSnapshot.networkName`, `VPNSnapshot.serverAddress`, and `MountedDriveEvent.totalBytes` / `availableBytes` are optional and preserved as `nil` when omitted by the host.
- **Drives state:** `DriveCapability` is event-only and does not expose pre-existing mounted volumes. Always pass a live `MountedDriveEvent` (with its mount-epoch `connectionToken`) to `volumes.eject(_:)` when targeting strict hosts.
- **Read-only providers:** Focus, Network, System Stats, Weather, and Calendar are observation-only capabilities. VPN supports `refresh()` only (no connect/disconnect command).
- The `.weather` permission includes the configured location. It never enables outbound networking.
