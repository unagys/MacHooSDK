import Darwin
import Dispatch
import Foundation
import Observation

/// Maximum NDJSON frame size accepted over local IPC (1 MiB).
public let macHooMaxIPCFrameBytes = 1_048_576

/// Information about a currently connected out-of-process plugin client.
public struct ConnectedIPCPlugin: Sendable, Hashable, Identifiable {

    public let pluginID: String
    public let clientName: String
    public let clientVersion: String
    public let requestedPermissions: [PluginPermission]
    public let connectedAt: Date

    public var id: String { pluginID }

}

/// Event-driven local Unix domain socket server (`AF_UNIX`) hosting out-of-process `MacHooSDK` plugins.
///
/// Enforces same-user peer credentials (`getpeereid`), user-only socket permissions (`0600`),
/// bounded frame sizes, zero idle polling (`DispatchSourceRead`), and flicker-free hot-reload
/// grace windows when a plugin swaps processes.
@MainActor
@Observable
public final class MacHooIPCServer {

    /// Live activities published by connected out-of-process plugins, sorted by priority and recency.
    public private(set) var activeActivities: [NotchActivity] = []

    /// Connected plugin clients that completed a valid handshake.
    public private(set) var connectedPlugins: [ConnectedIPCPlugin] = []

    /// Monotonically incremented whenever a plugin hot-reloads or updates an activity.
    public private(set) var reloadGeneration: UInt64 = 0

    /// Bound Unix domain socket URL.
    public let socketURL: URL

    /// Emitted whenever `activeActivities` changes.
    @ObservationIgnored
    public let onActivitiesChanged = MacHooSignal<[NotchActivity]>()

    /// Callback invoked when a connected plugin requests a host capability action.
    @ObservationIgnored
    public var onCapabilityRequest: (@MainActor (CapabilityRequestPayload) async throws -> Void)?

    /// Callback invoked when a connected plugin sends an outbound `PluginAction`.
    @ObservationIgnored
    public var onPluginAction: (@MainActor (PluginAction) async throws -> Void)?

    /// Live declarative `MacHooUI` surfaces published by connected plugins.
    public private(set) var activeSurfaces: [SurfaceUpsertPayload] = []

    /// Registered Launcher, Action Ring, and MCP contributions keyed by plugin ID.
    public private(set) var contributionsByPlugin: [String: ContributionSyncPayload] = [:]

    /// Callback invoked when a plugin returns an MCP tool result.
    @ObservationIgnored
    public var onMCPResult: (@MainActor (MCPToolResultPayload) async throws -> Void)?

    @ObservationIgnored private var surfacesByKey: [String: SurfaceUpsertPayload] = [:]

    @ObservationIgnored private let codec: MacHooWireCodec
    @ObservationIgnored private nonisolated(unsafe) var listenFD: Int32 = -1
    @ObservationIgnored private nonisolated(unsafe) var acceptSource: DispatchSourceRead?
    @ObservationIgnored private nonisolated(unsafe) var clients: [Int32: ClientConnection] = [:]
    @ObservationIgnored private var activitiesByQualifiedID: [String: NotchActivity] = [:]
    @ObservationIgnored private nonisolated(unsafe) var pendingReloadCleanup: [String: Task<Void, Never>] = [:]
    @ObservationIgnored private var preparingReloadPlugins: Set<String> = []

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

