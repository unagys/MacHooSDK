# MacHooSDK Wire Compatibility Policy

This document specifies version negotiation, backward compatibility, and forward-compatible decoding across Swift, Python (`sdks/python`), and TypeScript/Node/Bun (`sdks/typescript`) clients.

## Version Compatibility Rule

`MacHooProtocolVersion` encodes as a strict ASCII `"MAJOR.MINOR.PATCH"` string (no leading zeros on multi-digit components, no signs, no pre-release suffixes).

A peer speaking `clientVersion` is compatible with a receiver supporting `hostVersion` if and only if:

```text
clientVersion.major == hostVersion.major && clientVersion.minor <= hostVersion.minor
```

- **Same major, lower or equal minor:** compatible (for example `1.0.0`, `1.5.0`, `1.6.0`, `1.7.0`, `1.8.0`, and `1.8.9` are all accepted by a `1.8.0` host).
- **Same major, higher minor:** rejected with `unsupportedVersion` (for example a `1.8.0` client is rejected by a `1.7.0` host because the older host cannot decode wire `1.8.0` additions such as `.binding` or `focusedKeys`).
- **Different major:** always rejected with `unsupportedVersion` (for example `0.9.0` or `2.0.0` against `1.8.0`).

## Wire Version Matrix

| Wire Version | SDK Release | Additions | Compatibility Notes |
| --- | --- | --- | --- |
| `1.0.0` | `1.0.0` | Envelope, `handshake`, `activity.*`, `plugin.action`, `host.event`, `capability.request`, `reload.notice`, core 22 `MacHooViewNode` cases, `surface.upsert`/`dismiss`, `contribution.sync`, `mcp.result`, `ack`, `error` | Baseline `1.x` contract. |
| `1.5.0` | `2.0.0` | `surface.patch`, `reload.saveState`/`restoreState`, `lifecycle.hibernateNotice`, `launcher.result`, `extensionIntent.result`, `.timedLyrics`, `.animated`, `.localizedText`, floating & handoff policies | Backward compatible with `1.0.x` clients. |
| `1.6.0` | `2.1.0` | `capability.response`, forward-compatible `WireErrorCode` (`.rateLimited`, `.unauthorizedCapability`, `.timeout`, `.unknown`), 8 universal UI nodes (`.styled`, `.hoverOverlay`, `.mediaArtwork`, `.mediaProgress`, `.contextMenu`, `.link`, `.colorPicker`, `.datePicker`) | Unknown error codes decode as `"unknown"`. |
| `1.7.0` | `2.2.0` (unreleased) | `.presentation` node (`MacHooPresentation`, paired `dialog`/`detail`), floating `fullScreenAuxiliary`/`desktopBackdrop`, `mediaRead` & `surfaceOverride` permissions, extended `MediaPlaybackSnapshot` & `AudioDeviceSnapshot.outputDevices` | Clients targeting a `1.7.0` host must omit `.binding` nodes and `SurfaceUpsertPayload.focusedKeys`. |
| `1.8.0` | `2.2.0` (unreleased) | Closed `.binding` node (`MacHooBinding`, `MacHooCondition`, cross-branch requirement analysis, virtual list row accounting), optional `SurfaceUpsertPayload.focusedKeys` on `expandedPanel`, optional `handshake.additionalEvents` / reload generation fields, live `permissionsChanged` reporting | Requires wire `1.8.0` to use `.binding` or `focusedKeys` (even on static surfaces). Older `1.0`–`1.7` clients remain accepted by `1.8.0` hosts without changes; plain `1.7` surfaces and static patches remain valid. Wire `1.8.0` alone does not imply host shortcut dispatch. |

## Targeting Older Hosts From Python and TypeScript Clients

Both alternate clients default to `PROTOCOL_VERSION = "1.8.0"` and accept an explicit `protocol_version` (Python) or `protocolVersion` (TypeScript) option for connecting to older hosts:

- **Targeting a `1.7.0` host:** pass `protocol_version="1.7.0"` / `protocolVersion: "1.7.0"`. Omit `.binding` nodes and `SurfaceUpsertPayload.focusedKeys`; client-side validation rejects `.binding` nodes before sending while permitting `.presentation` and all `1.0`–`1.7` nodes.
- **Focused panel shortcuts scope:** structural JSON Schema validation in the Python and TypeScript wire test suites verifies `schemas/wire-protocol-v2.schema.json` only and does not provide Python or TypeScript production `focusedKeys` shortcut client builders or runtime shortcut validation.
- **Targeting a `1.6.0` host:** pass `protocol_version="1.6.0"` / `protocolVersion: "1.6.0"`. Client-side validation rejects `.binding` and `.presentation` nodes before sending.
- **Legacy handshakes:** omitting `additional_events` / `report_permissions` / `reload_generation` emits the exact original 4-field `HandshakePayload` (`pluginID`, `clientName`, `clientVersion`, `requestedPermissions`) with no extra keys.

## Optional Permission Reporting Compatibility

Live permission reporting is strictly opt-in and degrades safely on older hosts:

1. Clients opt in by including `"permissionsChanged"` in `HandshakePayload.additionalEvents` (in Python: `report_permissions=True`; in TypeScript: `reportPermissions: true`).
2. Until a targeted `host.event` of kind `"permissionsChanged"` arrives, `granted_permissions` / `grantedPermissions` remains `None` / `null`, meaning **unknown** — never `"denied"`.
3. Older hosts that ignore `additionalEvents` or omit a permission provider simply never send `"permissionsChanged"`. Clients remain fully functional with `"unknown"` status and allow host events through while the host enforces authorization on receipt.
4. Hosts that do report permissions emit `PermissionUpdate` (`{"granted": [string, ...]}`) using open string arrays so unrecognized future permissions never fail decoding on older clients.
5. Disconnecting or closing a client resets live grants back to `None` / `null` (status `"inactive"`).

## Legacy Event & Error Decoding Rules

- **`weatherChanged` alias:** `HostEventKind` accepts `"weatherChanged"` from historical hosts and normalizes it to `"weather"`. Clients always emit `"weather"` in `additionalEvents`.
- **Unknown `WireErrorCode`:** any unrecognized `error.payload.code` string normalizes to `"unknown"` rather than throwing a decode error.
- **Optional snapshot & surface fields:** newly added optional fields on `MediaPlaybackSnapshot`, `AudioDeviceSnapshot`, `MacHooFloatingSurfacePolicy`, `HandshakePayload`, and `SurfaceUpsertPayload.focusedKeys` omit on `nil` and default safely when absent. Older readers that ignore unknown optional fields still decode the original surface and its pointer-usable buttons.
- **Distinct wire error boundaries:** incompatible protocol versions or mid-session version switches fail with `unsupportedVersion`; `< 1.8.0` envelopes carrying `.binding` or `focusedKeys` (even static surfaces) and patches breaking `focusedKeys` target eligibility fail with `invalidPayload`; valid `1.8.0` `.binding` or `focusedKeys` upserts/patches missing live host capability grants fail with `unauthorizedCapability`.
