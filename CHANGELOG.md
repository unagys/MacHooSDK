# Changelog

## 2.2.0 (unreleased)

- Wire `1.7.0` adds optional session, transport availability, Explicit and Hi-Res Lossless fields to playback events.
  Audio device events can list available output routes. A present, empty list clears the current output.
- Swift, Python and TypeScript expose presentation hints for responsive media cards, compact progress, timed lyrics,
  swipe actions and anchored details. Both the primary node and its detail support keyed patches.
- Floating surfaces can request full-screen participation and a desktop backdrop.
  The new `mediaRead` permission supports read-only clients. `surfaceOverride` requests separate user approval.
- Use a wire 1.7 host with this SDK. Older clients can keep using the previous node set on an updated host.
  Custom exhaustive Swift switches over `MacHooViewNode` or `PluginPermission` need the new cases.

## 2.1.0

- **Correlated Request-Response IPC (`capability.response`, wire `1.6.0`):**
  - Added `CapabilityResponsePayload` (`capability.response`), `MacHooIPCClient.sendRequest(_:timeoutSeconds:)` with bounded timeouts and disconnect cleanup, `MacHooIPCServer.onCapabilityRequestWithResponse`, and forward-compatible `WireErrorCode` cases (`.rateLimited`, `.unauthorizedCapability`, `.timeout`, `.unknown`).
  - Wired every out-of-process Power Capability in `MacHooOutOfProcessRunner`: `media.sendCommand(_:)` (correlated confirmed readback), `secrets` (`get`/`set`/`delete`), `oauth` (`authorize`/`status`/`revoke`), `windowControl.activeWindowFrame()`, `fileDialog.presentFileDialog(_:)`, `aiAssist.run(_:)`, and `extensionIntents.invokeIntent(_:)` (correlated `extensionIntentResult`).
  - Added host-mediated `notifications.postNotification(_:)`, `system.openURL(_:)`, `system.openApplication(bundleID:)`, and `haptics.playSoundCue(_:)` (`AudioCueStyle`) with default-deny `.openURL` and `.audioCue` permissions.
- **Universal `MacHooUI` v2.1 Nodes & Full Surface Simulator:**
  - Added 8 universal declarative nodes: `.styled`, `.hoverOverlay` (zero-IPC host hover reveal), `.mediaArtwork` (static + opaque host motion artwork reference), `.mediaProgress` (zero-IPC scrubbable timeline), `.contextMenu`, `.link`, `.colorPicker`, and `.datePicker` with fluent modifiers and strict bounds/scheme validation.
  - Added full native `MacHooNodeRendererView` inside `MacHooSimulator` (`machoo-sim`) rendering live `activeSurfaces` across all 10 surface kinds alongside Media, Lyrics, Device, and Hotkey simulation triggers.
- **CLI Hardening, CRL Tooling, Testing & Polyglot Parity:**
  - Hardened `machoo-dev keygen --output` with POSIX `O_CREAT|O_EXCL|O_NOFOLLOW` mode `0600` atomic creation (closing the temp-file permission race), added `machoo-dev crl sign|verify`, added `--activation` / `--trigger` / `--idle-timeout` to `machoo-dev pack`, and added `--template widget|panel|settings|ondemand` + `--layout 5file` to `machoo-dev init`.
  - Completed `MockHostCapabilities` recording, stubs, and `simulate*` helpers across all v2.0/v2.1 capabilities and updated Python and TypeScript thin SDKs to wire `1.6.0`.

## 2.0.0

