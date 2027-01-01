import Darwin
import Dispatch
import Foundation
import Observation

// MARK: - Transport Constants & Types

/// Defines the maximum newline-delimited JSON (NDJSON) frame size accepted over local IPC (1 MiB).
public let macHooMaxIPCFrameBytes = 1_048_576

/// Represents metadata about an authenticated out-of-process plugin client currently connected to `MacHooIPCServer`.
public struct ConnectedIPCPlugin: Sendable, Hashable, Identifiable {

    // MARK: - Properties

    /// The reverse-DNS identifier declared in the client's handshake.
    public let pluginID: String

    /// The display name reported by the external plugin client.
    public let clientName: String

    /// The semantic version reported by the external plugin client.
    public let clientVersion: String

    /// The capability permissions requested during handshake.
    public let requestedPermissions: [PluginPermission]

    /// Kernel-reported PID. Never derived from a client-provided identity.
    public let processID: Int32?

    /// The launch generation negotiated on this socket, when supported.
    public let launchGeneration: UInt64?

    /// Client protocol version accepted during handshake.
    public let protocolVersion: MacHooProtocolVersion

    /// The last host decision, or nil if no decision has been provided for this connection.
    public let grantedPermissions: Set<PluginPermission>?

    /// True after this connection has confirmed activation and before it starts handoff.
    public let isReady: Bool

    /// The timestamp when the server accepted this client's socket connection.
    public let connectedAt: Date

    /// The stable identifier matching `pluginID`.
    public var id: String { pluginID }

}

// MARK: - Local Unix Domain Socket Server

/// Hosts out-of-process `MacHooSDK` plugins over an event-driven local Unix domain socket (`AF_UNIX`).
///
/// Enforces same-user peer credentials (`getpeereid`), user-only socket permissions (`0600`),
/// bounded frame sizes, zero idle polling (`DispatchSourceRead`), and flicker-free hot-reload
/// grace windows when a plugin swaps processes.
@MainActor
@Observable
public final class MacHooIPCServer {

    // MARK: - Observable State

    /// The live activities published by connected out-of-process plugins, sorted by priority and recency.
    public private(set) var activeActivities: [NotchActivity] = []

    /// The connected plugin clients that completed a valid wire handshake.
    public private(set) var connectedPlugins: [ConnectedIPCPlugin] = []

    /// Optional permission provider for a local host. A nil result preserves legacy permission semantics.
    @ObservationIgnored
    public var resolvePermissions: (@MainActor (HandshakePayload) -> Set<PluginPermission>?)?

    /// Fires once for each activated connection, after its ready acknowledgement has been sent.
    @ObservationIgnored
    public var onClientReady: (@MainActor (_ pluginID: String) -> Void)?

    /// The monotonically incremented counter bumped whenever a plugin hot-reloads or mutates a surface or activity.
    public private(set) var reloadGeneration: UInt64 = 0

    /// The live declarative `MacHooUI` surfaces published by connected plugins.
    public private(set) var activeSurfaces: [SurfaceUpsertPayload] = []

    /// The registered Launcher, Action Ring, and MCP contributions keyed by plugin identifier.
    public private(set) var contributionsByPlugin: [String: ContributionSyncPayload] = [:]

    // MARK: - Configuration & Callbacks

    /// The filesystem URL of the bound Unix domain socket.
    public let socketURL: URL

    /// Emits whenever `activeActivities` changes.
    @ObservationIgnored
    public let onActivitiesChanged = MacHooSignal<[NotchActivity]>()

    /// Invoked when a connected plugin requests a host capability action.
    @ObservationIgnored
    public var onCapabilityRequest: (@MainActor (CapabilityRequestPayload) async throws -> Void)?

    /// Optional request-response capability handler returning a structured `CapabilityResponsePayload`.
    /// When set, the server transmits `capability.response` back to the requesting client instead of a bare `ack`.
    @ObservationIgnored
    public var onCapabilityRequestWithResponse: (@MainActor (String, CapabilityRequestPayload) async throws -> CapabilityResponsePayload)?

    /// Invoked when a connected plugin sends an outbound `PluginAction`.
    @ObservationIgnored
    public var onPluginAction: (@MainActor (PluginAction) async throws -> Void)?

    /// Invoked when a connected plugin returns an MCP tool result.
    @ObservationIgnored
    public var onMCPResult: (@MainActor (MCPToolResultPayload) async throws -> Void)?

    /// Invoked when a connected plugin returns dynamic Launcher query results.
    @ObservationIgnored
    public var onLauncherResult: (@MainActor (LauncherQueryResultPayload) async throws -> Void)?

    /// Invoked when a connected plugin returns an inter-extension intent result.
    @ObservationIgnored
    public var onExtensionIntentResult: (@MainActor (ExtensionIntentResult) async throws -> Void)?

    // MARK: - Private Storage

    @ObservationIgnored private var surfacesByKey: [String: SurfaceUpsertPayload] = [:]
    private struct SavedState {

        let peer: pid_t
        let payload: ReloadStatePayload
        let expires: ContinuousClock.Instant

    }

    @ObservationIgnored private var pendingReloadStateByPlugin: [String: SavedState] = [:]
    @ObservationIgnored private let codec: MacHooWireCodec
    // SAFETY: `deinit` is nonisolated on macOS 14 targets, so teardown handles opt out of actor
    // checking. Sound exclusively because ARC guarantees no concurrent callers survive into `deinit`,
    // and every DispatchSource handler captures `[weak self]`.
    @ObservationIgnored private nonisolated(unsafe) var listenFD: Int32 = -1
    @ObservationIgnored private nonisolated(unsafe) var boundSocket: SocketIdentity?
    @ObservationIgnored private nonisolated(unsafe) var acceptSource: DispatchSourceRead?
    @ObservationIgnored private nonisolated(unsafe) var clients: [Int32: ClientConnection] = [:]
    @ObservationIgnored private var activitiesByQualifiedID: [String: NotchActivity] = [:]
    @ObservationIgnored private nonisolated(unsafe) var pendingReloadCleanup: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var preparingReloadPlugins: Set<String> = []

    // MARK: - Lifecycle

    /// Creates a local Unix domain socket IPC server.
    ///
    /// - Parameters:
    ///   - socketURL: The filesystem path where the Unix domain socket will be bound; defaults to `MacHooSDK.defaultSocketURL`.
    ///   - protocolVersion: The host wire protocol version enforced during decoding; defaults to `.current`.
    public init(
        socketURL: URL = MacHooSDK.defaultSocketURL,
        protocolVersion: MacHooProtocolVersion = .current
    ) {

        self.socketURL = socketURL
        self.codec     = MacHooWireCodec(hostVersion: protocolVersion)

    }

