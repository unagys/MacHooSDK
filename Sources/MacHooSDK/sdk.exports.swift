import Foundation

/// Top-level version, URL scheme, and default IPC socket constants for `MacHooSDK`.
public enum MacHooSDK {

    /// Current semantic version of the SDK package.
    public static let version = "1.0.0"

    /// Default URL scheme used by `MacHooURLRoute` when no host scheme is specified.
    public static let defaultURLScheme = "machoo"

    /// Current wire protocol version spoken by this SDK release.
    public static let protocolVersion: MacHooProtocolVersion = .current

    /// Environment variable overriding the local Unix domain socket path for out-of-process plugins.
    public static let socketPathEnvironmentKey = "MACHOO_IPC_SOCKET"

    /// Environment variable carrying the atomic state-handoff file path during live hot-reload.
    public static let reloadStateEnvironmentKey = "MACHOO_RELOAD_STATE_FILE"

    /// Default per-user Unix domain socket path under `~/Library/Caches/dev.machoo/host.sock`.
    public static var defaultSocketURL: URL {

        if let override = ProcessInfo.processInfo.environment[socketPathEnvironmentKey], !override.isEmpty {

            return URL(fileURLWithPath: override)

        }

        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)

        return caches
            .appending(path: "dev.machoo", directoryHint: .isDirectory)
            .appending(path: "host.sock", directoryHint: .notDirectory)

    }

}
