# Changelog

## 0.2.0

- Added host-multiplexed capability protocols (`SystemEventsCapability`, `NotificationBridgeCapability`, `TransferCapability`, `MediaCapability`, `WeatherCapability`, `VPNCapability`, `NetworkCapability`, `DriveCapability`, `SleepAssertionCapability`, `OverlayCapability`, `HapticsCapability`) and multicast `MacHooSignal` / `MacHooSubscription`.
- Added request-bound `instanceToken` on `NotificationRequestEvent` / `NotificationBridgeCapability.respond(to:instanceToken:actionID:)` and mount-epoch `connectionToken` on `MountedDriveEvent` / `DriveCapability.ejectDrive(volumeUUID:connectionToken:)`.
- Added live stateful hot-reload (`MacHooRegistry.hotSwap`, `PluginReloadEnvelope`, `PluginReloadStateStore`, `MacHooDynamicBundleLoader`, and flicker-free `reload.notice` IPC coordination).
- Added real same-user `AF_UNIX` NDJSON `MacHooIPCServer`, `MacHooIPCClient`, and `MacHooOutOfProcessRunner`.
- Added `.machooext` bundle manifest, self-launching `arguments`, SHA-256 packer, and validator (`ExtensionBundleManifest`, `ExtensionBundleTool`).
- Added `MacHooSimulator` (`MacHooNotchPreview`, `MacHooSimulatorView`, `machoo-sim` executable) and `machoo-dev` CLI (`dev`, `pack`, `validate`, `test`, `status`, `init`).
- Added `MacHooSDKTesting` `MockHostCapabilities`, `MockClock`, and 2× `MacHooSnapshotRenderer` with `isCameraKeepoutClear`.
- Replaced `@Entry` macro with standard `EnvironmentKey` for seamless CommandLineTools and Xcode compatibility.

## 0.1.0

- Initial release with `MacHooPlugin`, `PluginManifest`, `NotchActivity`, `CameraCutoutMetrics`, `PluginStorage`, `MacHooWireMessage`, and `MacHooSDKTesting`.