    deinit {

        for task in pendingReloadCleanup.values {

            task.cancel()

        }
        for client in clients.values {

            client.writeSource?.cancel()
            client.source.cancel()

        }

        // WARNING: Never `close()` an fd while a `DispatchSourceRead` still owns it. Canceling the
        // source delegates `close()` to its cancel handler; closing early lets Darwin recycle the
        // integer descriptor underneath libdispatch and corrupt an unrelated open file or socket.
        if let source = acceptSource {

            source.cancel()

        } else if listenFD >= 0 {

            close(listenFD)

        }

        boundSocket?.unlinkIfOwned(socketURL)

    }

    // MARK: - Public API

    /// Indicates whether the server is actively listening on `socketURL`.
    public var isRunning: Bool { listenFD >= 0 }

    /// Binds `socketURL` with user-only permissions and begins accepting same-user local IPC clients.
    ///
    /// Calling `start()` while already running is a no-op.
    ///
    /// - Throws: `MacHooError.ipcTransportFailed` if directory creation, stale socket checks,
    ///   socket binding, or listening fails.
    public func start() throws {

        guard listenFD < 0 else { return }

        let directory = socketURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)

        // Darwin caps `sockaddr_un.sun_path` at 104 bytes including the trailing NUL; `utf8CString`
        // already appends that NUL, so `<= maxLength` proves the copy below cannot overrun.
        let pathBytes = socketURL.path.utf8CString
        let maxLength = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count <= maxLength else {

            throw MacHooError.ipcTransportFailed(reason: "Socket path exceeds Unix domain limit (\(maxLength) bytes).")

        }

