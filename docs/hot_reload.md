# Live Hot-Reload (Zero Host Restart)

`MacHooSDK` supports live, state-preserving hot-reload without restarting the host application:

1. Implement `captureReloadState() -> Data?` and `restoreReloadState(_:in:)` on your `MacHooPlugin`.
2. Start the host app (or standalone `swift run machoo-sim`).
3. Run `machoo-dev dev --package <path> --product <runner>` against the host socket.

## Graceful Source-Edit Swap

When a `.swift` source file changes:
- `machoo-dev` compiles only the plugin target with SwiftPM before touching the running process (a compile error keeps the previous live instance running with the same PID).
- On build success, `machoo-dev` sends `SIGUSR1` to the running plugin process.
- When the plugin returns state, the runner writes an atomic `0600` `PluginReloadEnvelope` (`.handoff`). It sends `reload.notice(phase: .prepare)` to request that the host retain visuals during the swap grace window.
- The replacement binary connects, validates generation/epoch/plugin ownership, restores state via `restoreReloadState(_:in:)`, publishes updated visuals, and sends `reload.notice(phase: .ready)`.
- If activation fails, `machoo-dev` automatically rolls back to the last known-good executable and preserves the pre-swap handoff snapshot.

## Opt-In Development Crash Checkpoint Recovery

By default, an unexpected worker exit (such as `SIGKILL` or a crash without `SIGUSR1`) restarts cold using default initial state so legacy and production semantics remain unchanged.

For safe ephemeral UI state during development, an extension runner can explicitly opt in to development-only checkpoint recovery:

```swift
try await MacHooOutOfProcessRunner(
    plugin: plugin,
    checkpointRecovery: true
).runUntilStopped()
```

Keep `captureReloadState()` lightweight, synchronous and free of side effects. It can run more than once per generation. Save only ephemeral UI state. Exclude secrets, granted permissions and private provider content. Read current permissions and service snapshots again after activation.

### Checkpoint lifecycle
- **Event-driven only (no polling or per-frame work):** checkpoints are captured via `captureReloadState()` only after confirmed activation/restore (before signaling readiness), after completed explicit `handleAction(_:in:)` calls, after late wire restores, or via `runner.saveReloadCheckpoint()`.
- **Validation** limits the decoded payload to 64 KiB. The runner accepts an owned, single-link `0600` regular file in the supervisor's private `0700` directory. The plugin ID, predecessor generation, epoch, development session and checkpoint kind must match. An existing graceful handoff takes precedence.
- **Safe ephemeral state only:** checkpoints carry only `captureReloadState()` bytes — arbitrary stale actions are never replayed and host permissions/privileges are never changed.
- **Replay & crash-loop protection:** `machoo-dev` sets `MACHOO_RELOAD_CHECKPOINT_REPLAY=1` only on an unexpected-exit restart when a checkpoint exists. If checkpoint validation or startup fails, or if the worker crashes a second consecutive time before a new source edit, `machoo-dev` discards the checkpoint and falls back to a clean cold restart.
- **Cleanup:** checkpoints are cleared on graceful replacement, clean non-reload teardown, and supervisor exit.
