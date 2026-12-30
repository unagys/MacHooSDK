import Foundation

/// Serializable snapshot captured before a live plugin hot-swap and handed to the replacement instance.
public struct PluginReloadEnvelope: Sendable, Hashable, Codable {

    /// Reverse-DNS identifier of the plugin that produced `payload`.
    public let pluginID: String

    /// Monotonically increasing reload generation assigned by the host or dev runner.
    public let generation: UInt64

    /// Timestamp when the reload snapshot was captured.
    public let capturedAt: Date

    /// Opaque plugin-defined state bytes returned by `MacHooPlugin.captureReloadState()`.
    public let payload: Data

    /// Creates a reload envelope.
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

/// Summary returned after `MacHooRegistry.hotSwap(pluginID:with:)` replaces a live plugin in place.
public struct PluginHotSwapResult: Sendable, Hashable {

    /// Identifier of the swapped plugin.
    public let pluginID: String

    /// New reload generation after the swap completed.
    public let generation: UInt64

    /// `true` when non-empty reload state was captured from the old instance and restored into the new one.
    public let restoredState: Bool

    /// Number of active activities published by the replacement plugin immediately after activation.
    public let activeActivityCount: Int

    /// Creates a hot-swap summary.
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

/// Atomic file-based handoff store for preserving plugin state across out-of-process hot-reloads.
public enum PluginReloadStateStore {

    /// Writes `envelope` atomically with user-only (`0600`) permissions.
    public static func write(_ envelope: PluginReloadEnvelope, to url: URL) throws {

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

    /// Reads and validates an envelope for `expectedPluginID`, optionally removing the handoff file.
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
