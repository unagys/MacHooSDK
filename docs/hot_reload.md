# Live Hot-Reload (Zero Host Restart)

`MacHooSDK` supports live, state-preserving hot-reload without restarting the host application:

1. Implement `captureReloadState() -> Data?` and `restoreReloadState(_:in:)` on your `MacHooPlugin`.
2. Start the host app (or standalone `swift run machoo-sim`).
3. Run `machoo-dev dev --package <path> --product <runner>` against the host socket.

When a `.swift` source file changes:
- `machoo-dev` compiles only the plugin target with SwiftPM before touching the running process (a compile error keeps the previous live instance running).
- On build success, `machoo-dev` sends `SIGUSR1` to the running plugin process.
- The runner captures `captureReloadState()`, writes an atomic `0600` `PluginReloadEnvelope`, and sends `reload.notice(phase: .prepare)` so the host holds visuals during the swap grace window with zero flicker.
- The replacement binary connects, restores state via `restoreReloadState(_:in:)`, publishes updated visuals, and sends `reload.notice(phase: .ready)`.
