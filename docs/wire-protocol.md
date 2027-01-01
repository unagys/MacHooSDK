# MacHooSDK Wire Protocol (v1.8.0)

`MacHooSDK` communicates between out-of-process extensions and a local host over a same-user Unix domain socket (`AF_UNIX`, mode `0600`, peer UID verified via `getpeereid`, default path `~/Library/Caches/dev.machoo/host.sock`, overridable via `MACHOO_IPC_SOCKET`).

The machine-readable schema lives in [`schemas/wire-protocol-v2.schema.json`](../schemas/wire-protocol-v2.schema.json).

## Framing & Envelope

Every message is a single compact UTF-8 JSON object terminated by `\n` (NDJSON) and capped at **1 MiB** (`1_048_576` bytes).

```json
{
  "protocolVersion": "1.8.0",
  "requestID": "00000000-0000-4000-8000-000000000001",
  "sentAt": "2026-01-01T00:00:00Z",
  "type": "handshake",
  "payload": {
    "pluginID": "dev.machoo.example.monitor",
    "clientName": "Monitor",
    "clientVersion": "1.0.0",
    "requestedPermissions": ["ipc", "expandedPanel", "mediaRead"],
    "additionalEvents": ["permissionsChanged"]
  }
}
```

- `protocolVersion`: strict ASCII `MAJOR.MINOR.PATCH` string with no leading zeros on multi-digit components.
- `requestID`: non-empty single-line correlation identifier echoed in `ack.inReplyTo`, `error.inReplyTo`, and `capability.response.inReplyTo`.
- `sentAt`: ISO-8601 UTC timestamp.
- `type`: one of the 20 flat message discriminators (`handshake`, `activity.upsert`, `activity.dismiss`, `plugin.action`, `host.event`, `capability.request`, `capability.response`, `reload.notice`, `reload.saveState`, `reload.restoreState`, `lifecycle.hibernateNotice`, `surface.upsert`, `surface.patch`, `surface.dismiss`, `contribution.sync`, `mcp.result`, `launcher.result`, `extensionIntent.result`, `ack`, `error`).

## Handshake & Optional Permission Reporting

`HandshakePayload` fields:

| Field | Required | Notes |
| --- | --- | --- |
| `pluginID` | Yes | Reverse-DNS lowercase ASCII (`1...128` chars, `>= 2` dot-separated segments). |
| `clientName` | Yes | Non-empty display name. |
| `clientVersion` | Yes | SemVer 2.0 string (`MAJOR.MINOR.PATCH[-prerelease][+build]`). |
| `requestedPermissions` | Yes | Array of `PluginPermission` raw values. Declaring `mediaControl` implies `mediaRead`. |
| `additionalEvents` | No | Opt-in array of `HostEventKind` values. Include `"permissionsChanged"` to opt into live host grant updates, plus `"capsLockChanged"`, `"vpnChanged"`, `"driveEvent"`, or `"networkChanged"` as needed. Omitting `additionalEvents` preserves the legacy handshake contract. |
| `reloadGeneration` | No | Monotonic positive launch generation (`>= 1`). |
| `predecessorGeneration` | No | Positive integer `< reloadGeneration`. Requires `reloadGeneration`. |
| `developmentSession` | No | UUID correlating launches of one dev command. Requires `reloadGeneration`; never grants permissions. |

### `host.event` Encoding & Permission Updates

`HostEventPayload` carries:

- `kind`: one of the 32 canonical `HostEventKind` values. On decode, `"weatherChanged"` normalizes to `"weather"`; encoders always emit `"weather"`.
- `targetPluginID`: optional reverse-DNS target (`null`/omitted for broadcast).
- `data`: **base64-encoded UTF-8 JSON bytes** of the typed event payload (matching Swift `JSONEncoder` default `Data` encoding).

The `weather` event is a nullable `WeatherSnapshot`. The additive [forecast field](weather.md)
requires a weather grant. Hosts must omit it for legacy clients authorized for current conditions
only. The existing event name, date encoding and current-condition keys are unchanged.

