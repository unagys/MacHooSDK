import Foundation

// MARK: - Plugin Reload Envelope

/// Wraps a serializable state snapshot captured before a live plugin hot-swap and handed to the replacement instance.
public struct PluginReloadEnvelope: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Identifies the plugin in reverse-DNS format that produced `payload`.
    public let pluginID: String

    /// Records the monotonically increasing reload generation assigned by the host or dev runner.
    public let generation: UInt64

    /// Records the timestamp when the reload snapshot was captured.
    public let capturedAt: Date

    /// Holds opaque plugin-defined state bytes returned by `MacHooPlugin.captureReloadState()`.
    public let payload: Data

    // MARK: - Initialization

    /// Creates a reload envelope.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the owning plugin.
    ///   - generation: Monotonically increasing reload generation counter.
    ///   - capturedAt: Timestamp when the snapshot was captured.
    ///   - payload: Opaque state bytes serialized by the plugin.
    public init(
        pluginID: String,
        generation: UInt64,
        capturedAt: Date = Date(),
        payload: Data
    ) {

        self.pluginID   = pluginID
        self.generation = generation
        self.capturedAt = capturedAt
        self.payload    = payload

    }

}

// MARK: - Plugin Hot-Swap Result

/// Summarizes the outcome after `MacHooRegistry.hotSwap(pluginID:with:)` replaces a live plugin in place.
public struct PluginHotSwapResult: Sendable, Hashable {

    // MARK: - Properties

    /// Identifies the swapped plugin in reverse-DNS format.
    public let pluginID: String

    /// Reports the new reload generation after the swap completed.
    public let generation: UInt64

    /// Indicates whether non-empty reload state was captured from the old instance and restored into the replacement.
    public let restoredState: Bool

    /// Reports the number of active activities published by the replacement plugin immediately after activation.
    public let activeActivityCount: Int

    // MARK: - Initialization

    /// Creates a hot-swap summary.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the swapped plugin.
    ///   - generation: New reload generation after the swap completed.
    ///   - restoredState: `true` if captured state was restored into the replacement instance.
    ///   - activeActivityCount: Number of active activities published right after activation.
    public init(
        pluginID: String,
        generation: UInt64,
        restoredState: Bool,
        activeActivityCount: Int
    ) {

        self.pluginID            = pluginID
        self.generation          = generation
        self.restoredState       = restoredState
        self.activeActivityCount = activeActivityCount

    }

}

// MARK: - Reload State Store

/// Provides an atomic file-based handoff store for preserving plugin state across out-of-process hot reloads.
public enum PluginReloadStateStore {

    // MARK: - Persistence

    /// Writes `envelope` atomically to `url` with user-only (`0600`) file permissions.
    ///
    /// - Parameters:
    ///   - envelope: Reload envelope to serialize and persist.
    ///   - url: Destination file URL for the handoff snapshot.
    /// - Throws: Encoding or filesystem errors if creating the directory, encoding JSON, or swapping files fails.
    public static func write(_ envelope: PluginReloadEnvelope, to url: URL) throws {

        // SAFETY: Stage inside a 0o700 sibling directory and tighten the temporary file to 0o600
        // before swapping into place. Plain Data.write(options: .atomic) honors the process umask
        // (usually 0644), which briefly exposes plugin state on disk before chmod runs; keeping the
        // temp file next to `url` also guarantees rename/replace stays on the same filesystem.
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(envelope)

        let temporary = directory.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: temporary, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)

        if FileManager.default.fileExists(atPath: url.path) {

            _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)

        } else {

            try FileManager.default.moveItem(at: temporary, to: url)

        }

    }

    /// Reads and validates a reload envelope for `expectedPluginID`, optionally deleting the handoff file.
    ///
    /// - Parameters:
    ///   - url: File URL of the persisted handoff snapshot.
    ///   - expectedPluginID: Reverse-DNS identifier that must match `envelope.pluginID`.
    ///   - consume: `true` to remove the handoff file after successful validation; `false` to preserve it.
    /// - Returns: The validated `PluginReloadEnvelope`, or `nil` when no file exists at `url`.
    /// - Throws: `MacHooError.reloadStateInvalid` if decoding fails or the plugin identifier does not match, or an I/O error if reading fails.
    public static func read(
        from url: URL,
        expectedPluginID: String,
        consume: Bool = true
    ) throws -> PluginReloadEnvelope? {

        guard FileManager.default.fileExists(atPath: url.path) else {

            return nil

        }

        let data    = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let envelope: PluginReloadEnvelope
        do {

            envelope = try decoder.decode(PluginReloadEnvelope.self, from: data)

        } catch {

            throw MacHooError.reloadStateInvalid(reason: error.localizedDescription)

        }

        // WARNING: Validate pluginID *before* consuming the file so a misrouted reader cannot
        // silently unlink another plugin's pending hot-reload snapshot.
        guard envelope.pluginID == expectedPluginID else {

            throw MacHooError.reloadStateInvalid(
                reason: "Expected reload state for '\(expectedPluginID)', found '\(envelope.pluginID)'."
            )

        }

        if consume {

            try? FileManager.default.removeItem(at: url)

        }

        return envelope

    }

}
