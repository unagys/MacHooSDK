# MacHooSDK Architecture

`MacHooSDK` decouples notch, Dynamic Island, and overlay plugins from any host application through two clean contracts:

1. **Compile-Time SwiftPM Modules (`MacHooPlugin` + `MacHooRegistry`)**
   - First-party or statically embedded plugins compile directly into the host binary with zero extra process overhead.
   - Supports in-process stateful hot-swapping via `MacHooRegistry.hotSwap(pluginID:with:)` and `MacHooDynamicBundleLoader`.

2. **Out-of-Process Runtime Plugins (`MacHooIPCServer` + `MacHooOutOfProcessRunner`)**
   - Third-party extensions and fast local development runners execute in their own process and communicate over a same-user Unix domain socket (`AF_UNIX`, `0600`, `getpeereid` verified) using versioned NDJSON frames.
   - The host app owns native surface rendering, camera cutout keepout geometry (`CameraCutoutMetrics`), OS permissions, and energy/memory budgets.

## Zero-Dependency Design

`MacHooSDK` depends solely on Apple system frameworks (`Foundation`, `SwiftUI`, `CryptoKit`, and POSIX `Darwin` sockets). No third-party packages are required.