        // SAFETY: Both buffers are scoped to this closure and `pathBytes.count <= maxLength` was
        // just verified, so copying into the fixed-size `sun_path` C tuple cannot overflow.
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            pathBytes.withUnsafeBytes { source in
                buffer.copyMemory(from: source)
            }
        }

        try removeStaleSocketIfPresent(at: socketURL, address: &address)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {

            throw MacHooError.ipcTransportFailed(reason: "socket() failed: \(String(cString: strerror(errno)))")

        }
        configureNonBlocking(fd)

        // SAFETY: POSIX `bind(2)` demands a generic `sockaddr *` for every address family; rebinding
        // `sockaddr_un` to `sockaddr` is strictly scoped to the syscall and passes the full struct size.
        let bindResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        guard bindResult == 0 else {

            let message = String(cString: strerror(errno))
            close(fd)
            throw MacHooError.ipcTransportFailed(reason: "bind(\(socketURL.path)) failed: \(message)")

        }

        guard let identity = SocketIdentity(socketURL) else {

            close(fd)
            throw MacHooError.ipcTransportFailed(reason: "Cannot identify bound socket.")

        }
        guard chmod(socketURL.path, 0o600) == 0, Darwin.listen(fd, 16) == 0 else {

            let message = String(cString: strerror(errno))
            close(fd)
            identity.unlinkIfOwned(socketURL)
            throw MacHooError.ipcTransportFailed(reason: "Cannot listen on a private socket: \(message)")

        }
        boundSocket = identity

        listenFD = fd

        // SAFETY: Scheduling on `.main` guarantees the handler runs on the main queue backing
        // `@MainActor`, making `MainActor.assumeIsolated` sound without spawning a Task per accept.
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.acceptPendingClients() }
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }
        source.resume()
        acceptSource = source

    }

    /// Stops accepting clients, closes every open connection, clears published state, and unlinks `socketURL`.
    public func stop() {

        for task in pendingReloadCleanup.values {

            task.cancel()

        }
        pendingReloadCleanup.removeAll()
        preparingReloadPlugins.removeAll()
        pendingReloadStateByPlugin.removeAll()

        let existingFDs = Array(clients.keys)
        for fd in existingFDs {

            closeClient(fd: fd, preserveDuringReload: false)

        }

        if let source = acceptSource {

            acceptSource = nil
            listenFD     = -1
            source.cancel()

        } else if listenFD >= 0 {

            close(listenFD)
            listenFD = -1

        }

        boundSocket?.unlinkIfOwned(socketURL)
        boundSocket = nil
        surfacesByKey.removeAll()
        activeSurfaces.removeAll()
        contributionsByPlugin.removeAll()

        if !activitiesByQualifiedID.isEmpty {

            activitiesByQualifiedID.removeAll()
            refreshActiveActivities()

        }

        refreshConnectedPlugins()

    }

    /// Updates only a negotiated session. A client declaration can narrow the decision but never expand it.
    @discardableResult
    public func setGrantedPermissions(_ permissions: Set<PluginPermission>, for pluginID: String) -> Bool {

        guard let client = clients.values.first(where: { $0.pluginID == pluginID }),
            client.reportsPermissions
        else { return false }
        var declared = Set(client.requestedPermissions)
        if declared.contains(.mediaControl) { declared.insert(.mediaRead) }
        let granted = permissions.intersection(declared)
        guard let event = try? HostEventPayload.encode(
            kind: .permissionsChanged, value: PermissionUpdate(granted: granted.map(\.rawValue).sorted()),
            targetPluginID: pluginID
        ) else { return false }
        client.grantedPermissions = granted
        removeIneligibleBindings(for: pluginID, keeping: client)
        refreshConnectedPlugins()
        broadcastEvent(event)
        return true

    }

    /// Broadcasts a host capability event to authenticated clients matching the target and live grant.
    ///
    /// - Parameter event: The JSON-encoded host capability event payload to transmit.
    public func broadcastEvent(_ event: HostEventPayload) {

        var frames: [MacHooProtocolVersion: Data] = [:]

        for client in clients.values {

            guard let pluginID = client.pluginID else { continue }
            if let target = event.targetPluginID, target != pluginID { continue }
            if event.kind == .permissionsChanged, !client.reportsPermissions { continue }
            if event.kind == .sleepAssertionChanged {

                guard event.targetPluginID == pluginID, client.reportsSleepAssertions,
                      client.grantedPermissions?.contains(.sleepAssertion) == true else { continue }

            }
            if let grants = client.grantedPermissions, !event.kind.isAllowed(by: grants) { continue }
            let version = client.protocolVersion
            if frames[version] == nil {

                frames[version] = try? codec.encodeLine(.init(protocolVersion: version, payload: .hostEvent(event)))

            }
            guard let frame = frames[version] else { continue }
            writeFrame(frame, to: client.fd)

        }

    }

    /// Sends a user-triggered `PluginAction` from the host UI to the owning out-of-process plugin.
    ///
    /// - Parameter action: The action payload addressed to `action.pluginID`.
    ///
    /// - Returns: `true` if the frame wrote cleanly to at least one connected client for `action.pluginID`;
    ///   otherwise `false`.
    @discardableResult
    public func sendAction(_ action: PluginAction) -> Bool {

        var delivered = false
        for client in clients.values where client.pluginID == action.pluginID {

            let message = MacHooWireMessage(
                protocolVersion: client.protocolVersion, payload: .pluginAction(PluginActionPayload(action: action))
            )
            guard let frame = try? codec.encodeLine(message) else { continue }
            if writeFrame(frame, to: client.fd) {

                delivered = true

            }

        }

        return delivered

    }

    /// Returns `true` when an out-of-process plugin with `pluginID` is currently connected or within
    /// a hot-reload grace window.
    ///
    /// - Parameter pluginID: The reverse-DNS plugin identifier to check.
    ///
    /// - Returns: `true` if a live connection or active reload grace period exists for `pluginID`.
    public func isPluginConnected(_ pluginID: String) -> Bool {

        clients.values.contains { $0.pluginID == pluginID } || preparingReloadPlugins.contains(pluginID)

    }

    // MARK: - Private Socket Handling

    private func acceptPendingClients() {

        guard listenFD >= 0 else { return }

        // Drain the entire listen backlog until EAGAIN; DispatchSource coalesces notifications, so
        // accepting only one peer per callback strands concurrent connects until another arrives.
        while true {

            var peerAddress = sockaddr_un()
            var length      = socklen_t(MemoryLayout<sockaddr_un>.size)
            // SAFETY: Rebinding `sockaddr_un` to `sockaddr` satisfies POSIX `accept(2)` for this call only.
            let clientFD    = withUnsafeMutablePointer(to: &peerAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &length)
                }
            }

            if clientFD < 0 {

                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR { break }
                break

            }

            // Kernel-verified peer credential check: reject any process not running under our own
            // effective UID before reading a single byte off the wire.
            var peerUID: uid_t = 0
            var peerGID: gid_t = 0
            guard getpeereid(clientFD, &peerUID, &peerGID) == 0, peerUID == geteuid() else {

                close(clientFD)
                continue

            }

            configureNonBlocking(clientFD)

            let source = DispatchSource.makeReadSource(fileDescriptor: clientFD, queue: .main)
            let conn   = ClientConnection(fd: clientFD, source: source)
            clients[clientFD] = conn

            source.setEventHandler { [weak self] in
                MainActor.assumeIsolated { self?.readFromClient(fd: clientFD) }
            }
            source.setCancelHandler { [clientFD] in
                close(clientFD)
            }
            source.resume()

        }

    }

    private func readFromClient(fd: Int32) {

        guard let conn = clients[fd] else { return }

        var chunk = [UInt8](repeating: 0, count: 16_384)
        while true {

            let count = Darwin.read(fd, &chunk, chunk.count)
            if count > 0 {

                conn.buffer.append(contentsOf: chunk[0..<count])
                // Hard-cap buffered bytes before a newline-free client can OOM the host process.
                if conn.buffer.count > macHooMaxIPCFrameBytes {

                    sendError(
                        to: fd,
                        inReplyTo: nil,
                        code: .invalidPayload,
                        message: "Frame exceeded \(macHooMaxIPCFrameBytes) byte limit."
                    )
                    closeClient(fd: fd, preserveDuringReload: false)
                    return

                }

                drainLines(from: conn)
                // Re-check liveness: a handshake or fatal error inside `drainLines` may have closed `fd`.
                if clients[fd] == nil { return }

            } else if count == 0 {

                let preserve = conn.pluginID.map { preparingReloadPlugins.contains($0) } ?? false
                closeClient(fd: fd, preserveDuringReload: preserve)
                return

            } else {

                if errno == EAGAIN || errno == EWOULDBLOCK { break }
                if errno == EINTR { continue }
                closeClient(fd: fd, preserveDuringReload: false)
                return

            }

        }

    }

    private func drainLines(from conn: ClientConnection) {

        while let newlineIndex = conn.buffer.firstIndex(of: 0x0A) {

            let line = Data(conn.buffer[..<newlineIndex])
            conn.buffer.removeSubrange(...newlineIndex)

            if line.isEmpty { continue }
            handleFrame(line, from: conn)

            if clients[conn.fd] == nil { return }

        }

    }

    private func handleFrame(_ line: Data, from conn: ClientConnection) {

        let message: MacHooWireMessage
        var replyID: String?
        do {

            message = try codec.decode(line, validateVersion: true)
            replyID = message.requestID
            if conn.pluginID == nil {

                conn.protocolVersion = message.protocolVersion

            } else if conn.protocolVersion != message.protocolVersion {

                throw MacHooError.unsupportedProtocolVersion(
                    received: message.protocolVersion, supported: conn.protocolVersion
                )

            }
            try message.validate()

        } catch let error as MacHooError {

            let code: WireErrorCode
            switch error {
            case .unsupportedProtocolVersion:
                code = .unsupportedVersion
            default:
                code = .invalidPayload
            }
            sendError(to: conn.fd, inReplyTo: replyID, code: code, message: error.localizedDescription)
            return

        } catch {

            sendError(to: conn.fd, inReplyTo: nil, code: .invalidPayload, message: error.localizedDescription)
            return

        }

        switch message.payload {
        case .handshake(let handshake):
            guard conn.pluginID == nil else {

                sendError(to: conn.fd, inReplyTo: message.requestID, code: .invalidPayload,
                          message: "A connection can only handshake once.")
                return

            }
            guard !clients.values.contains(where: {

                $0.pluginID == handshake.pluginID && $0.launchGeneration != nil && !$0.prepared

            }) else {

                sendError(to: conn.fd, inReplyTo: message.requestID, code: .unauthorizedPlugin,
                          message: "Another instance is still active.")
                return

            }
            // Evict any superseded socket holding the same pluginID with `preserveDuringReload: true`
            // so the incoming hot-swap process takes over ownership without flickering active visuals.
            for (otherFD, other) in clients where otherFD != conn.fd && other.pluginID == handshake.pluginID {

                closeClient(fd: otherFD, preserveDuringReload: true)

            }

            conn.pluginID             = handshake.pluginID
            conn.clientName           = handshake.clientName
            conn.clientVersion        = handshake.clientVersion
            conn.requestedPermissions = handshake.requestedPermissions
            conn.launchGeneration     = handshake.reloadGeneration
            conn.protocolVersion      = message.protocolVersion
            conn.reportsPermissions   = handshake.additionalEvents?.contains(.permissionsChanged) == true
            conn.reportsSleepAssertions = handshake.sleepAssertionEvents == true
                && message.protocolVersion.major == 1 && message.protocolVersion.minor >= 8

            pendingReloadCleanup[handshake.pluginID]?.cancel()
            pendingReloadCleanup.removeValue(forKey: handshake.pluginID)
            preparingReloadPlugins.remove(handshake.pluginID)

            if conn.reportsPermissions, let decision = resolvePermissions?(handshake) {

                _ = setGrantedPermissions(decision, for: handshake.pluginID)

            } else {

                refreshConnectedPlugins()

            }
            // Cross-process CLI replacements use a private file. A plugin ID alone cannot claim state.
            if let saved = pendingReloadStateByPlugin.removeValue(forKey: handshake.pluginID),
                saved.peer == conn.peerPID, saved.expires >= .now,
                handshake.reloadGeneration == nil || handshake.predecessorGeneration == saved.payload.generation,
                let frame = try? codec.encodeLine(.init(
                    protocolVersion: conn.protocolVersion, payload: .reloadRestoreState(saved.payload)
                ))
            {

                writeFrame(frame, to: conn.fd)

            }
            sendAck(to: conn.fd, inReplyTo: message.requestID, message: "connected")

        case .activityUpsert(let upsert):
            guard conn.pluginID == upsert.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client must complete handshake for '\(upsert.pluginID)' before publishing."
                )
                return

            }

            do {

                let activity = try upsert.makeActivity(updatedAt: message.sentAt)
                if activity.state == .dismissed {

                    activitiesByQualifiedID.removeValue(forKey: activity.qualifiedID)

                } else {

                    activitiesByQualifiedID[activity.qualifiedID] = activity

                }
                reloadGeneration &+= 1
                refreshActiveActivities()
                sendAck(to: conn.fd, inReplyTo: message.requestID)

            } catch {

                sendError(to: conn.fd, inReplyTo: message.requestID, code: .invalidPayload, message: error.localizedDescription)

            }

        case .activityDismiss(let dismiss):
            guard conn.pluginID == dismiss.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(dismiss.pluginID)'."
                )
                return

            }

            if let activityID = dismiss.activityID {

                activitiesByQualifiedID.removeValue(forKey: "\(dismiss.pluginID).\(activityID)")

            } else {

                activitiesByQualifiedID = activitiesByQualifiedID.filter { $0.value.pluginID != dismiss.pluginID }

            }
            refreshActiveActivities()
            sendAck(to: conn.fd, inReplyTo: message.requestID)

        case .pluginAction(let payload):
            guard conn.pluginID == payload.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(payload.pluginID)'."
                )
                return

            }

            let action = payload.makeAction()
            sendAck(to: conn.fd, inReplyTo: message.requestID)

            if let handler = onPluginAction {

                Task { @MainActor in
                    try? await handler(action)
                }

            }

        case .capabilityRequest(let request):
            guard conn.pluginID == request.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(request.pluginID)'."
                )
                return

            }

            if let responseHandler = onCapabilityRequestWithResponse {

                let replyFD   = conn.fd
                let requestID = message.requestID
                Task { @MainActor [weak self, weak conn] in
                    guard let self, let conn, self.clients[replyFD] === conn else { return }
                    do {

                        let response = try await responseHandler(requestID, request)
                        guard self.clients[replyFD] === conn else { return }
                        let envelope = MacHooWireMessage(
                            protocolVersion: conn.protocolVersion, payload: .capabilityResponse(response)
                        )
                        if let frame = try? self.codec.encodeLine(envelope) {

                            self.writeFrame(frame, to: replyFD)

                        }

                    } catch {

                        guard self.clients[replyFD] === conn else { return }
                        self.sendError(
                            to: replyFD,
                            inReplyTo: requestID,
                            code: .internalError,
                            message: error.localizedDescription
                        )

                    }
                }
                return

            }

            sendAck(to: conn.fd, inReplyTo: message.requestID)

            if let handler = onCapabilityRequest {

                Task { @MainActor in
                    try? await handler(request)
                }

            }

        case .reloadNotice(let notice):
            guard conn.pluginID == notice.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(notice.pluginID)'."
                )
                return

            }

            if let generation = conn.launchGeneration {

                guard generation == notice.generation, !conn.prepared, conn.ready == (notice.phase == .prepare) else {

                    sendError(to: conn.fd, inReplyTo: message.requestID, code: .invalidPayload,
                              message: "Invalid reload phase or generation.")
                    return

                }

            }
            let becameReady = notice.phase == .ready && !conn.ready
            conn.ready = notice.phase == .ready
            conn.prepared = notice.phase == .prepare
            refreshConnectedPlugins()
            switch notice.phase {
            case .prepare:
                preparingReloadPlugins.insert(notice.pluginID)
                pendingReloadCleanup[notice.pluginID]?.cancel()
                let grace = Duration.milliseconds(max(0, min(10_000, notice.gracePeriodMilliseconds)))
                let targetID = notice.pluginID
                // Coarse 100 ms timer tolerance avoids burning CPU wakeups while still sweeping
                // orphaned visuals if the replacement process crashes before reconnecting.
                pendingReloadCleanup[targetID] = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: grace, tolerance: .milliseconds(100))
                    guard !Task.isCancelled, let self else { return }
                    self.preparingReloadPlugins.remove(targetID)
                    self.pendingReloadCleanup.removeValue(forKey: targetID)
                    self.pendingReloadStateByPlugin.removeValue(forKey: targetID)
                    if !self.clients.values.contains(where: { $0.pluginID == targetID }) {

                        self.dismissAllActivities(for: targetID)

                    }
                }
            case .ready:
                preparingReloadPlugins.remove(notice.pluginID)
                pendingReloadCleanup[notice.pluginID]?.cancel()
                pendingReloadCleanup.removeValue(forKey: notice.pluginID)
                reloadGeneration &+= 1
            }

            sendAck(to: conn.fd, inReplyTo: message.requestID, message: notice.phase.rawValue)
            if becameReady, clients[conn.fd] === conn { onClientReady?(notice.pluginID) }

        case .surfaceUpsert(let surface):
            guard conn.pluginID == surface.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(surface.pluginID)'."
                )
                return

            }
            guard permitsBindings(surface, on: conn) else {

                sendError(to: conn.fd, inReplyTo: message.requestID, code: .unauthorizedCapability,
                          message: "Unavailable permission for host-resolved surface.")
                return

            }
            let key = "\(surface.pluginID):\(surface.kind.rawValue):\(surface.surfaceID)"
            surfacesByKey[key] = surface
            reloadGeneration &+= 1
            activeSurfaces = surfacesByKey.values.sorted {
                ($0.pluginID, $0.kind.rawValue, $0.surfaceID) < ($1.pluginID, $1.kind.rawValue, $1.surfaceID)
            }
            sendAck(to: conn.fd, inReplyTo: message.requestID)

        case .surfacePatch(let patch):
            guard conn.pluginID == patch.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(patch.pluginID)'."
                )
                return

            }
            let key = "\(patch.pluginID):\(patch.kind.rawValue):\(patch.surfaceID)"
            guard let existing = surfacesByKey[key] else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .invalidPayload,
                    message: "Cannot patch unknown surface '\(patch.surfaceID)'."
                )
                return

            }
            do {

                let updated = try existing.applying(patch)
                guard permitsBindings(updated, on: conn) else {

                    sendError(to: conn.fd, inReplyTo: message.requestID, code: .unauthorizedCapability,
                              message: "Unavailable permission for patched surface.")
                    return

                }
                surfacesByKey[key] = updated
                reloadGeneration &+= 1
                activeSurfaces = surfacesByKey.values.sorted {
                    ($0.pluginID, $0.kind.rawValue, $0.surfaceID) < ($1.pluginID, $1.kind.rawValue, $1.surfaceID)
                }
                sendAck(to: conn.fd, inReplyTo: message.requestID)

            } catch {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .invalidPayload,
                    message: error.localizedDescription
                )

            }

        case .surfaceDismiss(let dismiss):
            guard conn.pluginID == dismiss.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(dismiss.pluginID)'."
                )
                return

            }
            surfacesByKey = surfacesByKey.filter { _, value in
                guard value.pluginID == dismiss.pluginID else { return true }
                let idMatch   = dismiss.surfaceID == nil || value.surfaceID == dismiss.surfaceID
                let kindMatch = dismiss.kind == nil || value.kind == dismiss.kind
                return !(idMatch && kindMatch)
            }
            activeSurfaces = surfacesByKey.values.sorted {
                ($0.pluginID, $0.kind.rawValue, $0.surfaceID) < ($1.pluginID, $1.kind.rawValue, $1.surfaceID)
            }
            sendAck(to: conn.fd, inReplyTo: message.requestID)

        case .contributionSync(let sync):
            guard conn.pluginID == sync.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(sync.pluginID)'."
                )
                return

            }
            contributionsByPlugin[sync.pluginID] = sync
            reloadGeneration &+= 1
            sendAck(to: conn.fd, inReplyTo: message.requestID)

        case .mcpResult(let result):
            guard conn.pluginID == result.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(result.pluginID)'."
                )
                return

            }
            sendAck(to: conn.fd, inReplyTo: message.requestID)
            if let handler = onMCPResult {

                Task { @MainActor in
                    try? await handler(result)
                }

            }

        case .reloadSaveState(let state):
            guard conn.pluginID == state.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(state.pluginID)'."
                )
                return

            }
            if let generation = conn.launchGeneration, generation != state.generation || !conn.ready || conn.prepared {

                sendError(to: conn.fd, inReplyTo: message.requestID, code: .invalidPayload,
                          message: "Reload state must belong to the active generation.")
                return

            }
            pendingReloadStateByPlugin = pendingReloadStateByPlugin.filter { $0.value.expires >= .now }
            guard let peer = conn.peerPID,
                pendingReloadStateByPlugin[state.pluginID] != nil || pendingReloadStateByPlugin.count < 64
            else {

                sendError(to: conn.fd, inReplyTo: message.requestID, code: .invalidPayload,
                          message: "No available handoff slot for this peer.")
                return

            }
            pendingReloadStateByPlugin[state.pluginID] = SavedState(
                peer: peer, payload: state, expires: .now + .seconds(10)
            )
            sendAck(to: conn.fd, inReplyTo: message.requestID, message: "saved")

        case .launcherResult(let result):
            guard conn.pluginID == result.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(result.pluginID)'."
                )
                return

            }
            sendAck(to: conn.fd, inReplyTo: message.requestID)
            if let handler = onLauncherResult {

                Task { @MainActor in
                    try? await handler(result)
                }

            }

        case .extensionIntentResult(let result):
            guard conn.pluginID == result.pluginID else {

                sendError(
                    to: conn.fd,
                    inReplyTo: message.requestID,
                    code: .unauthorizedPlugin,
                    message: "Client is not authorized for '\(result.pluginID)'."
                )
                return

            }
            sendAck(to: conn.fd, inReplyTo: message.requestID)
            if let handler = onExtensionIntentResult {

                Task { @MainActor in
                    try? await handler(result)
                }

            }

        case .hostEvent, .reloadRestoreState, .hibernateNotice, .capabilityResponse, .ack, .error:
            break
        }

    }

    private func closeClient(fd: Int32, preserveDuringReload: Bool) {

        guard let conn = clients.removeValue(forKey: fd) else { return }
        conn.writeSource?.cancel()
        conn.writeSource = nil
        conn.writeBuffer.removeAll(keepingCapacity: false)
        conn.source.cancel()

        if let pluginID = conn.pluginID, preserveDuringReload {

            // Static reload visuals may bridge a launch. Service reads and controls belong to the departing socket.
            removeIneligibleBindings(for: pluginID, keeping: nil)

        } else if let pluginID = conn.pluginID {

            if conn.launchGeneration != nil { pendingReloadStateByPlugin.removeValue(forKey: pluginID) }

            let stillConnected = clients.values.contains { $0.pluginID == pluginID }
            if !stillConnected {

                dismissAllActivities(for: pluginID)

            }

        }

        refreshConnectedPlugins()

    }

    // MARK: - Private State & Framing Helpers

    private func permitsBindings(_ surface: SurfaceUpsertPayload, on client: ClientConnection?) -> Bool {

        guard let permissions = try? surface.node.bindingPermissions() else { return false }
        // A shortcut is session-only input even when its button is an otherwise static node.
        if permissions.isEmpty && surface.focusedKeys == nil { return true }
        guard let client, client.pluginID == surface.pluginID, client.protocolVersion.supportsBindings,
            let granted = client.grantedPermissions, surface.kind != .lockScreenWidget,
            let surfacePermission = PluginPermission(rawValue: surface.kind.rawValue),
            granted.contains(surfacePermission)
        else { return false }
        return permissions.isSubset(of: granted)

    }

    private func removeIneligibleBindings(for pluginID: String, keeping client: ClientConnection?) {

        let keys = surfacesByKey.compactMap { key, surface in

            surface.pluginID == pluginID && !permitsBindings(surface, on: client) ? key : nil

        }
        guard !keys.isEmpty else { return }
        for key in keys { surfacesByKey.removeValue(forKey: key) }
        reloadGeneration &+= 1
        activeSurfaces = activeSurfaces.filter {

            surfacesByKey["\($0.pluginID):\($0.kind.rawValue):\($0.surfaceID)"] != nil

        }

    }

    private func dismissAllActivities(for pluginID: String) {

        let previousCount = activitiesByQualifiedID.count
        activitiesByQualifiedID = activitiesByQualifiedID.filter { $0.value.pluginID != pluginID }
        if activitiesByQualifiedID.count != previousCount {

            refreshActiveActivities()

        }
        surfacesByKey = surfacesByKey.filter { $0.value.pluginID != pluginID }
        activeSurfaces = surfacesByKey.values.sorted {
            ($0.pluginID, $0.kind.rawValue, $0.surfaceID) < ($1.pluginID, $1.kind.rawValue, $1.surfaceID)
        }
        contributionsByPlugin.removeValue(forKey: pluginID)

    }

    private func refreshActiveActivities() {

        activeActivities = activitiesByQualifiedID.values.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.qualifiedID < rhs.qualifiedID
        }
        onActivitiesChanged.emit(activeActivities)

    }

    private func refreshConnectedPlugins() {

        connectedPlugins = clients.values
            .compactMap { conn -> ConnectedIPCPlugin? in
                guard let pluginID = conn.pluginID else { return nil }
                return ConnectedIPCPlugin(
                    pluginID: pluginID,
                    clientName: conn.clientName,
                    clientVersion: conn.clientVersion,
                    requestedPermissions: conn.requestedPermissions,
                    processID: conn.peerPID,
                    launchGeneration: conn.launchGeneration,
                    protocolVersion: conn.protocolVersion,
                    grantedPermissions: conn.grantedPermissions,
                    isReady: conn.ready,
                    connectedAt: conn.connectedAt
                )
            }
            .sorted { $0.pluginID < $1.pluginID }

    }

    private func sendAck(to fd: Int32, inReplyTo: String, message: String? = nil) {

        guard let client = clients[fd] else { return }
        let ack = MacHooWireMessage(
            protocolVersion: client.protocolVersion,
            payload: .ack(WireAckPayload(inReplyTo: inReplyTo, accepted: true, message: message))
        )
        if let frame = try? codec.encodeLine(ack) {

            writeFrame(frame, to: fd)

        }

    }

    private func sendError(to fd: Int32, inReplyTo: String?, code: WireErrorCode, message: String) {

        guard let client = clients[fd] else { return }
        let err = MacHooWireMessage(
            protocolVersion: client.protocolVersion,
            payload: .error(WireErrorPayload(inReplyTo: inReplyTo, code: code, message: message))
        )
        if let frame = try? codec.encodeLine(err) {

            writeFrame(frame, to: fd)

        }

    }

    @discardableResult
    private func writeFrame(_ data: Data, to fd: Int32) -> Bool {

        guard let conn = clients[fd] else { return false }

        // Cap per-peer queued bytes so a wedged client cannot grow host RAM unboundedly, while
        // preserving whole-frame atomicity instead of writing a truncated JSON line on EAGAIN.
        let maxPendingBytes = macHooMaxIPCFrameBytes * 2
        guard conn.writeBuffer.count + data.count <= maxPendingBytes else {

            return false

        }

        conn.writeBuffer.append(data)
        return flushClientWrites(conn)

    }

    @discardableResult
    private func flushClientWrites(_ conn: ClientConnection) -> Bool {

        while !conn.writeBuffer.isEmpty {

            // SAFETY: `rawBuffer.baseAddress` stays valid strictly within `withUnsafeBytes`.
            let written: Int = conn.writeBuffer.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return 0 }
                return Darwin.write(conn.fd, base, rawBuffer.count)
            }

            if written > 0 {

                conn.writeBuffer.removeFirst(written)

            } else if errno == EINTR {

                continue

            } else if errno == EAGAIN || errno == EWOULDBLOCK {

                // Kernel send buffer is momentarily full (e.g. large artwork frame): arm a write
                // source so libdispatch drains the tail without blocking `@MainActor` or truncating.
                if conn.writeSource == nil {

                    let fd = conn.fd
                    let ws = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: .main)
                    ws.setEventHandler { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self, let live = self.clients[fd] else { return }
                            _ = self.flushClientWrites(live)
                        }
                    }
                    // WARNING: Never close `fd` here — `conn.source` (read source) owns descriptor teardown.
                    ws.resume()
                    conn.writeSource = ws

                }
                return true

            } else {

                conn.writeSource?.cancel()
                conn.writeSource = nil
                conn.writeBuffer.removeAll(keepingCapacity: false)
                return false

            }

        }

        conn.writeSource?.cancel()
        conn.writeSource = nil
        return true

    }

    private struct SocketIdentity: Equatable, Sendable {

        let device: dev_t
        let inode: ino_t

        init?(_ url: URL) {

            var info = stat()
            guard lstat(url.path, &info) == 0, info.st_uid == geteuid(),
                info.st_mode & S_IFMT == S_IFSOCK else { return nil }
            device = info.st_dev
            inode = info.st_ino

        }

        func unlinkIfOwned(_ url: URL) {

            if SocketIdentity(url) == self { unlink(url.path) }

        }

    }

    private func removeStaleSocketIfPresent(at url: URL, address: inout sockaddr_un) throws {

        var info = stat()
        if lstat(url.path, &info) != 0, errno == ENOENT { return }
        guard let identity = SocketIdentity(url) else {

            throw MacHooError.ipcTransportFailed(reason: "Refusing to replace an unowned or non-socket entry.")

        }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { throw MacHooError.ipcTransportFailed(reason: "Cannot check socket ownership.") }
        defer { close(probe) }
        configureNonBlocking(probe)
        // SAFETY: The rebound pointer lives only for this syscall. Only a refused connection
        // establishes staleness. A busy or still-starting owner must keep its socket.
        let result = withUnsafePointer(to: &address) { pointer in

            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {

                Darwin.connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size))

            }

        }
        guard result < 0, errno == ECONNREFUSED else {

            throw MacHooError.ipcTransportFailed(reason: "Socket already in use. Choose a different --socket path.")

        }
        identity.unlinkIfOwned(url)

    }

    private func configureNonBlocking(_ fd: Int32) {

        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {

            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        }

        // Classic Darwin trap: without `SO_NOSIGPIPE`, writing to a dead plugin socket raises
        // `SIGPIPE` and terminates the entire host app on the spot instead of returning `EPIPE`.
        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        // macOS defaults AF_UNIX buffers to 8 KiB, which forces multi-pass EAGAIN flushes on
        // medium artwork payloads; raising to 256 KiB lets typical frames complete in one syscall.
        var bufferSize: Int32 = 262_144
        _ = setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))

    }

}

