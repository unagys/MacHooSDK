import Foundation

/// Runs any `MacHooPlugin` out-of-process over `MacHooIPCClient` with full host capability bridging
/// and zero-relog state preservation across hot-reloads.
@MainActor
public final class MacHooOutOfProcessRunner {

    public let plugin: any MacHooPlugin
    public let client: MacHooIPCClient
    public let capabilities: DefaultHostCapabilities
    public let storage: any PluginStorage

    private let reloadStateURL: URL?
    private let generation: UInt64
    private var context: IPCPluginContext?
    private var isStarted = false

    public init(
        plugin: any MacHooPlugin,
        socketURL: URL = MacHooSDK.defaultSocketURL,
        reloadStateURL: URL? = ProcessInfo.processInfo.environment[MacHooSDK.reloadStateEnvironmentKey]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) },
        generation: UInt64 = UInt64(ProcessInfo.processInfo.environment["MACHOO_RELOAD_GENERATION"] ?? "") ?? 1,
        storage: (any PluginStorage)? = nil
    ) {

        self.plugin         = plugin
        self.client         = MacHooIPCClient(socketURL: socketURL)
        self.capabilities   = DefaultHostCapabilities()
        self.reloadStateURL = reloadStateURL
        self.generation     = generation
        self.storage        = storage ?? UserDefaultsPluginStorage(pluginID: plugin.manifest.id)

    }

    /// Connects to the host socket, completes handshake, activates `plugin`, and restores reload state if present.
    public func start() async throws {

        guard !isStarted else { return }

        let manifest = plugin.manifest
        try manifest.validate()

        try client.connect()

        let pluginID = manifest.id
        capabilities.onRespondToRequestWithToken = { [weak self] requestID, instanceToken, actionID in
            var arguments = ["requestID": requestID, "actionID": actionID]
            if let instanceToken, !instanceToken.isEmpty {

                arguments["instanceToken"] = instanceToken

            }
            try self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "notification.respond",
                arguments: arguments
            )
        }
        capabilities.onRevealFile = { [weak self] url in
            try self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "transfer.reveal",
                arguments: ["path": url.path]
            )
        }
        capabilities.onMediaCommand = { [weak self] command in
            try self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "media.command",
                arguments: ["command": command.rawValue]
            )
        }
        capabilities.onHaptic = { [weak self] style in
            try? self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "haptic.play",
                arguments: ["style": style.rawValue]
            )
        }
        capabilities.onRefreshVPN = { [weak self] in
            try self?.sendCapabilityRequest(pluginID: pluginID, action: "vpn.refresh", arguments: [:])
        }
        capabilities.onEjectDriveWithToken = { [weak self] volumeUUID, connectionToken in
            var arguments = ["volumeUUID": volumeUUID]
            if let connectionToken, !connectionToken.isEmpty {

                arguments["connectionToken"] = connectionToken

            }
            try self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "drive.eject",
                arguments: arguments
            )
        }
        capabilities.onAcquireSleepAssertion = { [weak self] state in
            var args = [
                "assertionID": state.assertionID,
                "mode": state.mode.rawValue,
                "reason": state.reason
            ]
            if let expiresAt = state.expiresAt {

                args["expiresAt"] = ISO8601DateFormatter().string(from: expiresAt)

            }
            try self?.sendCapabilityRequest(pluginID: pluginID, action: "sleep.acquire", arguments: args)
        }
        capabilities.onReleaseSleepAssertion = { [weak self] assertionID in
            try self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "sleep.release",
                arguments: ["assertionID": assertionID]
            )
        }
        capabilities.onPresentOverlay = { [weak self] descriptor, metadata in
            var args = metadata
            args["surfaceID"]             = descriptor.id
            args["title"]                 = descriptor.title
            args["level"]                 = descriptor.level.rawValue
            args["spansAllDisplays"]      = descriptor.spansAllDisplays ? "true" : "false"
            args["releaseOnDisplaySleep"] = descriptor.releaseOnDisplaySleep ? "true" : "false"
            try self?.sendCapabilityRequest(pluginID: pluginID, action: "overlay.present", arguments: args)
        }
        capabilities.onDismissOverlay = { [weak self] surfaceID in
            try self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "overlay.dismiss",
                arguments: ["surfaceID": surfaceID]
            )
        }
        capabilities.onWriteClipboard = { [weak self] text in
            try self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "clipboard.write",
                arguments: ["text": text]
            )
        }
        capabilities.onRunShortcut = { [weak self] name, input in
            var arguments = ["name": name]
            if let input { arguments["input"] = input }
            try self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "shortcuts.run",
                arguments: arguments
            )
        }
        capabilities.onPublishSurface = { [weak self] surface in
            try surface.validate()
            try self?.client.send(MacHooWireMessage(payload: .surfaceUpsert(surface)))
        }
        capabilities.onDismissSurface = { [weak self] surfaceID, kind in
            try self?.client.send(
                MacHooWireMessage(
                    payload: .surfaceDismiss(
                        SurfaceDismissPayload(pluginID: pluginID, surfaceID: surfaceID, kind: kind)
                    )
                )
            )
        }
        capabilities.onSyncContributions = { [weak self] payload in
            try payload.validate()
            try self?.client.send(MacHooWireMessage(payload: .contributionSync(payload)))
        }
        capabilities.onSubmitMCPResult = { [weak self] result in
            try result.validate()
            try self?.client.send(MacHooWireMessage(payload: .mcpResult(result)))
        }

        let bridgeContext = IPCPluginContext(
            pluginID: manifest.id,
            storage: storage,
            capabilities: capabilities,
            client: client
        )
        context = bridgeContext

        client.onMessage = { [weak self] message in
            self?.handleIncoming(message)
        }

        let handshake = HandshakePayload(
            pluginID: manifest.id,
            clientName: manifest.name,
            clientVersion: manifest.version,
            requestedPermissions: Array(manifest.requiredPermissions).sorted { $0.rawValue < $1.rawValue }
        )
        try client.send(MacHooWireMessage(payload: .handshake(handshake)))

        try await plugin.activate(in: bridgeContext)
        isStarted = true

        if let reloadStateURL,
           let envelope = try PluginReloadStateStore.read(
               from: reloadStateURL,
               expectedPluginID: manifest.id,
               consume: true
           )
        {

            await plugin.restoreReloadState(envelope.payload, in: bridgeContext)

        }

        try? client.send(
            MacHooWireMessage(
                payload: .reloadNotice(
                    ReloadNoticePayload(
                        pluginID: manifest.id,
                        phase: .ready,
                        generation: generation
                    )
                )
            )
        )

    }

    /// Captures state for an impending hot-reload (when `preparingForReload` is `true`), deactivates
    /// `plugin`, and disconnects cleanly from the host.
    public func stop(preparingForReload: Bool = false) async {

        guard isStarted else {

            client.disconnect()
            return

        }

        isStarted = false
        let pluginID = plugin.manifest.id

        if preparingForReload {

            if let reloadStateURL, let stateData = plugin.captureReloadState() {

                let envelope = PluginReloadEnvelope(
                    pluginID: pluginID,
                    generation: generation,
                    payload: stateData
                )
                try? PluginReloadStateStore.write(envelope, to: reloadStateURL)

            }

            try? client.send(
                MacHooWireMessage(
                    payload: .reloadNotice(
                        ReloadNoticePayload(
                            pluginID: pluginID,
                            phase: .prepare,
                            generation: generation
                        )
                    )
                )
            )

        }

        await plugin.deactivate()

        if !preparingForReload {

            try? client.send(
                MacHooWireMessage(
                    payload: .activityDismiss(ActivityDismissPayload(pluginID: pluginID))
                )
            )

        }

        client.disconnect()
        context = nil

    }

    private func sendCapabilityRequest(pluginID: String, action: String, arguments: [String: String]) throws {

        try client.send(
            MacHooWireMessage(
                payload: .capabilityRequest(
                    CapabilityRequestPayload(
                        pluginID: pluginID,
                        capabilityAction: action,
                        arguments: arguments
                    )
                )
            )
        )

    }

    private func handleIncoming(_ message: MacHooWireMessage) {

        switch message.payload {
        case .pluginAction(let payload):
            guard payload.pluginID == plugin.manifest.id, let context else { return }
            let action = payload.makeAction()
            Task { @MainActor in
                try? await plugin.handleAction(action, in: context)
            }

        case .hostEvent(let event):
            applyHostEvent(event)

        case .ack, .error, .handshake, .activityUpsert, .activityDismiss, .capabilityRequest, .reloadNotice,
             .surfaceUpsert, .surfaceDismiss, .contributionSync, .mcpResult:
            break
        }

    }

    private func applyHostEvent(_ event: HostEventPayload) {

        switch event.kind {
        case .capsLockChanged:
            if let value = try? event.decode(CapsLockEvent.self) {

                capabilities.pushCapsLock(value)

            }
        case .screenLockChanged:
            if let value = try? event.decode(Bool.self) {

                capabilities.pushScreenLock(value)

            }
        case .displaySleepChanged:
            if let value = try? event.decode(Bool.self) {

                capabilities.pushDisplaySleep(value)

            }
        case .batteryChanged:
            if let value = try? event.decode(SystemBatterySnapshot.self) {

                capabilities.pushBattery(value)

            }
        case .notificationRequest:
            if let value = try? event.decode(NotificationRequestEvent.self) {

                capabilities.pushNotificationRequest(value)

            }
        case .notificationCode:
            if let value = try? event.decode(NotificationCodeEvent.self) {

                capabilities.pushNotificationCode(value)

            }
        case .outgoingTransfer:
            if let value = try? event.decode(TransferEvent.self) {

                capabilities.pushOutgoingTransfer(value)

            }
        case .mediaPlayback:
            if let value = try? event.decode(MediaPlaybackSnapshot?.self) {

                capabilities.pushMediaPlayback(value)

            }
        case .weather:
            if let value = try? event.decode(WeatherSnapshot?.self) {

                capabilities.pushWeather(value)

            }
        case .vpnChanged:
            if let value = try? event.decode(VPNSnapshot?.self) {

                capabilities.pushVPN(value)

            }
        case .networkChanged:
            if let value = try? event.decode(NetworkStatusSnapshot.self) {

                capabilities.pushNetwork(value)

            }
        case .driveEvent:
            if let value = try? event.decode(MountedDriveEvent.self) {

                capabilities.pushDriveEvent(value)

            }
        case .overlayChanged:
            if let value = try? event.decode(OverlaySurfaceUpdate.self) {

                capabilities.pushOverlayUpdate(value)

            }
        case .environmentChanged:
            if let value = try? event.decode(HostEnvironmentInfo.self) {

                context?.environment = value

            }
        case .clipboardChanged:
            if let value = try? event.decode(ClipboardEntrySnapshot.self) {

                capabilities.pushClipboard(value)

            }
        case .activeAppChanged:
            if let value = try? event.decode(ActiveAppSnapshot.self) {

                capabilities.pushActiveApp(value)

            }
        case .systemStatsChanged:
            if let value = try? event.decode(SystemStatsSnapshot.self) {

                capabilities.pushSystemStats(value)

            }
        case .calendarChanged:
            if let value = try? event.decode([CalendarEventSummary].self) {

                capabilities.pushCalendarEvents(value)

            }
        case .focusChanged:
            if let value = try? event.decode(FocusStateSnapshot.self) {

                capabilities.pushFocus(value)

            }
        case .audioDeviceChanged:
            if let value = try? event.decode(AudioDeviceSnapshot.self) {

                capabilities.pushAudioDevice(value)

            }
        case .shelfFileDropped:
            if let value = try? event.decode(ShelfFileDropEvent.self) {

                capabilities.pushFileDrop(value)

            }
        case .urlRoute:
            if let value = try? event.decode(URLRouteEvent.self) {

                capabilities.pushURLRoute(value)

            }
        case .mcpToolInvoked:
            if let value = try? event.decode(MCPToolInvocationEvent.self) {

                capabilities.pushMCPInvocation(value)

            }
        }

    }

}

