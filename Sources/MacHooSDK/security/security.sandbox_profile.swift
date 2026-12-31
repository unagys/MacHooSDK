import Foundation

// MARK: - Sandbox Profile Configuration

/// Encapsulates host-supplied runtime paths used to compile a least-privilege macOS Seatbelt profile.
public struct MacHooSandboxRequest: Sendable, Hashable {

    // MARK: - Properties

    /// Reverse-DNS identifier of the sandboxed plugin.
    public let pluginID: String

    /// Granted capability permissions translated into OS-level Seatbelt rules.
    public let grantedPermissions: Set<PluginPermission>

    /// Absolute path to the installed `.machooext` bundle directory (read/exec only).
    public let bundleDirectoryPath: String

    /// Absolute path to the plugin's private writable data directory.
    public let dataDirectoryPath: String

    /// Absolute path to the host's local Unix domain IPC socket.
    public let ipcSocketPath: String

    /// Optional read-only file paths explicitly authorized via host-issued leases.
    public let readOnlyLeasedPaths: [String]

    // MARK: - Lifecycle

    /// Creates a Seatbelt sandbox compilation request.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS plugin identifier.
    ///   - grantedPermissions: Effective permissions currently granted to the plugin.
    ///   - bundleDirectoryPath: Absolute path to the plugin bundle directory.
    ///   - dataDirectoryPath: Absolute path to the plugin's writable data directory.
    ///   - ipcSocketPath: Absolute path to the host IPC Unix domain socket.
    ///   - readOnlyLeasedPaths: Optional host-leased read-only file paths; defaults to `[]`.
    public init(
        pluginID: String,
        grantedPermissions: Set<PluginPermission>,
        bundleDirectoryPath: String,
        dataDirectoryPath: String,
        ipcSocketPath: String,
        readOnlyLeasedPaths: [String] = []
    ) {

        self.pluginID            = pluginID
        self.grantedPermissions  = grantedPermissions
        self.bundleDirectoryPath = bundleDirectoryPath
        self.dataDirectoryPath   = dataDirectoryPath
        self.ipcSocketPath       = ipcSocketPath
        self.readOnlyLeasedPaths = readOnlyLeasedPaths

    }

}

// MARK: - Compiled Seatbelt Profile

/// Represents a deterministic, default-deny macOS Seatbelt (SBPL) profile compiled for an out-of-process plugin.
public struct MacHooSandboxProfile: Sendable, Hashable {

    // MARK: - Properties

    /// Plugin identifier for which this profile was generated.
    public let pluginID: String

    /// Whether outbound network sockets are permitted by this profile.
    public let allowsOutboundNetwork: Bool

    /// Rendered SBPL source text ready to pass to `sandbox-exec -p`.
    public let sbplSource: String

    // MARK: - Compilation