When a host reports grants, it sends a targeted `host.event` with `kind: "permissionsChanged"`, `targetPluginID: "<pluginID>"`, and `data` decoding to:

```json
{
  "granted": ["ipc", "expandedPanel", "mediaRead"]
}
```

- **Nil/absent grants mean unknown:** before any `permissionsChanged` event arrives (including on older hosts or hosts without a permission provider), the client's grant set is `nil` / `None` / `null` (status `"unknown"`), never `"denied"`.
- **Forward-compatible grant strings:** `PermissionUpdate.granted` is an open string array (max 128 entries). Clients ignore unrecognized future permission names rather than failing decoding, intersect recognized permissions with declared permissions, and treat `"floatingMediaPlayer"` alongside declared `surfaceOverride` and granted `mediaRead` as narrow floating-player handoff approval only.
- **Fail-closed malformed updates:** an undecodable or oversized (`> 128` items) `permissionsChanged` update fails closed to an empty grant set (distinct from `nil`/unknown).
- **Correlated reply safety:** hosts may send `host.event` (including the initial `permissionsChanged`) before replying with `ack` to `handshake`. Clients must match replies by `inReplyTo` rather than assuming the next frame on the socket is an `ack`.

### Battery events

`batteryChanged` requires `systemEvents`. Its decoded body retains the original `percentage` (integer
from 0 to 100), `isCharging` and `isLowPowerMode` fields. Clients accept these optional additions.

| Field | Meaning when present |
| --- | --- |
| `isPlugged` | External power is connected. Charging may be paused even while connected. |
| `chargeFraction` | Raw charge in 0 through 1, rounded to the same displayed percentage. |
| `timeRemainingSeconds` | Positive, finite estimate of remaining runtime on battery. |

Omission means unknown. A legacy client can ignore the additional keys. For example, the following
sample shows a laptop on external power while charging is paused.

```json
{"percentage":80,"isCharging":false,"isLowPowerMode":false,"isPlugged":true,"chargeFraction":0.803}
```

## Typed Service Bindings (`.binding`, Wire 1.8.0)

Wire `1.8.0` adds the closed `MacHooViewNode.binding` case so extensions can render host-resolved service data and controls without per-sample IPC subscriptions, arbitrary expression evaluation, or dynamic function lookup.

Every wire key matches Swift's synthesized `Codable` encoding verbatim:

- Enum unit cases encode as empty objects (e.g. `{"primary":{}}`, `{"playing":{}}`, `{"divider":{}}`).
- Optional associated values (`content`, `alternate`) are omitted when `nil`.
- Non-optional associated values with Swift defaults (`style`, `weight`, `color`, `lineLimit`, `size`, `cornerRadius`, `limit`) are always serialized on the wire.

### Wire Shape Examples

Bound text (`MacHooText(.musicTitle)`):

```json
{
  "binding": {
    "spec": {
      "text": {
        "source": "musicTitle",
        "style": "body",
        "weight": "regular",
        "color": { "primary": {} },
        "lineLimit": 1
      }
    }
  }
}
```

Conditional layout with status condition and fallback branch:

```json
{
  "binding": {
    "spec": {
      "when": {
        "condition": {
          "status": { "domain": "mediaRead", "state": "available" }
        }
      }
    },
    "content": {
      "keyed": {
        "id": "title",
        "child": {
          "binding": {
            "spec": {
              "text": {
                "source": "musicTitle",
                "style": "headline",
                "weight": "regular",
                "color": { "primary": {} },
                "lineLimit": 1
              }
            }
          }
        }
      }
    },
    "alternate": {
      "text": {
        "value": "Idle",
        "style": "body",
        "weight": "regular"
      }
    }
  }
}
```

### Closed Binding Specifications & Bounds