            client.source.cancel()

        }

        let wasListening = acceptSource != nil || listenFD >= 0
        if let source = acceptSource {

            source.cancel()

        } else if listenFD >= 0 {

            close(listenFD)

        }

        if wasListening {

            var info = stat()
            if lstat(socketURL.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK {

                unlink(socketURL.path)

            }

        }

    }

    /// `true` while listening on `socketURL`.
    public var isRunning: Bool { listenFD >= 0 }

    /// Binds `socketURL` and begins accepting same-user local IPC clients.
    public func start() throws {

        guard listenFD < 0 else { return }

        let directory = socketURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        try removeStaleSocketIfPresent(at: socketURL)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {

            throw MacHooError.ipcTransportFailed(reason: "socket() failed: \(String(cString: strerror(errno)))")

        }

        configureNonBlocking(fd)

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)

        let pathBytes = socketURL.path.utf8CString
        let maxLength = MemoryLayout.size(ofValue: address.sun_path)
        guard pathBytes.count <= maxLength else {

            close(fd)
            throw MacHooError.ipcTransportFailed(reason: "Socket path exceeds Unix domain limit (\(maxLength) bytes).")

        }

        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            pathBytes.withUnsafeBytes { source in
                buffer.copyMemory(from: source)
            }
        }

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

        chmod(socketURL.path, 0o600)

        guard Darwin.listen(fd, 16) == 0 else {

            let message = String(cString: strerror(errno))
            close(fd)
            unlink(socketURL.path)
            throw MacHooError.ipcTransportFailed(reason: "listen() failed: \(message)")

        }

        listenFD = fd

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

    /// Stops accepting clients, closes every connection, clears activities, and unlinks the socket.
    public func stop() {

        for task in pendingReloadCleanup.values {

            task.cancel()

        }
        pendingReloadCleanup.removeAll()
        preparingReloadPlugins.removeAll()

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

        try? removeStaleSocketIfPresent(at: socketURL)

        if !activitiesByQualifiedID.isEmpty {

            activitiesByQualifiedID.removeAll()
            refreshActiveActivities()

        }

        refreshConnectedPlugins()

    }

    /// Pushes a host capability event to matching connected out-of-process plugin clients.
    public func broadcastEvent(_ event: HostEventPayload) {

        let message = MacHooWireMessage(payload: .hostEvent(event))
        guard let frame = try? codec.encodeLine(message) else { return }

        for client in clients.values {

            guard let pluginID = client.pluginID else { continue }
            if let target = event.targetPluginID, target != pluginID { continue }
            writeFrame(frame, to: client.fd)

        }

    }

    /// Sends a user-triggered `PluginAction` from the host UI to the owning out-of-process plugin.
    @discardableResult
    public func sendAction(_ action: PluginAction) -> Bool {

        let message = MacHooWireMessage(payload: .pluginAction(PluginActionPayload(action: action)))
        guard let frame = try? codec.encodeLine(message) else { return false }

        var delivered = false
        for client in clients.values where client.pluginID == action.pluginID {

            if writeFrame(frame, to: client.fd) {

                delivered = true

            }

        }

        return delivered

    }

    /// Returns `true` when an out-of-process plugin with `pluginID` is currently connected or mid-hot-swap.
    public func isPluginConnected(_ pluginID: String) -> Bool {

        clients.values.contains { $0.pluginID == pluginID } || preparingReloadPlugins.contains(pluginID)

    }

    // MARK: - Private Socket Handling

    private func acceptPendingClients() {

        guard listenFD >= 0 else { return }

        while true {

            var peerAddress = sockaddr_un()
            var length      = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFD    = withUnsafeMutablePointer(to: &peerAddress) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(listenFD, sockPtr, &length)
                }
            }

            if clientFD < 0 {

                if errno == EAGAIN || errno == EWOULDBLOCK || errno == EINTR { break }
                break

            }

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
        do {

            message = try codec.decode(line, validateVersion: true)
            try message.validate()

        } catch let error as MacHooError {

            let code: WireErrorCode
            switch error {
            case .unsupportedProtocolVersion:
                code = .unsupportedVersion
            default:
                code = .invalidPayload
            }
            sendError(to: conn.fd, inReplyTo: nil, code: code, message: error.localizedDescription)
            return

        } catch {

            sendError(to: conn.fd, inReplyTo: nil, code: .invalidPayload, message: error.localizedDescription)
            return

        }

        switch message.payload {
        case .handshake(let handshake):
            // Disconnect any superseded client holding the same pluginID (supports instant hot-swap).
            for (otherFD, other) in clients where otherFD != conn.fd && other.pluginID == handshake.pluginID {

                closeClient(fd: otherFD, preserveDuringReload: true)

            }

            conn.pluginID             = handshake.pluginID
            conn.clientName           = handshake.clientName
            conn.clientVersion        = handshake.clientVersion
            conn.requestedPermissions = handshake.requestedPermissions

            pendingReloadCleanup[handshake.pluginID]?.cancel()
            pendingReloadCleanup.removeValue(forKey: handshake.pluginID)
            preparingReloadPlugins.remove(handshake.pluginID)

            refreshConnectedPlugins()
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

            switch notice.phase {
            case .prepare:
                preparingReloadPlugins.insert(notice.pluginID)
                pendingReloadCleanup[notice.pluginID]?.cancel()
                let grace = Duration.milliseconds(notice.gracePeriodMilliseconds)
                let targetID = notice.pluginID
                pendingReloadCleanup[targetID] = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: grace, tolerance: .milliseconds(100))
                    guard !Task.isCancelled, let self else { return }
                    self.preparingReloadPlugins.remove(targetID)
                    self.pendingReloadCleanup.removeValue(forKey: targetID)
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
            let key = "\(surface.pluginID):\(surface.kind.rawValue):\(surface.surfaceID)"
            surfacesByKey[key] = surface
            reloadGeneration &+= 1
            activeSurfaces = surfacesByKey.values.sorted {
                ($0.pluginID, $0.kind.rawValue, $0.surfaceID) < ($1.pluginID, $1.kind.rawValue, $1.surfaceID)
            }
            sendAck(to: conn.fd, inReplyTo: message.requestID)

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

        case .hostEvent, .ack, .error:
            break
        }

    }

    private func closeClient(fd: Int32, preserveDuringReload: Bool) {

        guard let conn = clients.removeValue(forKey: fd) else { return }
        conn.source.cancel()

        if let pluginID = conn.pluginID, !preserveDuringReload {

            let stillConnected = clients.values.contains { $0.pluginID == pluginID }
            if !stillConnected {

                dismissAllActivities(for: pluginID)

            }

        }

        refreshConnectedPlugins()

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
                    connectedAt: conn.connectedAt
                )
            }
            .sorted { $0.pluginID < $1.pluginID }

    }

    private func sendAck(to fd: Int32, inReplyTo: String, message: String? = nil) {

        let ack = MacHooWireMessage(payload: .ack(WireAckPayload(inReplyTo: inReplyTo, accepted: true, message: message)))
        if let frame = try? codec.encodeLine(ack) {

            writeFrame(frame, to: fd)

        }

    }

    private func sendError(to fd: Int32, inReplyTo: String?, code: WireErrorCode, message: String) {

        let err = MacHooWireMessage(payload: .error(WireErrorPayload(inReplyTo: inReplyTo, code: code, message: message)))
        if let frame = try? codec.encodeLine(err) {

            writeFrame(frame, to: fd)

        }

    }

    @discardableResult
    private func writeFrame(_ data: Data, to fd: Int32) -> Bool {

        data.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return false }
            var offset = 0
            while offset < rawBuffer.count {

                let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
                if written > 0 {

                    offset += written

                } else if errno == EINTR {

                    continue

                } else {

                    return false

                }

            }
            return true
        }

    }

    private func removeStaleSocketIfPresent(at url: URL) throws {

        var info = stat()
        guard lstat(url.path, &info) == 0 else { return }

        guard (info.st_mode & S_IFMT) == S_IFSOCK else {

            throw MacHooError.ipcTransportFailed(
                reason: "Refusing to overwrite non-socket file at \(url.path)."
            )

        }

        unlink(url.path)

    }

    private func configureNonBlocking(_ fd: Int32) {

        let flags = fcntl(fd, F_GETFL)
        if flags >= 0 {

            _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)

        }

        var noSigPipe: Int32 = 1
        _ = setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

    }

}

