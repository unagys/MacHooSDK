# MacHoo Simulator & Development Inspector

`machoo-sim` (`MacHooSimulator` + `MacHooSimulatorApp`) provides a standalone native macOS simulator for developing and verifying out-of-process `MacHooSDK` extensions over a real same-user `AF_UNIX` socket (`MacHooIPCServer`) without requiring a separate host app.

## Launching `machoo-sim`

```bash
swift run machoo-sim [options]
```

| Flag | Description |
| --- | --- |
| `--socket <path>` / `--socket=<path>` | Bind the local Unix domain socket at a custom temporary path instead of the default socket URL. |
| `--inspect` | Open the opt-in Development Inspector immediately at launch. |
| `--scenario <id>` / `--scenario=<id>` | Deliver a deterministic named IPC scenario to each ready runner, including a replacement after a reload. |
| `--list-scenarios` | Print all built-in scenario identifiers, categories, and `HostEventKind` sequences, then exit. |
| `--headless` | Keep serving activated extensions until termination, without opening a window. |
| `--self-check` | Bind, optionally execute `--scenario <id>`, emit a JSON readiness summary, unlink the socket, and exit without launching AppKit UI. |
| `-h`, `--help` | Print CLI usage instructions and exit. |

## Opt-In Development Inspector

The Development Inspector is **closed by default** (`isInspectorVisible == false`) and can be opened either interactively via the **Inspector** toolbar button or at launch with `--inspect`.

### Zero Idle Overhead When Closed

- While closed, `SimulatorInspectorStore` registers no `Observation` tracking loops, starts no periodic resource sampling tasks (`hasActiveBackgroundTasks == false`), and short-circuits all event/error recording hooks on a single boolean check without allocating telemetry records.
- Closing the inspector immediately cancels its observation registration and periodic sampling task and resets its CPU delta baseline.
- While open, resource sampling runs on a coarse timer (`2.0s` normal / `5.0s` in Low Power Mode with `25%` timer tolerance).

### Bounded Storage & Redaction by Construction

- **Hard retention bounds:** `SimulatorInspectorLimits` caps the event timeline at `200` entries and the error log at `100` entries using O(1) fixed-capacity circular ring buffers (`SimulatorRingBuffer`), rate-window timestamps at `512` samples per bucket, retained historical plugin sessions at `32`, and distinct observed capability action names at `64` per plugin.
- **Redaction by construction:** Inspector records never store raw `HostEventPayload` bodies, Keychain secrets (`secrets.*`), private clipboard text, media titles/lyrics/artwork bytes, calendar details, file paths, URLs, form text inputs, `secureField` / `copyableCode` values, action parameter values, capability arguments, or MCP/intent result payloads.
- **Redacted AST Node Tree:** Surface inspection reports structural node kinds, nesting depth vs `MacHooUIValidationLimits.maxDepth` (`12`), node count vs `MacHooUIValidationLimits.maxNodes` (`128`), `.keyed` patch targets, closed `.binding` domain/selector/condition metadata across all branches, and safe structural flags while explicitly replacing text, secret, path, URL, media, and bound control label/value fields with `[redacted]` markers.

## Typed Service Bindings & Local Fixture Permissions

`MacHooSimulator` projects `MacHooViewNode.binding(spec:content:alternate:)` declaratively across all closed selectors (`text`, `image`, `symbol`, `progress`, `list`, `action`, `toggle`, `when`, `enabled`, `tint`) and all 7 binding domains (`mediaRead`, `systemEvents`, `activeApp`, `weather`, `devices`, `calendar`, `systemStats`) using `MacHooViewNode.validatedBindingRequirements()`.

Use `MacHooPlayPauseButton(playTitle: "Play", pauseTitle: "Pause")` for a stateful transport control.
It uses the same `.playing` condition as the playback symbol and accepts localized action titles.
An explicit `.action(command:title:)` keeps the title supplied by the extension in every state.

The expanded binding test images combine unrelated providers and synthetic artwork to exercise event delivery.
The orange guide marks the simulated camera clearance. These images only check the SDK and its test data.
Use a feature's own view tree with its native host to compare product layouts.

### Effective Grant Requirement & Opt-In Default