| Spec Case | Wire Fields | Child Slots | Bounds | Required Domain / Grant |
| --- | --- | --- | --- | --- |
| `text` | `source`, `style`, `weight`, `color`, `lineLimit` | Leaf (no `content`/`alternate`) | `lineLimit`: int `1...20`; valid `MacHooColorToken` | Domain of `source` |
| `image` | `source`, `size`, `cornerRadius` | Leaf | `size`: finite `1...256`; `cornerRadius`: finite `0...128` | `musicArtwork` -> `mediaRead`, `activeAppIcon` -> `activeApp` |
| `symbol` | `source`, `size`, `color` | Leaf | `size`: finite `1...128`; valid `MacHooColorToken` | `playPause` -> `mediaRead`, `battery` -> `systemEvents`, `weather` -> `weather` |
| `progress` | `source`, `color` | Leaf | valid `MacHooColorToken` | `playback` -> `mediaRead`, `battery` -> `systemEvents`, `cpu`/`memory` -> `systemStats` |
| `list` | `source`, `limit` | Leaf | `limit`: int `1...16`; adds `limit` virtual rows to shared `maxNodes=128` | `queue` -> `mediaRead`, `devices` -> `devices`, `calendar` -> `calendar` |
| `action` | `command`, `title` | Leaf | `command` in `{playPause, nextTrack, previousTrack}`; trimmed non-empty `title`, UTF-8 bytes `<= 128` | `mediaRead` + `mediaControl` |
| `toggle` | `control`, `title` | Leaf | `control` in `{favorite, shuffle}`; trimmed non-empty `title`, UTF-8 bytes `<= 128` | `mediaRead` + `mediaControl` |
| `when` | `condition` | `content` required; `alternate` optional | Closed `MacHooCondition` | Domain of `condition` + union of both branches |
| `enabled` | `condition` | `content` required; `alternate` forbidden | Closed `MacHooCondition` | Domain of `condition` + child |
| `tint` | `condition`, `active`, `inactive` | `content` required; `alternate` forbidden | Closed `MacHooCondition`; valid `active` & `inactive` `MacHooColorToken` | Domain of `condition` + child |

### Shared Tree Limits & Cross-Branch Invariants

- `maxDepth = 12`
- `maxNodes = 128` — every `.binding(spec: .list(limit: N))` counts as `1 + N` nodes toward the shared 128-node budget.
- `maxPatchesPerBatch = 32` — `surface.patch` traverses `.binding` (`content` and `alternate`) and `.presentation` (`child` and `detail`) atomically and re-validates the merged tree.
- Both visible and inactive branches of `.when` are validated in one pass for depth, node budget, unique `keyed` IDs, required binding domains, and `requiresMediaControl`.

### Closed Binding Vocabularies

- **Domains (`MacHooBindingDomain`):** `mediaRead`, `systemEvents`, `activeApp`, `weather`, `devices`, `calendar`, `systemStats`
- **Statuses (`MacHooBindingStatus`):** `loading`, `available`, `empty`, `failed`
- **Text sources (`MacHooTextSource`):** `musicTitle`, `musicArtist`, `musicAlbum`, `batteryPercentage`, `activeAppName`, `weatherLocation`, `weatherCondition`, `temperatureCelsius`, `temperatureFahrenheit`, `cpuPercentage`, `memoryPercentage`
- **Image sources (`MacHooImageSource`):** `musicArtwork`, `activeAppIcon`
- **Symbol sources (`MacHooSymbolSource`):** `playPause`, `battery`, `weather`
- **Progress sources (`MacHooProgressSource`):** `playback`, `battery`, `cpu`, `memory`
- **List sources (`MacHooListSource`):** `queue`, `devices`, `calendar`
- **Native actions (`MacHooNativeAction`):** `playPause`, `nextTrack`, `previousTrack`
- **Native toggles (`MacHooNativeToggle`):** `favorite`, `shuffle`
- **Conditions (`MacHooCondition`):** unit cases `playing`, `favorite`, `shuffled`, `charging`, `lowPowerMode`, `capsLock`, `fullScreen`, plus `{"status":{"domain":...,"state":...}}`
- **Color tokens (`MacHooColorToken`):** unit cases `primary`, `secondary`, `tertiary`, `accent`, `positive`, `warning`, `destructive`, `info`, plus `{"custom":{"hex":"#RRGGBB"}}` (6- or 8-digit ASCII hex, optional `#`)

## Focused Panel Shortcuts (`SurfaceUpsertPayload.focusedKeys`, Wire 1.8.0)