// MARK: - Private Server Connection State

@MainActor
private final class ClientConnection {

    // Immutable `nonisolated` handles let `MacHooIPCServer.deinit` cancel active sources cleanly.
    nonisolated let fd: Int32
    nonisolated let source: DispatchSourceRead
    // SAFETY: Cancelled strictly before `source` in `closeClient` and `MacHooIPCServer.deinit`.
    nonisolated(unsafe) var writeSource: DispatchSourceWrite?
    let connectedAt = Date()
    var buffer      = Data()
    var writeBuffer = Data()
    var pluginID: String?
    var clientName    = ""
    var clientVersion = "0.0.0"
    var requestedPermissions: [PluginPermission] = []
    let peerPID: pid_t?
    var launchGeneration: UInt64?
    var protocolVersion: MacHooProtocolVersion = .current
    var reportsPermissions = false
    var reportsSleepAssertions = false
    var grantedPermissions: Set<PluginPermission>?
    var ready = false
    var prepared = false

    init(fd: Int32, source: DispatchSourceRead) {

        self.fd     = fd
        self.source = source
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout<pid_t>.size)
        self.peerPID = getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0 && pid > 0 ? pid : nil

    }

}

// MARK: - Local Unix Domain Socket Client

/// Connects an out-of-process plugin to `MacHooIPCServer` over an event-driven Unix domain socket.
@MainActor
public final class MacHooIPCClient {