- **Programmatic default (`MacHooSimulatorModel`):** Leaves `server.resolvePermissions == nil` by default so unknown-permission legacy behavior stays intact. Non-bound surfaces continue rendering normally; bound surfaces require non-nil effective grants (`MacHooIPCServer.connectedPlugins`, `resolvePermissions`, `setGrantedPermissions`) covering every domain and control across all branches (including inactive `.when` branches and disabled controls).
- **Standalone executable (`machoo-sim`):** Explicitly opts in via `model.useLocalFixturePermissionProvider()`, granting each connecting plugin only the intersection of its declared permissions (with `.mediaControl` implying `.mediaRead`) and `MacHooSimulatorModel.localFixturePermissions`.
- **Eligible local fixture grants:** `.ipc`, all 10 declarative surface permissions (`.expandedPanel`, `.shelfWidget`, `.menuBarExtra`, `.lockScreenWidget`, `.settingsForm`, `.floatingPopover`, `.hudToast`, `.compactWing`, `.commandCenterTile`, `.pinnedMiniWidget`) plus `.overlay`, all binding domains and media control (`.mediaRead`, `.mediaControl`, `.systemEvents`, `.activeApp`, `.weather`, `.devices`, `.calendar`, `.systemStats`), and simulator scenario/toolbar fixtures (`.mediaLyrics`, `.audioDevice`, `.clipboard`, `.focus`, `.network`, `.vpn`, `.drives`, `.sleepAssertion`, `.launcher`, `.actionRing`, `.mcpTools`, `.notchDropActions`, `.extensionIntents`, `.shortcuts`, `.runShortcuts`, `.urlRoutes`, `.notifications`, `.transfer`, `.haptics`, `.audioCue`).
- **Excluded host-only privileges:** `.surfaceOverride`, `.secrets`, `.oauth`, `.files`, `.fileDialog`, `.windowControl`, `.aiAssist`, and `.openURL` are never auto-granted by the standalone fixture provider. Simulator grants apply exclusively to local synthetic fixtures and never convey access to a production host.

### Isolation, Invalidation & Simulator-Only Native Controls

- **Leaf-level reactivity:** Each bound selector reads its own fine-grained `@Observable` domain field so live updates invalidate only affected leaves.
- **Per-plugin isolation & zero leakage:** `SimulatorBindingStore` consumes typed events strictly through `MacHooSimulatorModel.broadcastHostEvent(_:scenarioID:)`, scoping targeted ready-scenario replays and native media actions to `targetPluginID`, resetting all domain state on disconnect, hot-reload session swap, or permission revocation.
- **Lifecycle & provider invalidation:** Entering screen lock (`screenLockChanged(true)`) or display sleep (`displaySleepChanged(true)`) invalidates all cached bound domains back to `.loading` until fresh post-wake/post-unlock samples arrive. Provider-loss empty/nil payloads transition affected domains cleanly to `.empty`, and malformed domain payloads transition to `.failed`.
- **Simulator-only native controls:** `.action` (`.playPause`, `.nextTrack`, `.previousTrack`) and `.toggle` (`.favorite`, `.shuffle` with explicit desired `Bool`) mutate only the owning plugin's synthetic simulator playback state and emit targeted `.mediaPlayback` + `.mediaCommandResult` frames without contacting any real host or personal media player.

## Transitions and hover

The simulator applies `MacHooTransitionHint` to discrete changes in a node or its bound value.
A hover shows the overlay inside the content's original bounds. The scrim ignores pointer input,
and leaving the view or switching plugins clears hover state. These transitions run locally.

| Hint | Standard motion | Reduce Motion |
| --- | --- | --- |
| `.none` | Immediate, including child animations | Immediate |
| `.smooth` | Smooth update over 0.24 s | Fade over 0.14 s |
| `.crossfade` | Fade over 0.18 s | Fade over 0.14 s |
| `.numericText` | Rolling tabular digits over 0.22 s | Fade over 0.14 s |
| `.cardSlide` | Move and fade when an overlay, conditional branch or keyed identity changes | Fade over 0.14 s |

Enable **Reduce Motion** in the simulator or in macOS to remove directional travel.
When the identity stays the same, `.cardSlide` fades content in place to preserve control state.
The simulator uses SwiftUI curves and renders inline artwork or its placeholder.
Test host-specific frame pacing, artwork playback, drag handoff and shell transitions in the host.

### Measured vs. Explicitly Unavailable Fields

The inspector never fabricates placeholder values. Fields that `MacHooIPCServer` does not currently expose are typed with `SimulatorFieldAvailability` and rendered explicitly as `Unavailable (...)`:

| Dimension | Measured in Simulator | Explicitly Unavailable (SDK Boundary) |
| --- | --- | --- |
| Session identity | Simulator PID, SDK version, host wire version, socket path, listening status, `pluginID`, `clientName`, `clientVersion`, `connectedAt`, kernel peer PID, launch generation, readiness | Per-connection session UUID |
| Wire protocol | Host wire version and negotiated client protocol (`MacHooProtocolVersion`) | Raw frame contents |
| Permissions | Requested permissions, actual grants when a permission provider is configured, observed capability names and surface kinds | No local decision is reported as unknown. Simulator grants do not convey access to a production host. |
| Surfaces & node tree | Active `SurfaceUpsertPayload` metadata, redacted `MacHooViewNode` AST tree, active `NotchActivity` metadata, synced contributions | Distinction between `surface.upsert` vs `surface.patch` frame types |
| Events & lifecycle | Server start/stop, plugin connect/disconnect, surface/activity/contribution diffs, `reloadGeneration`, outbound broadcasts/actions, inbound capability/action/MCP/launcher/intent callbacks | Server-internal raw wire frames (`reload.notice`, `reload.saveState`, `reload.restoreState`, `.ack`) |
| Errors | Server start errors, undelivered outbound actions, capability handler/response errors, MCP and extension intent `isError` results, scenario errors | Server-internal JSON decode / version / `unauthorizedPlugin` `WireErrorPayload` rejections (`MacHooIPCServer` exposes no `onWireError` hook) |
| Throughput | Sliding 10s window rates and totals for outbound events, outbound actions, inbound callbacks, and generation bumps | Raw socket frame and byte counters per peer |
| Process & resources | Simulator process `phys_footprint` and `resident_size` (`proc_pid_rusage`), simulator delta CPU % (`getrusage`, marked unavailable on initial sample until a real delta window exists), thermal state, Low Power Mode | Connected out-of-process plugin RSS, CPU %, and hibernation/watchdog telemetry |

## Deterministic Named Scenarios

All 21 built-in scenarios in `SimulatorScenarioCatalog` use a fixed reference timestamp (`2026-01-01T00:00:00Z`) and synthetic non-personal fixtures (`example.invalid`, RFC 5737 `203.0.113.10`) encoded with sorted JSON keys so repeated runs produce byte-identical `HostEventPayload` frames over real `AF_UNIX` IPC.

| Scenario ID | Aliases | Category | Typed Public Events Dispatched |
| --- | --- | --- | --- |
| `preview` | `blank`, `notch-activity`, `floating-card`, `menu-bar`, `settings` | Lifecycle | Selected environment with camera clearance and motion policy |
| `media-playing` | — | Media | Playback, word-timed lyrics and output route |
| `automation` | — | Desktop | Deterministic launcher query |
| `media` | — | Media | `.mediaPlayback` (`MediaPlaybackSnapshot` wire 1.7) |
| `queue` | — | Media | `.mediaPlayback` (`MediaPlaybackSnapshot` with 3 `MediaQueueItem` entries) |
| `lyrics` | — | Media | `.mediaPlayback`, `.mediaLyrics` (`MediaLyricsSnapshot` word-timed + romanization) |
| `output` | — | Audio | `.audioDeviceChanged` (`AudioDeviceSnapshot` with 3 `Output` routes) |
| `play` | — | Media | `.mediaPlayback` (playing -> paused + discontinuity), `.mediaCommandResult` |
| `volume` | — | Audio | `.audioDeviceChanged` (step -> mute), `.mediaPlayback` (volume sync) |
| `battery` | — | Power | `.batteryChanged` (low discharging -> charging `SystemBatterySnapshot`) |
| `devices` | — | Devices | `.devicesChanged` (`[ConnectedDeviceSnapshot]`) |
| `clipboard` | — | Desktop | `.clipboardChanged` (synthetic `ClipboardEntrySnapshot`, redacted in inspector) |
| `calendar` | — | Productivity | `.calendarChanged` (`[CalendarEventSummary]`) |
| `app` | — | Desktop | `.activeAppChanged` (windowed -> full-screen `ActiveAppSnapshot`) |
| `focus` | — | Desktop | `.focusChanged` (`FocusStateSnapshot`) |
| `weather` | — | Desktop | `.weather` (`WeatherSnapshot` for location, condition, symbol, and temperature) |
| `connectivity` | — | System | `.networkChanged`, `.vpnChanged` (Wi-Fi + VPN connected -> dropped -> offline) |
| `power` | `desktop-widget` | Power | `.batteryChanged` (Low Power Mode), `.environmentChanged`, `.systemStatsChanged` (`serious` thermal) |
| `sleep-lock` | `sleep_lock`, `sleep/lock`, `sleep`, `lock` | Lifecycle | `.screenLockChanged`, `.displaySleepChanged` (lock/sleep/wake/unlock cycle) |
| `provider-loss` | `provider_loss`, `provider loss` | Resilience | `.mediaPlayback` (`nil`), `.mediaLyrics` (`nil`), `.audioDeviceChanged` (empty routes), `.vpnChanged` (`nil`), `.weather` (`nil`), `.devicesChanged` (`[]`), `.calendarChanged` (`[]`), `.networkChanged` (offline) |
| `lifecycle` | — | Lifecycle | `.environmentChanged` (Hardware Notch -> Dynamic Island Reduced Motion -> restored), `.screenLockChanged`, `.displaySleepChanged`. *Note: host-to-plugin `lifecycle.hibernateNotice` cannot be dispatched because `MacHooIPCServer` does not currently expose a public hibernation send API.* |