@MainActor
private final class ClientConnection {

    nonisolated let fd: Int32
    nonisolated let source: DispatchSourceRead
    let connectedAt = Date()
    var buffer      = Data()
    var pluginID: String?
    var clientName    = ""
    var clientVersion = "0.0.0"
    var requestedPermissions: [PluginPermission] = []

    init(fd: Int32, source: DispatchSourceRead) {

        self.fd     = fd
        self.source = source

    }

}

// MARK: - Local Unix Domain Socket Client

/// Event-driven Unix domain socket client connecting an out-of-process plugin to `MacHooIPCServer`.
@MainActor
public final class MacHooIPCClient {

    public let socketURL: URL

    /// Invoked whenever the host pushes a `MacHooWireMessage` (`host.event`, `plugin.action`, `ack`, `error`).
    public var onMessage: (@MainActor (MacHooWireMessage) -> Void)?

    /// Invoked if the host closes the socket unexpectedly.
    public var onDisconnect: (@MainActor () -> Void)?

    private let codec: MacHooWireCodec
    private nonisolated(unsafe) var fd: Int32 = -1
    private nonisolated(unsafe) var readSource: DispatchSourceRead?
    private var buffer = Data()

    public init(
        socketURL: URL = MacHooSDK.defaultSocketURL,
        protocolVersion: MacHooProtocolVersion = .current
    ) {

        self.socketURL = socketURL
        self.codec     = MacHooWireCodec(hostVersion: protocolVersion)

    }

    deinit {

        if let source = readSource {

            source.cancel()

        } else if fd >= 0 {

            close(fd)

        }

    }

    /// `true` while connected to the host socket.
    public var isConnected: Bool { fd >= 0 }

    /// Connects to `socketURL` after verifying the socket belongs to the current user.
    public func connect() throws {

        guard fd < 0 else { return }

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

        var noSigPipe: Int32 = 1
        _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = socketURL.path.utf8CString
        let maxLength = MemoryLayout.size(ofValue: address.sun_path)

        guard pathBytes.count <= maxLength else {

            close(descriptor)
            throw MacHooError.ipcTransportFailed(reason: "Socket path exceeds Unix domain limit.")

        }

        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            pathBytes.withUnsafeBytes { source in
                buffer.copyMemory(from: source)
            }
        }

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

        let flags = fcntl(descriptor, F_GETFL)
        if flags >= 0 {

            _ = fcntl(descriptor, F_SETFL, flags | O_NONBLOCK)

        }

        fd = descriptor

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

    /// Encodes and writes `message` as a single NDJSON line to the host socket.
    public func send(_ message: MacHooWireMessage) throws {

        guard fd >= 0 else {

            throw MacHooError.ipcTransportFailed(reason: "IPC client is not connected.")

        }

        let frame = try codec.encodeLine(message)
        let ok = frame.withUnsafeBytes { rawBuffer -> Bool in
            guard let base = rawBuffer.baseAddress else { return false }
            var offset = 0
            while offset < rawBuffer.count {

                let written = Darwin.write(fd, base.advanced(by: offset), rawBuffer.count - offset)
                if written > 0 {

                    offset += written

                } else if errno == EINTR {

                    continue

                } else {

                    return false

                }

            }
            return true
        }

        if !ok {

            throw MacHooError.ipcTransportFailed(reason: "Failed to write IPC frame: \(String(cString: strerror(errno)))")

        }

    }

    /// Closes the socket cleanly.
    public func disconnect() {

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
                    if let message = try? codec.decode(line, validateVersion: true) {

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