    // MARK: - Properties

    /// The filesystem URL of the host Unix domain socket.
    public let socketURL: URL

    /// Invoked whenever the host delivers a `MacHooWireMessage` (`host.event`, `plugin.action`, `ack`, or `error`).
    public var onMessage: (@MainActor (MacHooWireMessage) -> Void)?

    /// Invoked when the host closes the socket or an unrecoverable read error occurs.
    public var onDisconnect: (@MainActor () -> Void)?

    // Runner cleanup must survive an application assigning its own public disconnect callback.
    var connectionEnded: (@MainActor () -> Void)?

    /// Indicates whether the client currently holds an open connection to the host socket.
    public var isConnected: Bool { fd >= 0 }

    private let codec: MacHooWireCodec
    // SAFETY: Same macOS 14 nonisolated-`deinit` contract as `MacHooIPCServer`; ARC guarantees
    // exclusive teardown ownership when `deinit` executes.
    private nonisolated(unsafe) var fd: Int32 = -1
    private nonisolated(unsafe) var readSource: DispatchSourceRead?
    private nonisolated(unsafe) var writeSource: DispatchSourceWrite?
    private var buffer      = Data()
    private var writeBuffer = Data()
    private var pendingRequests: [String: (CheckedContinuation<MacHooWireMessage, any Error>, Task<Void, Never>)] = [:]