    /// Compiles a strict default-deny SBPL profile derived exclusively from `request.grantedPermissions`.
    ///
    /// Guarantees:
    /// - `(deny default)` baseline with zero implicit access to `~/.ssh`, `~/.aws`, Keychains, or TCC databases.
    /// - Outbound network (`network-outbound`) is denied unless `.network` or `.oauth` is explicitly granted.
    /// - Read/execute access is restricted to macOS dyld/system frameworks, the plugin bundle, and explicit leases.
    /// - Write access is restricted strictly to the plugin's own `dataDirectoryPath` and the IPC Unix socket.
    /// - Arbitrary `process-exec` outside the plugin's own bundle executable is denied.
    ///
    /// - Parameter request: Validated paths and effective granted permissions for the plugin process.
    ///
    /// - Returns: A compiled `MacHooSandboxProfile`.
    ///
    /// - Throws: `MacHooError.invalidManifest(reason:)` if any path is relative or contains unsafe control characters.
    public static func compile(for request: MacHooSandboxRequest) throws(MacHooError) -> MacHooSandboxProfile {

        try PluginManifest.validatePluginID(request.pluginID)

        let bundleDir = try sanitizeSBPLPath(request.bundleDirectoryPath, field: "bundleDirectoryPath")
        let dataDir   = try sanitizeSBPLPath(request.dataDirectoryPath, field: "dataDirectoryPath")
        let socket    = try sanitizeSBPLPath(request.ipcSocketPath, field: "ipcSocketPath")

        var leased: [String] = []
        leased.reserveCapacity(request.readOnlyLeasedPaths.count)
        for path in request.readOnlyLeasedPaths {

            leased.append(try sanitizeSBPLPath(path, field: "readOnlyLeasedPath"))

        }

        let allowsNetwork = request.grantedPermissions.contains(.network)
            || request.grantedPermissions.contains(.oauth)

        // WARNING: SBPL rules are evaluated last-match-wins on macOS Seatbelt. Keep `(deny default)`
        // at the top and place explicit sensitive-path denies at the very bottom so no broader rule
        // can accidentally re-open `~/.ssh` or Keychains.
        var lines: [String] = [
            "(version 1)",
            "(deny default)",
            ";; Plugin: \(request.pluginID)",
            "(allow process-fork)",
            "(allow process-exec (subpath \"\(bundleDir)\"))",
            "(allow sysctl-read)",
            "(allow mach-lookup (global-name \"com.apple.system.logger\") (global-name \"com.apple.system.notification_center\"))",
            "(allow file-read-metadata)",
            "(allow file-read* (subpath \"/System/Library\") (subpath \"/usr/lib\") (subpath \"/usr/share\") (subpath \"/private/var/db/timezone\"))",
            "(allow file-read* (subpath \"\(bundleDir)\"))",
            "(allow file-read* file-write* (subpath \"\(dataDir)\"))",
            "(allow network-outbound (local unix-socket (path-literal \"\(socket)\")))",
            "(allow file-read* file-write* (literal \"\(socket)\"))"
        ]

        for leasedPath in leased.sorted() {

            lines.append("(allow file-read* (literal \"\(leasedPath)\"))")

        }

        if allowsNetwork {

            lines.append("(allow network-outbound (remote tcp) (remote udp))")
            lines.append("(allow mach-lookup (global-name \"com.apple.SystemConfiguration.DNSConfiguration\") (global-name \"com.apple.networkd\"))")

        } else {

            lines.append("(deny network-outbound (remote ip))")
            lines.append("(deny network-inbound)")

        }

        // Defense-in-depth hard denies on high-value user credential stores regardless of any future rule additions.
        lines.append("(deny file-read* file-write* (regex #\"^/Users/[^/]+/\\.ssh(/|$)\"))")
        lines.append("(deny file-read* file-write* (regex #\"^/Users/[^/]+/\\.aws(/|$)\"))")
        lines.append("(deny file-read* file-write* (regex #\"^/Users/[^/]+/\\.gnupg(/|$)\"))")
        lines.append("(deny file-read* file-write* (regex #\"^/Users/[^/]+/Library/Keychains(/|$)\"))")
        lines.append("(deny file-read* file-write* (regex #\"^/Users/[^/]+/Library/Application Support/com\\.apple\\.TCC(/|$)\"))")

        return MacHooSandboxProfile(
            pluginID: request.pluginID,
            allowsOutboundNetwork: allowsNetwork,
            sbplSource: lines.joined(separator: "\n") + "\n"
        )

    }

    // MARK: - Private Helpers

    private static func sanitizeSBPLPath(_ rawPath: String, field: String) throws(MacHooError) -> String {

        // SAFETY: Reject quotes, backslashes, parentheses, and ASCII control characters rather than
        // attempting shell/Lisp escaping so an untrusted path can NEVER break out of an SBPL string literal.
        guard rawPath.hasPrefix("/"), !rawPath.isEmpty, rawPath.count <= 1_024 else {

            throw .invalidManifest(reason: "Sandbox \(field) must be an absolute path under 1024 characters.")

        }
        for scalar in rawPath.unicodeScalars {

            if scalar.value < 0x20 || scalar.value == 0x7F
                || scalar == "\"" || scalar == "\\" || scalar == "(" || scalar == ")" || scalar == ";"
            {

                throw .invalidManifest(reason: "Sandbox \(field) contains forbidden SBPL character.")

            }

        }
        return URL(fileURLWithPath: rawPath).standardizedFileURL.path

    }

}