- **v1.2 Surfaces, Power Capabilities & Media Control v2:**
  - Added 4 new host surface slots: `.hudToast`, `.compactWing`, `.commandCenterTile`, and `.pinnedMiniWidget`, plus `MacHooFloatingSurfacePolicy` (draggable multi-display placement, compact/medium/large size presets, left/right edge stash + restore, visual card dialog anchoring, position preservation across patches/reloads) and opt-in `MacHooSurfaceHandoffPolicy`.
  - Added dynamic live Launcher search (`LauncherQueryEvent`, `LauncherDynamicResult` with optional `MacHooViewNode` preview pane, `LauncherQueryResultPayload`) and Notch Drag-to-Action contributions (`NotchDropActionContribution`).
  - Upgraded `MediaCapability` & `MediaPlaybackSnapshot` with stable `trackID`, clock anchor/rate + `discontinuitySequence`, Lossless/Dolby Atmos flags, control states, queue items, typed `MediaControlAction` + `MediaCommandRequest`/`MediaCommandResult` confirmed readback (with `.staleTrack` guard and zero auto-retry writes), and zero-IPC word-timed lyrics (`MediaLyricsSnapshot` + `.timedLyrics` node with romanization).
  - Added 8 default-deny Power Capabilities: `SecretsCapability` (scoped Keychain), `OAuthCapability` (OAuth2 PKCE), `HotkeyCapability` (centralized global hotkeys), `WindowControlCapability`, `FileDialogCapability`, `DevicesCapability`, `AIAssistCapability`, and `ExtensionIntentsCapability`.
- **v1.5 Ultra-Lightweight Runtime, Security Boundary & DX:**
  - Added `PluginActivationPolicy.onDemand(triggers:idleTimeoutSeconds:)` and `lifecycle.hibernateNotice` for 0 MB idle hibernation.
  - Added `MacHooSandboxProfile` deterministic macOS Seatbelt (SBPL) compiler derived strictly from `PluginManifest.permissions` and host paths, plus `ExtensionTelemetrySnapshot` / `ResourceBudgetPolicy` watchdog contracts.
  - Added zero-dependency declarative DX (`@MacHooSetting`, `@MacHooActionBuilder`, `@MacHooMCPToolBuilder`, `MacHooDeclarativePlugin`), wire-level stateful hot-reload (`reload.saveState` / `reload.restoreState`, capped at 64 KiB), `machoo-dev` `doctor` / `install` / `uninstall` / `logs` / `init --template`, `MacHooSimulator` v2 (Notchless mode, M6 OLED collision warning, interactive host-event controls), and `MacHooSnapshotRenderer.assertCameraKeepoutClearance`.
- **v2.0 Open Ecosystem:**
  - Added Ed25519-signed `ExtensionRevocationList` (CRL) with anti-rollback sequence verification, signed `ExtensionDeltaPatch` / `minHostVersion` store metadata, native `MacHooLocalizationTable` / `MacHooLocalizedText` / `.localizedText` BCP-47 resolution, official wire JSON Schema (`schemas/wire-protocol-v2.schema.json`), and zero-dependency polyglot thin clients for Python (`sdks/python/`) and TypeScript/Node/Bun (`sdks/typescript/`).

## 1.1.0

- **Modular `MacHooUI` Product:** Split `MacHooUI` into a standalone SwiftPM library target and product (`Sources/MacHooUI/`) re-exported automatically by `MacHooSDK` (`@_exported import MacHooUI`) with zero source breaks for existing plugins.
- **14 Rich Declarative UI v2 Nodes:** Added `.keyed`, `.liveTimer`, `.waveform`, `.activityRings`, `.appIcon`, `.filePreview`, `.grid`, `.segmented`, `.disclosure`, `.secureField`, `.textArea`, `.stepper`, `.markdown`, and `.copyableCode` with strict bounded validation (`MacHooUIValidationLimits`) and semantic `MacHooColorToken` support.
- **Atomic Keyed `surface.patch`:** Added `MacHooNodePatch`, `MacHooViewNode.applying(patches:)`, `SurfacePatchPayload`, and `SurfacePublishingCapability.patchSurface(_:)` so plugins can surgically update keyed subtrees over IPC without tearing down scroll position, focus, or surface incarnation.
- **Generic `MacHooTemplates`:** Added reusable high-level builders (`metricCard`, `mediaWidget`, `statusBanner`, `transferCard`, `quickActionGrid`, `settingsSection`, `verificationCodeCard`).
- **Complete Swift-DocC Coverage:** Updated all 57 Swift files across every product, example, and test suite with Apple-grade `///` Swift-DocC API documentation, `// MARK: -` navigation, and explicit technical invariant/safety notes.