    // MARK: - Lifecycle

    /// Creates a local Unix domain socket IPC client.
    ///
    /// - Parameters:
    ///   - socketURL: The host socket URL to connect to; defaults to `MacHooSDK.defaultSocketURL`.
    ///   - protocolVersion: The wire protocol version enforced when decoding host frames; defaults to `.current`.
    public init(
        socketURL: URL = MacHooSDK.defaultSocketURL,
        protocolVersion: MacHooProtocolVersion = .current
    ) {

        self.socketURL = socketURL
        self.codec     = MacHooWireCodec(hostVersion: protocolVersion)

    }

    deinit {

        // WARNING: Cancel `writeSource` first, then `readSource` whose cancel handler owns `close(fd)`.
        writeSource?.cancel()
        if let source = readSource {

            source.cancel()

        } else if fd >= 0 {

            close(fd)

        }

    }

    // MARK: - Public API

    /// Verifies same-user socket ownership and establishes a non-blocking connection to `socketURL`.
    ///
    /// Calling `connect()` while already connected is a no-op.
    ///
    /// - Throws: `MacHooError.ipcTransportFailed` if `socketURL` is missing, not owned by the current
    ///   effective user, exceeds the Unix domain path limit, or refuses connection.
    public func connect() throws {

        guard fd < 0 else { return }

        // SAFETY: `lstat` rejects symlinks and enforces `st_uid == geteuid()` so a plugin never
        // connects to a spoofed socket planted by another local account.
        var info = stat()
        guard lstat(socketURL.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFSOCK,
              info.st_uid == geteuid()
        else {

            throw MacHooError.ipcTransportFailed(
                reason: "Host IPC socket not available or not owned by current user at \(socketURL.path)."
            )

        }

        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else {

            throw MacHooError.ipcTransportFailed(reason: "socket() failed: \(String(cString: strerror(errno)))")

        }

        // Suppress `SIGPIPE` before connecting so a host crash mid-write surfaces as `EPIPE`.
        var noSigPipe: Int32 = 1
        _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))
        var bufferSize: Int32 = 262_144
        _ = setsockopt(descriptor, SOL_SOCKET, SO_SNDBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))
        _ = setsockopt(descriptor, SOL_SOCKET, SO_RCVBUF, &bufferSize, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = socketURL.path.utf8CString
        let maxLength = MemoryLayout.size(ofValue: address.sun_path)

        guard pathBytes.count <= maxLength else {

            close(descriptor)
            throw MacHooError.ipcTransportFailed(reason: "Socket path exceeds Unix domain limit.")

        }

        // SAFETY: `utf8CString` includes the NUL terminator and fits within `sun_path` (`<= maxLength`).
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            pathBytes.withUnsafeBytes { source in
                buffer.copyMemory(from: source)
            }
        }

        // SAFETY: POSIX `connect(2)` requires a generic `sockaddr *` view over `sockaddr_un`.
        let connectResult = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.connect(descriptor, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }

        guard connectResult == 0 else {

            let message = String(cString: strerror(errno))
            close(descriptor)
            throw MacHooError.ipcTransportFailed(reason: "connect(\(socketURL.path)) failed: \(message)")

        }

        // Flip `O_NONBLOCK` AFTER `connect()` succeeds: local `AF_UNIX` connect finishes immediately,
        // avoiding `EINPROGRESS` write-readiness boilerplate while keeping I/O strictly non-blocking.
        let flags = fcntl(descriptor, F_GETFL)
        if flags >= 0 {

            _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)

        }

        fd = descriptor

        // SAFETY: Dispatched directly onto `.main`, backing `@MainActor` without extra Task hops.
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.readPending() }
        }
        source.setCancelHandler { [descriptor] in
            close(descriptor)
        }
        source.resume()
        readSource = source

    }

    /// Encodes and writes `message` as a single NDJSON line to the connected host socket.
    ///
    /// - Parameter message: The wire message envelope to serialize and send.
    ///
    /// - Throws: `MacHooError.ipcTransportFailed` if disconnected or the socket write fails,
    ///   or any encoding error thrown by `MacHooWireCodec`.
    public func send(_ message: MacHooWireMessage) throws {

        guard fd >= 0 else {

            throw MacHooError.ipcTransportFailed(reason: "IPC client is not connected.")

        }

        let frame           = try codec.encodeLine(message)
        let maxPendingBytes = macHooMaxIPCFrameBytes * 2
        guard writeBuffer.count + frame.count <= maxPendingBytes else {

            throw MacHooError.ipcTransportFailed(reason: "IPC outbound write buffer exceeded \(maxPendingBytes) bytes.")

        }

        writeBuffer.append(frame)
        try flushWriteBuffer()

    }

    private func flushWriteBuffer() throws {

        guard fd >= 0 else {

            throw MacHooError.ipcTransportFailed(reason: "IPC client is not connected.")

        }

        while !writeBuffer.isEmpty {

            // SAFETY: `rawBuffer.baseAddress` remains scoped strictly to `withUnsafeBytes`.
            let written: Int = writeBuffer.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return 0 }
                return Darwin.write(fd, base, rawBuffer.count)
            }

            if written > 0 {

                writeBuffer.removeFirst(written)

            } else if errno == EINTR {

                continue

            } else if errno == EAGAIN || errno == EWOULDBLOCK {

                if writeSource == nil {

                    let descriptor = fd
                    let ws = DispatchSource.makeWriteSource(fileDescriptor: descriptor, queue: .main)
                    ws.setEventHandler { [weak self] in
                        MainActor.assumeIsolated {
                            guard let self else { return }
                            do {

                                try self.flushWriteBuffer()

                            } catch {

                                self.disconnect()
                                self.onDisconnect?()

                            }
                        }
                    }
                    // WARNING: `readSource` owns `close(descriptor)`; never close in `writeSource`.
                    ws.resume()
                    writeSource = ws

                }
                return

            } else {

                let reason = String(cString: strerror(errno))
                writeSource?.cancel()
                writeSource = nil
                writeBuffer.removeAll(keepingCapacity: false)
                throw MacHooError.ipcTransportFailed(reason: "Failed to write IPC frame: \(reason)")

            }

        }

        writeSource?.cancel()
        writeSource = nil

    }

    /// Sends `message` and suspends until the host replies with a matching `.ack`, `.error`, or `.capabilityResponse`.
    ///
    /// - Parameters:
    ///   - message: The versioned wire envelope carrying a unique `requestID`.
    ///   - timeoutSeconds: Maximum seconds to wait before throwing `.ipcTransportFailed`; defaults to `10`.
    ///
    /// - Returns: The correlated host reply `MacHooWireMessage`.
    public func sendRequest(
        _ message: MacHooWireMessage,
        timeoutSeconds: Double = 10.0
    ) async throws -> MacHooWireMessage {

        guard fd >= 0 else {

            throw MacHooError.ipcTransportFailed(reason: "IPC client is not connected.")

        }
        let reqID = message.requestID
        guard pendingRequests[reqID] == nil else {

            throw MacHooError.ipcTransportFailed(reason: "Duplicate in-flight requestID '\(reqID)'.")

        }
        let clampedSec = max(0.2, min(120.0, timeoutSeconds))

        try Task.checkCancellation()
        return try await withTaskCancellationHandler {

            try await awaitReply(message, id: reqID, timeout: clampedSec)

        } onCancel: {

            Task { @MainActor [weak self] in

                guard let (pending, timer) = self?.pendingRequests.removeValue(forKey: reqID) else { return }
                timer.cancel()
                pending.resume(throwing: CancellationError())

            }

        }

    }

    private func awaitReply(
        _ message: MacHooWireMessage, id reqID: String, timeout clampedSec: Double
    ) async throws -> MacHooWireMessage {

        try await withCheckedThrowingContinuation { continuation in

            let timer = Task { @MainActor [weak self] in
                try? await Task.sleep(
                    for: .milliseconds(Int((clampedSec * 1_000).rounded())),
                    tolerance: .milliseconds(50)
                )
                guard !Task.isCancelled, let self,
                      let (pending, _) = self.pendingRequests.removeValue(forKey: reqID)
                else { return }
                pending.resume(
                    throwing: MacHooError.ipcTransportFailed(
                        reason: "Timed out after \(clampedSec)s waiting for reply to '\(reqID)'."
                    )
                )
            }

            pendingRequests[reqID] = (continuation, timer)

            do {

                try send(message)

            } catch {

                if let (pending, task) = pendingRequests.removeValue(forKey: reqID) {

                    task.cancel()
                    pending.resume(throwing: error)

                }

            }

        }

    }

    /// Cancels active dispatch sources, closes the socket descriptor, and releases buffered bytes.
    public func disconnect() {

        let wasConnected = isConnected
        defer { if wasConnected { connectionEnded?() } }
        let pending = pendingRequests
        pendingRequests.removeAll()
        for (_, (continuation, timer)) in pending {

            timer.cancel()
            continuation.resume(
                throwing: MacHooError.ipcTransportFailed(reason: "IPC client disconnected while awaiting reply.")
            )

        }

        writeSource?.cancel()
        writeSource = nil
        writeBuffer.removeAll(keepingCapacity: false)

        if let source = readSource {

            readSource = nil
            fd         = -1
            source.cancel()

        } else if fd >= 0 {

            close(fd)
            fd = -1

        }

        buffer.removeAll(keepingCapacity: false)

    }

    // MARK: - Private Helpers

    private func readPending() {

        guard fd >= 0 else { return }
        var chunk = [UInt8](repeating: 0, count: 16_384)

        while true {

            let count = Darwin.read(fd, &chunk, chunk.count)
            if count > 0 {

                buffer.append(contentsOf: chunk[0..<count])
                if buffer.count > macHooMaxIPCFrameBytes {

                    disconnect()
                    onDisconnect?()
                    return

                }

                while let newlineIndex = buffer.firstIndex(of: 0x0A) {

                    let line = Data(buffer[..<newlineIndex])
                    buffer.removeSubrange(...newlineIndex)
                    if line.isEmpty { continue }
                    // Drop individual undecodable frames rather than tearing down the whole link
                    // so a newer host message variant does not disconnect older plugins.
                    if let message = try? codec.decode(line, validateVersion: true) {

                        let replyID: String? = switch message.payload {
                        case .ack(let ack): ack.inReplyTo
                        case .error(let err): err.inReplyTo
                        case .capabilityResponse(let resp): resp.inReplyTo
                        default: nil
                        }
                        if let replyID, let (continuation, timer) = pendingRequests.removeValue(forKey: replyID) {

                            timer.cancel()
                            continuation.resume(returning: message)

                        } else if replyID == nil,
                                  case .error(let err) = message.payload,
                                  err.code == .unsupportedVersion,
                                  !pendingRequests.isEmpty
                        {

                            // Legacy hosts (wire <= 1.7) reject an incompatible envelope before reading
                            // `requestID` and send an uncorrelated `.unsupportedVersion` error. Surface
                            // that rejection immediately instead of stalling until the RPC timeout.
                            let pending = pendingRequests
                            pendingRequests.removeAll()
                            for (_, (continuation, timer)) in pending {

                                timer.cancel()
                                continuation.resume(returning: message)

                            }

                        }
                        onMessage?(message)

                    }

                }

            } else if count == 0 {

                disconnect()
                onDisconnect?()
                return

            } else {

                if errno == EAGAIN || errno == EWOULDBLOCK { break }
                if errno == EINTR { continue }
                disconnect()
                onDisconnect?()
                return

            }

        }

    }

}
