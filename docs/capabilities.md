# Host Capabilities

Rather than allowing every plugin to install duplicate global OS monitors or polling timers, hosts expose shared, read/command capabilities through `MacHooHostContext.capabilities`:

| Capability | Purpose |
| --- | --- |
| `system` (`SystemEventsCapability`) | Caps Lock transitions, screen lock/unlock, display sleep, battery & Low Power Mode snapshots |
| `notifications` (`NotificationBridgeCapability`) | Interactive request cards (`NotificationRequestEvent` with optional host-issued `instanceToken`) and safe mediated responses (`respond(to:instanceToken:actionID:)`) |
| `transfer` (`TransferCapability`) | Outbound share progress and safe file reveal in Finder |
| `media` (`MediaCapability`) | Now-playing snapshot and playback transport commands |
| `weather` (`WeatherCapability`) | Weather snapshot updates |
| `vpn` (`VPNCapability`) | VPN connection snapshots and refresh command |
| `network` (`NetworkCapability`) | Active network interface, reachability, and SSID/name |
| `drives` (`DriveCapability`) | External volume mount/eject events (`MountedDriveEvent` with optional mount-epoch `connectionToken`) and token/UUID-verified `ejectDrive(volumeUUID:connectionToken:)` |
| `sleepAssertion` (`SleepAssertionCapability`) | Display/system stay-awake assertions with automatic host cleanup |
| `overlay` (`OverlayCapability`) | Fullscreen and floating overlay surface lifecycle (e.g. lock overlays, HUDs) |
| `haptics` (`HapticsCapability`) | Subtle/success/warning/error haptic feedback |

All event streams use `MacHooSignal<Value>`, returning an owned `MacHooSubscription` with idempotent `disconnect()` and automatic disconnect on deinitialization.
