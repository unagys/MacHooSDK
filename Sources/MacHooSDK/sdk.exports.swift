import Foundation
@_exported import MacHooUI

// MARK: - SDK Namespace

/// Exposes top-level version, URL scheme, and default IPC socket constants for `MacHooSDK`.
public enum MacHooSDK {

    // MARK: - Version & Wire Constants

    /// The current semantic version of the SDK package.
    public static let version = "2.0.0"

    /// The default URL scheme used by `MacHooURLRoute` when no host scheme is specified.
    public static let defaultURLScheme = "machoo"

    /// The current wire protocol version spoken by this SDK release.
    public static let protocolVersion: MacHooProtocolVersion = .current

    // MARK: - IPC Environment & Socket Paths

    /// The environment variable overriding the local Unix domain socket path for out-of-process plugins.
    public static let socketPathEnvironmentKey = "MACHOO_IPC_SOCKET"

    /// The environment variable carrying the atomic state-handoff file path during live hot-reload.
    public static let reloadStateEnvironmentKey = "MACHOO_RELOAD_STATE_FILE"

    /// Computes the default per-user Unix domain socket path under `~/Library/Caches/dev.machoo/host.sock`.
    ///
    /// Returns the path from `socketPathEnvironmentKey` when set and non-empty; otherwise resolves
    /// the user's Caches directory, falling back to `NSTemporaryDirectory()`.
    public static var defaultSocketURL: URL {

        // Let tests and custom launchers point at a short scratch path before Darwin's 104-byte
        // sockaddr_un.sun_path limit turns long workspace directories into silent bind() failures.
        if let override = ProcessInfo.processInfo.environment[socketPathEnvironmentKey], !override.isEmpty {

            return URL(fileURLWithPath: override)

        }

        // WARNING: NSTemporaryDirectory() on macOS expands to a sprawling /var/folders/... path
        // that eats half of sun_path's 104-byte budget; it is strictly a last-resort fallback when
        // FileManager refuses to cough up the user's Caches directory.
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)

        return caches
            .appending(path: "dev.machoo", directoryHint: .isDirectory)
            .appending(path: "host.sock", directoryHint: .notDirectory)

    }

}
