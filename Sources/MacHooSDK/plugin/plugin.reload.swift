import Darwin
import Foundation

// MARK: - Plugin Reload Snapshot Kind

/// Distinguishes a graceful hot-reload handoff from an opt-in development crash-recovery checkpoint.
public enum PluginReloadSnapshotKind: String, Sendable, Hashable, Codable {

    /// Captured during an explicit graceful reload (`SIGUSR1` / `stop(preparingForReload: true)`).
    case handoff

    /// Captured after a confirmed activation, restore, or state update for opt-in dev crash recovery.
    case checkpoint

}

// MARK: - Plugin Reload Envelope

/// Wraps a serializable state snapshot captured before a live plugin hot-swap and handed to the replacement instance.
public struct PluginReloadEnvelope: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Identifies the plugin in reverse-DNS format that produced `payload`.
    public let pluginID: String

    /// Records the monotonically increasing reload generation assigned by the host or dev runner.
    public let generation: UInt64

    /// Optional supervisor lifetime. A restart or new installation receives a distinct identifier.
    public let epoch: UUID?

    /// Records the timestamp when the reload snapshot was captured.
    public let capturedAt: Date

    /// Holds opaque plugin-defined state bytes returned by `MacHooPlugin.captureReloadState()`.
    public let payload: Data

    /// Optional development session identifier scoping development-only checkpoints and handoffs.
    public let developmentSession: UUID?

    /// Distinguishes graceful handoffs (`nil` / `.handoff`) from opt-in dev checkpoints (`.checkpoint`).
    public let kind: PluginReloadSnapshotKind?

    /// Resolved snapshot kind, defaulting legacy envelopes without `kind` to `.handoff`.
    public var snapshotKind: PluginReloadSnapshotKind { kind ?? .handoff }

    // MARK: - Initialization

    /// Creates a reload envelope.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the owning plugin.
    ///   - generation: Monotonically increasing reload generation counter.
    ///   - epoch: Optional supervisor lifetime identifier.
    ///   - capturedAt: Timestamp when the snapshot was captured.
    ///   - payload: Opaque state bytes serialized by the plugin.
    ///   - developmentSession: Optional development session identifier scoping dev-only recovery.
    ///   - kind: Optional snapshot kind (`nil` preserves legacy `.handoff` encoding).
    public init(
        pluginID: String,
        generation: UInt64,
        epoch: UUID? = nil,
        capturedAt: Date = Date(),
        payload: Data,
        developmentSession: UUID? = nil,
        kind: PluginReloadSnapshotKind? = nil
    ) {

        self.pluginID           = pluginID
        self.generation         = generation
        self.epoch              = epoch
        self.capturedAt         = capturedAt
        self.payload            = payload
        self.developmentSession = developmentSession
        self.kind               = kind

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

    /// Environment variable carrying the private dev-session checkpoint file path.
    public static let checkpointEnvironmentKey = "MACHOO_RELOAD_CHECKPOINT_FILE"

    /// Environment variable set to `"1"` by the dev supervisor only when restarting after an unexpected exit.
    public static let checkpointReplayEnvironmentKey = "MACHOO_RELOAD_CHECKPOINT_REPLAY"

    // Legacy JSON encoders can escape every slash in a base64 string.
    private static let maxFileBytes = 8 * ((ReloadStatePayload.maxStateBytes + 2) / 3) + 4_096

    /// Identifies exactly the snapshot that was validated before activation.
    struct Pending {

        let envelope: PluginReloadEnvelope
        let url: URL
        let device: dev_t
        let inode: ino_t

        func consume() throws {

            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_dev == device, info.st_ino == inode else {

                throw MacHooError.reloadStateInvalid(reason: "The handoff changed during activation.")

            }
            guard unlink(url.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }

        }

    }

    // MARK: - Persistence

    /// Writes `envelope` atomically to `url` with user-only (`0600`) file permissions.
    ///
    /// - Parameters:
    ///   - envelope: Reload envelope to serialize and persist.
    ///   - url: Destination file URL for the handoff snapshot.
    /// - Throws: Encoding or filesystem errors if creating the directory, encoding JSON, or swapping files fails.
    public static func write(_ envelope: PluginReloadEnvelope, to url: URL) throws {

        guard url.isFileURL, envelope.payload.count <= ReloadStatePayload.maxStateBytes,
            envelope.pluginID.utf8.count <= 512
        else { throw MacHooError.reloadStateInvalid(reason: "Invalid handoff URL, identifier or payload size.") }
        try PluginManifest.validatePluginID(envelope.pluginID)
        let directory = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.withoutEscapingSlashes]
        let data = try encoder.encode(envelope)

        let temporary = directory.appending(path: ".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        // SAFETY: Set the mode at creation. A post-write chmod leaves a window with umask-based permissions.
        let fd = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        do {

            try file.write(contentsOf: data)
            try file.close()
            guard rename(temporary.path, url.path) == 0 else { throw POSIXError(.init(rawValue: errno) ?? .EIO) }

        } catch {

            _ = unlink(temporary.path)
            throw error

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

        guard let pending = try load(from: url, expectedPluginID: expectedPluginID) else { return nil }
        if consume { try pending.consume() }
        return pending.envelope

    }

    /// Reads and validates a development-only crash-recovery checkpoint, optionally consuming it.
    ///
    /// Rejects legacy/handoff envelopes, wrong plugin identifiers, mismatched supervisor epochs,
    /// mismatched development sessions, and mismatched generations without unlinking the file.
    ///
    /// - Parameters:
    ///   - url: File URL of the private development checkpoint.
    ///   - expectedPluginID: Reverse-DNS identifier that must match `envelope.pluginID`.
    ///   - expectedGeneration: Exact confirmed predecessor generation expected by the restarting runner.
    ///   - expectedEpoch: Active supervisor epoch identifier.
    ///   - expectedDevelopmentSession: Active development session identifier.
    ///   - consume: `true` to unlink the checkpoint file after validation succeeds; `false` to preserve it.
    /// - Returns: The validated checkpoint `PluginReloadEnvelope`, or `nil` when no file exists at `url`.
    /// - Throws: `MacHooError.reloadStateInvalid` when validation fails, or an I/O error if unlinking fails.
    public static func readCheckpoint(
        from url: URL,
        expectedPluginID: String,
        expectedGeneration: UInt64,
        expectedEpoch: UUID,
        expectedDevelopmentSession: UUID,
        consume: Bool = true
    ) throws -> PluginReloadEnvelope? {

        guard let pending = try loadCheckpoint(
            from: url,
            expectedPluginID: expectedPluginID,
            expectedGeneration: expectedGeneration,
            expectedEpoch: expectedEpoch,
            expectedDevelopmentSession: expectedDevelopmentSession
        ) else { return nil }
        if consume { try pending.consume() }
        return pending.envelope

    }

    static func loadCheckpoint(
        from url: URL,
        expectedPluginID: String,
        expectedGeneration: UInt64,
        expectedEpoch: UUID,
        expectedDevelopmentSession: UUID,
        ignoringForeignEpoch: Bool = false
    ) throws -> Pending? {

        guard let pending = try load(from: url, expectedPluginID: expectedPluginID) else { return nil }
        let envelope = pending.envelope

        guard envelope.kind == .checkpoint else {

            throw MacHooError.reloadStateInvalid(reason: "Expected a development checkpoint envelope.")

        }
        guard envelope.epoch == expectedEpoch else {

            if ignoringForeignEpoch { return nil }
            throw MacHooError.reloadStateInvalid(reason: "Checkpoint belongs to a different supervisor epoch.")

        }
        guard envelope.developmentSession == expectedDevelopmentSession else {

            throw MacHooError.reloadStateInvalid(reason: "Checkpoint belongs to a different development session.")

        }
        guard envelope.generation == expectedGeneration else {

            throw MacHooError.reloadStateInvalid(reason: "Checkpoint belongs to a different generation.")

        }
        return pending

    }

    static func removeOwnedCheckpoint(
        at url: URL,
        expectedPluginID: String,
        expectedGeneration: UInt64,
        expectedEpoch: UUID,
        expectedDevelopmentSession: UUID
    ) {

        guard let pending = try? load(from: url, expectedPluginID: expectedPluginID) else { return }
        let envelope = pending.envelope
        guard envelope.kind == .checkpoint,
              envelope.generation == expectedGeneration,
              envelope.epoch == expectedEpoch,
              envelope.developmentSession == expectedDevelopmentSession
        else { return }
        try? pending.consume()

    }

    static func load(from url: URL, expectedPluginID: String) throws -> Pending? {

        guard url.isFileURL else { throw MacHooError.reloadStateInvalid(reason: "Expected a local handoff file.") }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {

            if errno == ENOENT { return nil }
            throw MacHooError.reloadStateInvalid(reason: "Cannot open the reload state file.")

        }
        let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
            info.st_uid == geteuid(), info.st_nlink == 1, info.st_size > 0, info.st_size <= maxFileBytes,
            let data = try file.read(upToCount: maxFileBytes + 1), data.count == info.st_size
        else {

            throw MacHooError.reloadStateInvalid(reason: "Expected a bounded, owned regular file.")

        }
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

        // Legacy handoffs may predate private checkpoint permissions.
        if envelope.kind == .checkpoint && (info.st_mode & 0o777) != 0o600 {

            throw MacHooError.reloadStateInvalid(reason: "Expected a private checkpoint file with mode 0600.")

        }
        guard envelope.payload.count <= ReloadStatePayload.maxStateBytes else {

            throw MacHooError.reloadStateInvalid(reason: "Reload state exceeded 64 KiB.")

        }
        return Pending(envelope: envelope, url: url, device: info.st_dev, inode: info.st_ino)

    }

}
