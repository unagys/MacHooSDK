# Capability replies

When you call an asynchronous, throwing capability on an out-of-process extension, the runner
waits for the host's decision. The host can refuse an operation even after granting the permission.
A successful dispatch can still precede completion of the underlying operation.

## Commands that wait for a reply

| Capability Hook | Wire Action |
| --- | --- |
| `notifications.respond(to:instanceToken:actionID:)` | `notification.respond` |
| `transfer.revealFile(at:)` | `transfer.reveal` |
| `media.sendTransportCommand(_:)` (legacy transport) | `media.command` |
| `vpn.refreshVPNStatus()` | `vpn.refresh` |
| `drives.ejectDrive(volumeUUID:connectionToken:)` | `drive.eject` |
| `sleepAssertion.acquireAssertion(_:)` | `sleep.acquire` |
| `sleepAssertion.releaseAssertion(id:)` | `sleep.release` |
| `overlay.presentOverlay(_:metadata:)` | `overlay.present` |
| `overlay.dismissOverlay(id:)` | `overlay.dismiss` |
| `clipboard.writeText(_:)` | `clipboard.write` |
| `shortcuts.runShortcut(named:input:)` | `shortcuts.run` |

These calls use the same request IDs, arguments and response path as the existing structured RPCs.
They work during activation. If an error escapes `activate(in:)`, startup deactivates the plugin and
disconnects the socket. Catch recoverable errors inside the plugin when a fallback is appropriate.

## Handling a reply

- A positive legacy ACK confirms dispatch. For example, `MacHooIPCServer.onCapabilityRequest`
  acknowledges before the asynchronous handler returns. Use `onCapabilityRequestWithResponse`
  to return an explicit decision and optional result.
- A negative ACK, wire error, mismatched plugin ID or rejected response throws
  `MacHooError.invalidWirePayload`. The message includes the host error code when available.
- Loss of the socket or a timeout throws `MacHooError.ipcTransportFailed`. The default deadline
  is ten seconds. A call through a hook whose runner was deallocated throws `MacHooServiceError.inactive`.
- Cancelling a pending call removes its waiter. A late response cannot finish a different call.
  A cancelled or timed-out operation may already have reached the host. Check the current state
  before retrying an action with side effects.

`media.sendCommand(_:)` waits for a matching `mediaCommandResult`. Inspect the result status
before treating playback as confirmed. Haptics and audio cues are synchronous, best-effort feedback.

Sleep assertions and overlay changes commit locally after a successful reply. Overlay calls
and host updates must name the active plugin. A more recent operation on the same surface,
a host update, a revoked grant or a disconnected session supersedes the pending result.

## Compatibility

The wire envelope and required permissions are unchanged. The interoperability tests exercise
a 1.5 ACK-only peer and a 1.5 client with the current server. The simulator can acknowledge a
request without performing the corresponding operating system action.