Wire `1.8.0` adds the optional `focusedKeys` field to `SurfaceUpsertPayload` so a supporting host can activate an existing parameter-free button while its `expandedPanel` holds keyboard focus (see [`focused_keys.md`](focused_keys.md) for usage examples and host dispatch rules).

### Wire Shape & Closed Schema Rules

Omit `focusedKeys` when declaring no shortcuts (`SurfaceUpsertPayload` remains closed with `additionalProperties: false`). When present:

- `kind` MUST be `"expandedPanel"`.
- `protocolVersion` MUST be `>= 1.8.0` even when `node` contains no `.binding` nodes; wire validation rejects `focusedKeys` on `< 1.8.0` envelopes with `invalidPayload`, while plain `< 1.8.0` `surface.upsert` and `surface.patch` frames without `.binding` or `focusedKeys` remain valid.
- `focusedKeys` is an array of `1...28` unique closed objects, each with exactly two required string fields and `additionalProperties: false`:
  - `key`: one of the 28 closed `MacHooFocusedKey` values (`digit0`–`digit9`, `decimal`, `add`, `subtract`, `multiply`, `divide`, `percent`, `equals`, `enter`, `delete`, `clear`, `openParenthesis`, `closeParenthesis`, `power`, `factorial`, `exponent`, `pi`, `primaryMode`, `secondaryMode`).
  - `actionID`: `1...128` ASCII letters, digits, `.`, `_`, `:`, or `-` (enforced in JSON Schema with `minLength: 1`, `maxLength: 128`, and `not: { "pattern": "[^A-Za-z0-9._:-]" }` so trailing newlines are rejected across ECMA-262 and Python regex engines).

```json
"focusedKeys": [
  {"actionID": "apply", "key": "enter"},
  {"actionID": "apply", "key": "equals"}
]
```

### Runtime Semantic & Authorization Checks

JSON Schema validates closed object shape, `key` vocabulary, `actionID` character class/length, `1...28` bounds, `uniqueItems` across identical objects, and `focusedKeys` => `kind == "expandedPanel"`. Runtime validators and hosts enforce additional semantic and session checks:

- **Per-key uniqueness:** each `key` may appear at most once in `focusedKeys` even when paired with different `actionID` values. Distinct keys (such as `equals` and `enter`) may share one `actionID`.
- **Eligible-target tree validation:** panels containing text entry controls (`textField`, `secureField`, `textArea`) cannot declare `focusedKeys`. Every mapped `actionID` must match the exact ASCII `id` of one visible, enabled, parameter-free `.button` with a non-blank title on the same panel, must not be aliased by another control or inactive branch, and must sit outside conditional `.binding` branches (style-only `.tint` remains eligible), `.scroll`, `.disclosure`, `.hoverOverlay` overlays, `.presentation` dialogs/details, non-top `.zstack` layers, `opacity == 0`, and zero-width/zero-height `.styled` wrappers.
- **Distinct error boundaries:**
  - `invalidPayload`: `< 1.8.0` frame carrying `focusedKeys` (or `.binding`), malformed/duplicate `focusedKeys`, ineligible targets, or a `surface.patch` whose merged tree breaks an existing target.
  - `unsupportedVersion`: frame `protocolVersion` incompatible with the host or differing from the connection's negotiated session version.
  - `unauthorizedCapability`: valid `1.8.0` `focusedKeys` surface or patch lacking a live granted `expandedPanel` permission (or any required binding domain permission).
- **Patch preservation:** `surface.patch` carries no `focusedKeys` field; supporting hosts preserve the existing `focusedKeys` map across patches and re-validate the merged tree before committing. Use a full `surface.upsert` to change or remove `focusedKeys`. Version `1.8.0` alone does not imply host shortcut dispatch; older or non-supporting readers may ignore the optional field and render the same pointer-usable buttons.
- **Client scope:** structural schema validation in the Python and TypeScript test suites covers `schemas/wire-protocol-v2.schema.json` only and does not provide Python or TypeScript production `focusedKeys` builders or client-side shortcut validation.