## 1.0.1

- Added explicit typed `PluginPermission` cases for every declarative interactive host surface: `.expandedPanel`, `.lockScreenWidget`, `.settingsForm`, and `.floatingPopover`, ensuring `.machooext` manifests can request exact per-surface host grants cleanly under default-deny hosts.

## 1.0.0

- **Phase 1 — `MacHooUI` Declarative Native View Tree:** Added bounded, serializable `MacHooViewNode` AST and SwiftUI-style `@MacHooUIBuilder` DSL (`MacHooVStack`, `MacHooHStack`, `MacHooZStack`, `MacHooGlassCard`, `MacHooCameraRow`, `MacHooText`, `MacHooSymbol`, `MacHooBadge`, `MacHooProgress`, `MacHooGauge`, `MacHooSparkline`, `MacHooButton`, `MacHooToggle`, `MacHooSlider`, `MacHooPicker`, `MacHooTextField`, `MacHooDropZone`) plus `SurfaceUpsertPayload` / `SurfaceDismissPayload` for zero-relaunch live UI hot-reload.
- **Phase 2 — 9-Surface Platform:** Added `MacHooSurfaceKind` (`.expandedPanel`, `.shelfWidget`, `.menuBarExtra`, `.lockScreenWidget`, `.settingsForm`, `.floatingPopover`), `ShelfFileDropEvent` (scoped `dropToken`), `LauncherItemContribution`, `ActionRingItemContribution`, `MCPToolContribution`, `MCPToolInvocationEvent`, `MCPToolResultPayload`, and `ContributionSyncPayload`.
- **Phase 3 — Extended Host-Mediated Capabilities:** Added `ClipboardCapability` (concealed-filtered), `ActiveAppCapability` (read-only metadata, zero raw accessibility), `SystemStatsCapability`, `CalendarCapability`, `FocusCapability`, `AudioDeviceCapability`, `URLRouteCapability`, `ShortcutsCapability`, and `SurfacePublishingCapability`, plus corresponding `PluginPermission` cases and `MockHostCapabilities` simulation hooks.
- **Phase 4 — Signed Distribution & Extension Store:** Added CryptoKit Ed25519 signing/verification (`ExtensionPublisherKeyPair`, `ExtensionBundleSigner`, `ExtensionBundleVerifier`, `ExtensionSignatureEnvelope`), HTTPS-only `ExtensionStoreCatalog` / `ExtensionStoreListing`, and `machoo-dev` `keygen`, `sign`, and `verify-signature` commands.

## 0.2.1

- Replaced Swift 6.2-only `isolated deinit` with Swift 6.0-compatible `deinit` cleanup for full Xcode 16 / Swift 6.0+ and `macos-15` CI compatibility.

## 0.2.0

- Added host-multiplexed capability protocols (`SystemEventsCapability`, `NotificationBridgeCapability`, `TransferCapability`, `MediaCapability`, `WeatherCapability`, `VPNCapability`, `NetworkCapability`, `DriveCapability`, `SleepAssertionCapability`, `OverlayCapability`, `HapticsCapability`), request-bound `instanceToken`, mount-epoch `connectionToken`, live `AF_UNIX` IPC, `.machooext` bundler, `MacHooSimulator`, and `machoo-dev` CLI.

## 0.1.0

- Initial release with `MacHooPlugin`, `PluginManifest`, `NotchActivity`, `CameraCutoutMetrics`, `PluginStorage`, `MacHooWireMessage`, and `MacHooSDKTesting`.
