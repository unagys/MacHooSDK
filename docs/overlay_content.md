# Declarative overlay content

`OverlayCapability.presentOverlay(_:content:)` presents or replaces a standalone overlay surface
using a validated `MacHooViewNode` tree. It is strictly separate from metadata-based
`presentOverlay(_:metadata:)` and never falls back to metadata delivery.

## Source compatibility and fail-closed defaults

- `OverlayCapability` provides a default implementation of `presentOverlay(_:content:)` that
  throws `MacHooServiceError.unavailable`, keeping existing conformers source-compatible.
- `DefaultHostCapabilities` exposes a dedicated `onPresentOverlayContent` hook. When that hook is
  `nil`, `presentOverlay(_:content:)` throws `MacHooServiceError.unavailable` without calling
  `onPresentOverlay`, mutating `activeOverlays`, or emitting `onOverlayChanged`.

## Validation and payload limits

Before invoking a hook or transmitting a wire frame, the runtime validates:

- `descriptor.pluginID` is a valid reverse-DNS plugin identifier, and matches the active plugin on
  `MacHooOutOfProcessRunner`.
- `descriptor.id` is `1...128` trimmed characters and `descriptor.title` is `1...128` non-empty
  characters.
- `content` passes `MacHooViewNode.validateTree()`.
- The compact UTF-8 JSON encoding of `content` is at most `262,144` UTF-8 bytes (`256 KiB`).

Validation and plugin-ownership failures throw `MacHooError` without invoking hooks, mutating
`activeOverlays`, or superseding an already in-flight operation for the same `surfaceID`.

## Wire contract

Out-of-process extensions send an existing `capability.request` frame on wire `1.8` (no protocol
version bump and no new permission):

- **Action:** `"overlay.presentContent"`
- **Arguments:**
  - `surfaceID` — `descriptor.id`
  - `title` — `descriptor.title`
  - `level` — `descriptor.level.rawValue`
  - `spansAllDisplays` — `"true"` or `"false"`
  - `releaseOnDisplaySleep` — `"true"` or `"false"`
  - `contentJSON` — UTF-8 JSON string of the validated `MacHooViewNode` (`<= 262,144` UTF-8 bytes)

Metadata is never attached to this request or used as a control channel.

### Correlated success and legacy host rejection

`"overlay.presentContent"` requires a correlated `capability.response` with `accepted == true`
and a matching `pluginID`.

- Older hosts that do not recognize `"overlay.presentContent"`, hosts that reject the request with
  `accepted == false` or a wire `error`, and legacy ACK-only hosts that reply with a bare dispatch
  `ack` all fail closed with `MacHooError.invalidWirePayload`.
- The runner never falls back to `"overlay.present"`.
- Socket loss or timeout throws `MacHooError.ipcTransportFailed`.

## Lifecycle, cross-mode races, revocation, and teardown

`presentOverlay(_:content:)` shares the overlay runtime's per-`surfaceID` sequence and pending
operation tracking with `presentOverlay(_:metadata:)`, `dismissOverlay(id:)`, and authoritative
host `pushOverlayUpdate(_:)` events:

- **Same-ID and cross-mode ordering:** A newer content present, metadata present, dismissal, or
  authoritative host update for the same `surfaceID` supersedes an earlier in-flight operation;
  late completions do not overwrite newer state or emit stale `onOverlayChanged` events.
- **Unrelated surfaces:** Operations on distinct `surfaceID` values remain independent.
- **Cancellation and hook errors:** Pre-cancelled and mid-flight cancelled calls throw
  `CancellationError`; rejected calls throw without altering existing `activeOverlays`.
- **Revocation and teardown:** Revoking `.overlay` or disconnecting/stopping the runner clears
  `activeOverlays`, invalidates pending commits (including across immediate re-grant), and fails
  subsequent calls closed.