@MainActor
private final class IPCPluginContext: MacHooHostContext {

    let pluginID: String
    var environment: HostEnvironmentInfo = .default
    let storage: any PluginStorage
    let capabilities: any HostCapabilities

    private let client: MacHooIPCClient
    private var activeByID: [String: NotchActivity] = [:]

    init(
        pluginID: String,
        storage: any PluginStorage,
        capabilities: any HostCapabilities,
        client: MacHooIPCClient
    ) {

        self.pluginID     = pluginID
        self.storage      = storage
        self.capabilities = capabilities
        self.client       = client

    }

    func publish(_ activity: NotchActivity) throws {

        guard activity.pluginID == pluginID else {

            throw MacHooError.pluginIDMismatch(expected: pluginID, actual: activity.pluginID)

        }

        try activity.validate()

        if activity.state == .dismissed {

            activeByID.removeValue(forKey: activity.id)
            try client.send(
                MacHooWireMessage(
                    payload: .activityDismiss(ActivityDismissPayload(pluginID: pluginID, activityID: activity.id))
                )
            )
            return

        }

        activeByID[activity.id] = activity
        let payload = try ActivityUpsertPayload(activity: activity)
        try client.send(MacHooWireMessage(payload: .activityUpsert(payload)))

    }

    func update(_ activity: NotchActivity) throws {

        guard activeByID[activity.id] != nil else {

            throw MacHooError.activityNotFound(pluginID: pluginID, activityID: activity.id)

        }

        try publish(activity)

    }

    func dismissActivity(id activityID: String) {

        activeByID.removeValue(forKey: activityID)
        try? client.send(
            MacHooWireMessage(
                payload: .activityDismiss(ActivityDismissPayload(pluginID: pluginID, activityID: activityID))
            )
        )

    }

    func dismissAllActivities() {

        activeByID.removeAll()
        try? client.send(
            MacHooWireMessage(
                payload: .activityDismiss(ActivityDismissPayload(pluginID: pluginID))
            )
        )

    }

    func dispatch(_ action: PluginAction) async throws {

        try client.send(
            MacHooWireMessage(
                payload: .pluginAction(PluginActionPayload(action: action))
            )
        )

    }

    func activeActivities() -> [NotchActivity] {

        activeByID.values.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.id < rhs.id
        }

    }

}
