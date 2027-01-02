import Foundation
import MacHooUI

// MARK: - Out-of-Process Runner

/// Runs a `MacHooPlugin` out-of-process over `MacHooIPCClient` with full host capability bridging
/// and state handoff across live hot-reloads.
@MainActor
public final class MacHooOutOfProcessRunner {

    // MARK: - Properties

    /// The plugin instance hosted by this out-of-process runner.
    public let plugin: any MacHooPlugin

    /// The Unix domain socket client communicating with the host's `MacHooIPCServer`.
    public let client: MacHooIPCClient

    /// The mutable capability bridge forwarding outbound requests over IPC and fanning out host events.
    public let capabilities: DefaultHostCapabilities

    /// The scoped persistent storage assigned to `plugin`.
    public let storage: any PluginStorage

    private let reloadStateURL: URL?
    private let checkpointStateURL: URL?
    private let generation: UInt64
    private let reloadEpoch: UUID?
    private let developmentSession: UUID?
    private let predecessor: UInt64?
    private let checkpointRecovery: Bool
    private let replayCheckpointOnLaunch: Bool
    private var context: IPCPluginContext?
    private var isStarted = false
    private var termination: AsyncStream<Bool>.Continuation?
    private var isStarting = false
    private var teardown: Task<Void, Never>?
    private var pendingRestore: Data?
    private var restored = false
    private var pendingActions: [PluginAction] = []
    private var actions: [UUID: Task<Void, Never>] = [:]
    private var pendingMediaCommands: [String: (CheckedContinuation<MediaCommandResult, any Error>, Task<Void, Never>)] = [:]
    private var pendingIntentInvocations: [String: (CheckedContinuation<ExtensionIntentResult, any Error>, Task<Void, Never>)] = [:]

    // MARK: - Lifecycle

    /// Creates an out-of-process plugin runner configured for local Unix domain socket IPC.
    ///
    /// - Parameters:
    ///   - plugin: The plugin instance to host out-of-process.
    ///   - socketURL: The host IPC socket URL; defaults to `MacHooSDK.defaultSocketURL`.
    ///   - reloadStateURL: An optional atomic state-handoff file path used across hot-reloads;
    ///     defaults to the path in `MacHooSDK.reloadStateEnvironmentKey` when present.
    ///   - generation: The monotonic hot-reload generation number; defaults to `MACHOO_RELOAD_GENERATION` or `1`.
    ///   - predecessor: The last successfully activated generation, including across a failed replacement.
    ///   - storage: An optional custom storage backend; defaults to `UserDefaultsPluginStorage` scoped to `plugin`.
    ///   - checkpointStateURL: Optional private development-only crash-recovery checkpoint file path;
    ///     defaults to `PluginReloadStateStore.checkpointEnvironmentKey` when present.
    ///   - developmentSession: Optional development session UUID scoping dev-only checkpoints;
    ///     defaults to `MACHOO_DEVELOPMENT_SESSION` when present.
    ///   - checkpointRecovery: Explicitly opts this development runner into saving confirmed
    ///     `captureReloadState()` checkpoints and replaying them after an unexpected crash restart.
    ///     Defaults to `false` so unopted plugins keep legacy cold-restart behavior.
    ///   - replayCheckpointOnLaunch: Set to `true` only by the dev supervisor when restarting after
    ///     an unexpected exit (`PluginReloadStateStore.checkpointReplayEnvironmentKey == "1"`).
    public init(
        plugin: any MacHooPlugin,
        socketURL: URL = MacHooSDK.defaultSocketURL,
        reloadStateURL: URL? = ProcessInfo.processInfo.environment[MacHooSDK.reloadStateEnvironmentKey]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) },
        generation: UInt64 = UInt64(ProcessInfo.processInfo.environment["MACHOO_RELOAD_GENERATION"] ?? "1") ?? 0,
        reloadEpoch: UUID? = ProcessInfo.processInfo.environment["MACHOO_RELOAD_EPOCH"].flatMap(UUID.init(uuidString:)),
        predecessor: UInt64? = UInt64(ProcessInfo.processInfo.environment["MACHOO_PREDECESSOR"] ?? ""),
        storage: (any PluginStorage)? = nil,
        checkpointStateURL: URL? = ProcessInfo.processInfo.environment[PluginReloadStateStore.checkpointEnvironmentKey]
            .flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) },
        developmentSession: UUID? = ProcessInfo.processInfo.environment["MACHOO_DEVELOPMENT_SESSION"]
            .flatMap(UUID.init(uuidString:)),
        checkpointRecovery: Bool = false,
        replayCheckpointOnLaunch: Bool = ProcessInfo.processInfo.environment[PluginReloadStateStore.checkpointReplayEnvironmentKey] == "1"
    ) {

        self.plugin                   = plugin
        self.client                   = MacHooIPCClient(socketURL: socketURL)
        self.capabilities             = DefaultHostCapabilities()
        self.reloadStateURL           = reloadStateURL
        self.checkpointStateURL       = checkpointStateURL
        self.generation               = generation
        self.reloadEpoch              = reloadEpoch
        self.developmentSession       = developmentSession
        self.predecessor              = predecessor ?? (generation > 1 ? generation - 1 : nil)
        self.storage                  = storage ?? UserDefaultsPluginStorage(pluginID: plugin.manifest.id)
        self.checkpointRecovery       = checkpointRecovery
        self.replayCheckpointOnLaunch = replayCheckpointOnLaunch

    }

    // MARK: - Public API

    /// Dedicated executable entry point. Waits without polling and hands off state on a development reload.
    /// Use once from the main executable. It owns SIGUSR1, SIGINT and SIGTERM until the process exits.
    public func runUntilStopped() async throws {

        guard termination == nil, !isStarted, !isStarting else { throw MacHooServiceError.inactive }
        let (events, continuation) = AsyncStream<Bool>.makeStream(bufferingPolicy: .bufferingOldest(1))
        termination = continuation
        let startup = Task { @MainActor in try await start() }
        let sources = [SIGUSR1, SIGINT, SIGTERM].map { number in

            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler {

                startup.cancel()
                continuation.yield(number == SIGUSR1)

            }
            source.resume()
            return source

        }
        defer {

            continuation.finish()
            termination = nil
            for source in sources { source.cancel() }

        }
        try await withTaskCancellationHandler {

            try await startup.value

        } onCancel: {

            startup.cancel()

        }
        var iterator = events.makeAsyncIterator()
        let reload = await iterator.next() ?? false
        await stop(preparingForReload: reload)

    }

    /// Connects to the host socket, completes the wire handshake, activates `plugin`, and restores
    /// any pending hot-reload state.
    ///
    /// Calling `start()` when already started returns without reconnecting.
    ///
    /// - Throws: `MacHooError` if manifest validation, IPC connection, handshake, reload state decoding,
    ///   or `MacHooPlugin.activate(in:)` fails.
    public func start() async throws {

        if let teardown { await teardown.value }
        guard !isStarted else { return }
        guard !isStarting, context == nil else { throw MacHooServiceError.inactive }
        isStarting = true
        defer { isStarting = false }
        pendingRestore = nil
        restored = false

        let manifest = plugin.manifest
        try manifest.validate()
        try Task.checkCancellation()
        guard generation > 0, predecessor.map({ $0 > 0 && $0 < generation }) ?? true else {

            throw MacHooError.reloadStateInvalid(reason: "Invalid launch generation or predecessor.")

        }
        let snapshot = try reloadStateURL.flatMap {

            try PluginReloadStateStore.load(from: $0, expectedPluginID: manifest.id)

        }
        // A host restart can reset the generation counter. Keep another epoch's snapshot untouched.
        let handoff = snapshot?.envelope.epoch == reloadEpoch ? snapshot : nil
        if let handoff {

            guard handoff.envelope.snapshotKind == .handoff else {

                throw MacHooError.reloadStateInvalid(reason: "Expected a graceful reload handoff envelope.")

            }
            if let envelopeSession = handoff.envelope.developmentSession, envelopeSession != developmentSession {

                throw MacHooError.reloadStateInvalid(reason: "Reload state belongs to a different development session.")

            }
            if !acceptsState(generation: handoff.envelope.generation) {

                throw MacHooError.reloadStateInvalid(reason: "Reload state belongs to a different generation.")

            }

        }

        // Only consider a development-only crash checkpoint when no graceful handoff is present,
        // the runner explicitly opted in, the dev supervisor requested replay after an unexpected
        // exit, and the checkpoint belongs to this exact plugin, dev session, epoch, and predecessor.
        var checkpoint: PluginReloadStateStore.Pending?
        if handoff == nil,
           checkpointRecovery,
           replayCheckpointOnLaunch,
           let checkpointStateURL,
           let developmentSession,
           let reloadEpoch,
           let expectedPredecessor = predecessor
        {

            checkpoint = try PluginReloadStateStore.loadCheckpoint(
                from: checkpointStateURL,
                expectedPluginID: manifest.id,
                expectedGeneration: expectedPredecessor,
                expectedEpoch: reloadEpoch,
                expectedDevelopmentSession: developmentSession,
                ignoringForeignEpoch: true
            )

        }

        pendingRestore = handoff?.envelope.payload ?? checkpoint?.envelope.payload
        try client.connect()

        // Wire every outbound capability hook BEFORE handshake and activate(in:) so capability calls
        // issued synchronously inside activate(in:) actually hit the socket instead of vanishing into nil.
        let pluginID = manifest.id
        capabilities.onRespondToRequestWithToken = { [weak self] requestID, instanceToken, actionID in
            guard let self else { throw MacHooServiceError.inactive }
            var arguments = ["requestID": requestID, "actionID": actionID]
            if let instanceToken, !instanceToken.isEmpty {

                arguments["instanceToken"] = instanceToken

            }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "notification.respond",
                arguments: arguments
            )
        }
        capabilities.onRevealFile = { [weak self] url in
            guard let self else { throw MacHooServiceError.inactive }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "transfer.reveal",
                arguments: ["path": url.path]
            )
        }
        capabilities.onMediaCommand = { [weak self] command in
            guard let self else { throw MacHooServiceError.inactive }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "media.command",
                arguments: ["command": command.rawValue]
            )
        }
        capabilities.onHaptic = { [weak self] style in
            // Haptics are strictly fire-and-forget; never blow up a user action because a tap failed to serialize.
            try? self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "haptic.play",
                arguments: ["style": style.rawValue]
            )
        }
        capabilities.onRefreshVPN = { [weak self] in
            guard let self else { throw MacHooServiceError.inactive }
            _ = try await self.sendCapabilityRPC(pluginID: pluginID, action: "vpn.refresh", arguments: [:])
        }
        capabilities.onEjectDriveWithToken = { [weak self] volumeUUID, connectionToken in
            guard let self else { throw MacHooServiceError.inactive }
            var arguments = ["volumeUUID": volumeUUID]
            if let connectionToken, !connectionToken.isEmpty {

                arguments["connectionToken"] = connectionToken

            }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "drive.eject",
                arguments: arguments
            )
        }
        capabilities.onAcquireSleepAssertion = { [weak self] state in
            guard let self else { throw MacHooServiceError.inactive }
            var args = [
                "assertionID": state.assertionID,
                "mode": state.mode.rawValue,
                "reason": state.reason
            ]
            if let expiresAt = state.expiresAt {

                args["expiresAt"] = ISO8601DateFormatter().string(from: expiresAt)

            }
            _ = try await self.sendCapabilityRPC(pluginID: pluginID, action: "sleep.acquire", arguments: args)
        }
        capabilities.onReleaseSleepAssertion = { [weak self] assertionID in
            guard let self else { throw MacHooServiceError.inactive }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "sleep.release",
                arguments: ["assertionID": assertionID]
            )
        }
        capabilities.overlayPluginID = pluginID
        capabilities.onPresentOverlay = { [weak self] descriptor, metadata in
            guard let self else { throw MacHooServiceError.inactive }
            guard descriptor.pluginID == pluginID else {

                throw MacHooError.invalidWirePayload(reason: "An overlay must belong to the active plugin.")

            }
            var args = metadata
            args["surfaceID"]             = descriptor.id
            args["title"]                 = descriptor.title
            args["level"]                 = descriptor.level.rawValue
            args["spansAllDisplays"]      = descriptor.spansAllDisplays ? "true" : "false"
            args["releaseOnDisplaySleep"] = descriptor.releaseOnDisplaySleep ? "true" : "false"
            _ = try await self.sendCapabilityRPC(pluginID: pluginID, action: "overlay.present", arguments: args)
        }
        capabilities.onPresentOverlayContent = { [weak self] descriptor, content in
            guard let self else { throw MacHooServiceError.inactive }
            guard descriptor.pluginID == pluginID else {

                throw MacHooError.invalidWirePayload(reason: "An overlay must belong to the active plugin.")

            }
            let contentJSON = try OverlayContentCodec.validateAndEncode(descriptor: descriptor, content: content)
            let args: [String: String] = [
                "surfaceID": descriptor.id,
                "title": descriptor.title,
                "level": descriptor.level.rawValue,
                "spansAllDisplays": descriptor.spansAllDisplays ? "true" : "false",
                "releaseOnDisplaySleep": descriptor.releaseOnDisplaySleep ? "true" : "false",
                "contentJSON": contentJSON
            ]
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "overlay.presentContent",
                arguments: args,
                acceptLegacyAck: false
            )
        }
        capabilities.onDismissOverlay = { [weak self] surfaceID in
            guard let self else { throw MacHooServiceError.inactive }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "overlay.dismiss",
                arguments: ["surfaceID": surfaceID]
            )
        }
        capabilities.onWriteClipboard = { [weak self] text in
            guard let self else { throw MacHooServiceError.inactive }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "clipboard.write",
                arguments: ["text": text]
            )
        }
        capabilities.onRunShortcut = { [weak self] name, input in
            guard let self else { throw MacHooServiceError.inactive }
            var arguments = ["name": name]
            if let input { arguments["input"] = input }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "shortcuts.run",
                arguments: arguments
            )
        }
        capabilities.onPublishSurface = { [weak self] surface in
            try surface.validate()
            guard let self else { throw MacHooServiceError.inactive }
            try await self.accept(.init(payload: .surfaceUpsert(surface)))
        }
        capabilities.onPatchSurface = { [weak self] patch in
            try patch.validate()
            guard let self else { throw MacHooServiceError.inactive }
            try await self.accept(.init(payload: .surfacePatch(patch)))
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
            guard let self else { throw MacHooServiceError.inactive }
            try await self.accept(.init(payload: .contributionSync(payload)))
        }
        capabilities.onSubmitMCPResult = { [weak self] result in
            try result.validate()
            try self?.client.send(MacHooWireMessage(payload: .mcpResult(result)))
        }
        capabilities.onSubmitLauncherResults = { [weak self] payload in
            try payload.validate()
            try self?.client.send(MacHooWireMessage(payload: .launcherResult(payload)))
        }
        capabilities.onSubmitExtensionIntentResult = { [weak self] result in
            try self?.client.send(MacHooWireMessage(payload: .extensionIntentResult(result)))
        }
        capabilities.onRegisterHotkey = { [weak self] binding in
            try binding.validate()
            guard let self else { throw MacHooServiceError.inactive }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "hotkey.register",
                arguments: [
                    "id": binding.id,
                    "title": binding.title,
                    "key": binding.key,
                    "modifiers": binding.modifiers.joined(separator: ",")
                ]
            )
        }
        capabilities.onUnregisterHotkey = { [weak self] id in
            guard let self else { throw MacHooServiceError.inactive }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "hotkey.unregister",
                arguments: ["id": id]
            )
        }
        capabilities.onPerformWindowSnap = { [weak self] snap in
            guard let self else { throw MacHooServiceError.inactive }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "window.snap",
                arguments: ["action": snap.rawValue]
            )
        }
        capabilities.onMediaCommandRequest = { [weak self] request in
            guard let self else {

                return MediaCommandResult(
                    requestID: request.requestID,
                    status: .rejected,
                    reason: "Out-of-process runner unavailable."
                )

            }
            return try await self.dispatchMediaCommandV2(request, pluginID: pluginID)
        }
        capabilities.onReadSecret = { [weak self] key in
            guard let self else { return nil }
            let resp = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "secrets.get",
                arguments: ["key": key]
            )
            struct SecretReadReply: Decodable { let value: String? }
            return try resp.decode(SecretReadReply.self).value
        }
        capabilities.onWriteSecret = { [weak self] value, key in
            guard let self else { return }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "secrets.set",
                arguments: ["key": key, "value": value]
            )
        }
        capabilities.onDeleteSecret = { [weak self] key in
            guard let self else { return }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "secrets.delete",
                arguments: ["key": key]
            )
        }
        capabilities.onAuthorizeOAuth = { [weak self] request in
            guard let self else { return OAuthTokenStatus(providerID: request.providerID, isAuthorized: false) }
            try request.validate()
            let resp = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "oauth.authorize",
                arguments: [
                    "providerID": request.providerID,
                    "authorizationURL": request.authorizationURL,
                    "tokenURL": request.tokenURL,
                    "clientID": request.clientID,
                    "scopes": request.scopes.joined(separator: " "),
                    "callbackScheme": request.callbackScheme
                ],
                timeoutSeconds: 60.0
            )
            return try resp.decode(OAuthTokenStatus.self)
        }
        capabilities.onOAuthStatus = { [weak self] providerID in
            guard let self else { return OAuthTokenStatus(providerID: providerID, isAuthorized: false) }
            let resp = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "oauth.status",
                arguments: ["providerID": providerID]
            )
            return try resp.decode(OAuthTokenStatus.self)
        }
        capabilities.onRevokeOAuth = { [weak self] providerID in
            guard let self else { return }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "oauth.revoke",
                arguments: ["providerID": providerID]
            )
        }
        capabilities.onQueryActiveWindow = { [weak self] in
            guard let self else { return nil }
            let resp = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "window.active",
                arguments: [:]
            )
            guard let json = resp.payloadJSON, json != "null" else { return nil }
            return try resp.decode(WindowFrameSnapshot?.self)
        }
        capabilities.onPresentFileDialog = { [weak self] request in
            guard let self else { return FileDialogResult(cancelled: true) }
            var args: [String: String] = [
                "mode": request.mode,
                "prompt": request.prompt,
                "allowsMultiple": request.allowsMultipleSelection ? "true" : "false",
                "canChooseDirectories": request.canChooseDirectories ? "true" : "false",
                "allowedTypes": request.allowedContentTypes.joined(separator: ",")
            ]
            if let suggested = request.suggestedFileName { args["suggestedFileName"] = suggested }
            let resp = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "fileDialog.pick",
                arguments: args,
                timeoutSeconds: 60.0
            )
            return try resp.decode(FileDialogResult.self)
        }
        capabilities.onRunAIAssist = { [weak self] request in
            guard let self else { return AIAssistResponse(outputText: "", isOnDevice: false) }
            try request.validate()
            let resp = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "ai.assist",
                arguments: [
                    "task": request.task.rawValue,
                    "inputText": request.inputText,
                    "labels": request.labels.joined(separator: "\u{1F}")
                ],
                timeoutSeconds: 30.0
            )
            return try resp.decode(AIAssistResponse.self)
        }
        capabilities.onInvokeExtensionIntent = { [weak self] invocation in
            guard let self else {

                return ExtensionIntentResult(
                    invocationID: invocation.invocationID,
                    pluginID: invocation.targetPluginID,
                    intentID: invocation.intentID,
                    isError: true,
                    errorMessage: "Out-of-process runner unavailable."
                )

            }
            return try await self.dispatchExtensionIntent(invocation, pluginID: pluginID)
        }
        capabilities.onPostNotification = { [weak self] request in
            guard let self else { return }
            try request.validate()
            var args: [String: String] = [
                "id": request.id,
                "title": request.title,
                "body": request.body
            ]
            if let subtitle = request.subtitle { args["subtitle"] = subtitle }
            if let cue = request.soundCue { args["soundCue"] = cue.rawValue }
            if !request.actionIDs.isEmpty { args["actionIDs"] = request.actionIDs.joined(separator: ",") }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "notification.post",
                arguments: args
            )
        }
        capabilities.onOpenURL = { [weak self] url in
            guard let self else { return }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "system.openURL",
                arguments: ["url": url.absoluteString]
            )
        }
        capabilities.onOpenApplication = { [weak self] bundleID in
            guard let self else { return }
            _ = try await self.sendCapabilityRPC(
                pluginID: pluginID,
                action: "system.openApp",
                arguments: ["bundleID": bundleID]
            )
        }
        capabilities.onPlaySoundCue = { [weak self] cue in
            try? self?.sendCapabilityRequest(
                pluginID: pluginID,
                action: "audioCue.play",
                arguments: ["cue": cue.rawValue]
            )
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
        client.connectionEnded = { [weak self] in

            guard let self else { return }
            termination?.finish()
            failAllPendingCorrelations(reason: "Host IPC socket disconnected.")
            cancelActions()
            capabilities.invalidateSession()
            // Activation itself can be suspended in a service wait. Release that wait before checking readiness.
            (plugin as? MacHooFeature)?.services?.lifetime.disconnect()
            guard isStarted else { return }
            isStarted = false
            teardown = Task { @MainActor [self] in

                await plugin.deactivate()
                context = nil
                teardown = nil

            }

        }

        let permissions = manifest.requiredPermissions
        var requested: [HostEventKind] = [.permissionsChanged]
        if permissions.contains(.systemEvents) { requested.append(.capsLockChanged) }
        if permissions.contains(.vpn) { requested.append(.vpnChanged) }
        if permissions.contains(.drives) { requested.append(.driveEvent) }
        if permissions.contains(.network) { requested.append(.networkChanged) }
        if permissions.contains(.sleepAssertion) { requested.append(.sleepAssertionChanged) }
        let handshake = HandshakePayload(
            pluginID: manifest.id,
            clientName: manifest.name,
            clientVersion: manifest.version,
            requestedPermissions: permissions.sorted { $0.rawValue < $1.rawValue },
            additionalEvents: requested,
            reloadGeneration: generation,
            predecessorGeneration: predecessor,
            developmentSession: developmentSession
        )
        do {

            if permissions.contains(.weather) { capabilities.begin_weather_activation() }
            try await accept(.init(payload: .handshake(handshake)))
            try Task.checkCancellation()
            guard client.isConnected else { throw MacHooServiceError.inactive }
            try await plugin.activate(in: bridgeContext)
            // The host can clear weather before its handshake reply or while activate(in:) is suspended.
            if !Task.isCancelled { capabilities.finish_weather_activation() }
            try Task.checkCancellation()
            guard client.isConnected else { throw MacHooServiceError.inactive }

            // Both the host and supervisor can carry the same bytes. Keep the file until readiness succeeds.
            try await restorePending(in: bridgeContext)
            try await accept(.init(payload: .reloadNotice(.init(
                pluginID: manifest.id, phase: .ready, generation: generation
            ))))
            // A legacy host may send the handoff concurrently with the readiness acknowledgement.
            try await restorePending(in: bridgeContext)
            // Stage before signaling so even an immediate exit has a checkpoint. The old handoff
            // remains the rollback source until the supervisor can observe this generation.
            let staged = writeDevelopmentCheckpoint()
            do {

                if let path = ProcessInfo.processInfo.environment["MACHOO_READY_FILE"], !path.isEmpty {

                    try Data(String(generation).utf8).write(to: URL(fileURLWithPath: path), options: .withoutOverwriting)

                }

            } catch {

                if staged {

                    removeOwnedCheckpointIfPresent()
                    if let checkpoint, let checkpointStateURL {

                        try PluginReloadStateStore.write(checkpoint.envelope, to: checkpointStateURL)

                    }

                }
                throw error

            }
            try? handoff?.consume()
            if !staged { try? checkpoint?.consume() }
            isStarted = true
            let buffered = pendingActions
            pendingActions.removeAll()
            for action in buffered { dispatch(action, in: bridgeContext) }

        } catch {

            cancelActions()
            pendingRestore = nil
            await plugin.deactivate()
            client.disconnect()
            context = nil
            throw error

        }

    }

    /// Captures and persists a bounded development-only crash-recovery checkpoint for the current
    /// confirmed generation using `MacHooPlugin.captureReloadState()`.
    ///
    /// Returns `false` while inactive, outside an opted-in session, or when the snapshot cannot
    /// be saved. A nil snapshot clears the current generation's checkpoint.
    @discardableResult
    public func saveReloadCheckpoint() -> Bool {

        guard isStarted else { return false }
        return writeDevelopmentCheckpoint()

    }

    /// Captures ephemeral reload state when `preparingForReload` is `true`, deactivates `plugin`,
    /// and disconnects from the host socket.
    ///
    /// - Parameter preparingForReload: Pass `true` during a live hot-reload swap so the host retains
    ///   existing visuals during the grace period instead of dismissing them immediately.
    public func stop(preparingForReload: Bool = false) async {

        if let teardown { await teardown.value }
        guard isStarted else {

            client.disconnect()
            return

        }

        isStarted = false
        cancelActions()
        let pluginID = plugin.manifest.id

        // Order matters: snapshot state and arm the host's reload grace window BEFORE deactivate()
        // runs, and skip .activityDismiss on reload so the notch keeps painting across process exit.
        if preparingForReload {

            if let stateData = plugin.captureReloadState() {

                if stateData.count <= ReloadStatePayload.maxStateBytes {

                    try? client.send(
                        MacHooWireMessage(
                            payload: .reloadSaveState(
                                ReloadStatePayload(
                                    pluginID: pluginID,
                                    generation: generation,
                                    stateData: stateData
                                )
                            )
                        )
                    )

                }
                if let reloadStateURL {

                    let envelope = PluginReloadEnvelope(
                        pluginID: pluginID,
                        generation: generation,
                        epoch: reloadEpoch,
                        payload: stateData,
                        developmentSession: developmentSession,
                        kind: .handoff
                    )
                    try? PluginReloadStateStore.write(envelope, to: reloadStateURL)

                }

            }

            removeOwnedCheckpointIfPresent()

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

            removeOwnedCheckpointIfPresent()
            try? client.send(
                MacHooWireMessage(
                    payload: .activityDismiss(ActivityDismissPayload(pluginID: pluginID))
                )
            )

        }

        failAllPendingCorrelations(reason: "Out-of-process runner stopped.")
        client.disconnect()
        context = nil

    }

    // MARK: - Private Helpers

    private func accept(_ message: MacHooWireMessage) async throws {

        let response = try await client.sendRequest(message, timeoutSeconds: 5)
        switch response.payload {

        case .ack(let ack) where ack.accepted: return
        case .error(let failure):
            throw MacHooError.invalidWirePayload(reason: "\(failure.code.rawValue): \(failure.message)")
        default: throw MacHooError.invalidWirePayload(reason: "Host did not accept the request.")

        }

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

    private func sendCapabilityRPC(
        pluginID: String,
        action: String,
        arguments: [String: String],
        timeoutSeconds: Double = 10.0,
        acceptLegacyAck: Bool = true
    ) async throws -> CapabilityResponsePayload {

        try Task.checkCancellation()
        let message = MacHooWireMessage(
            payload: .capabilityRequest(
                CapabilityRequestPayload(
                    pluginID: pluginID,
                    capabilityAction: action,
                    arguments: arguments
                )
            )
        )
        let reply = try await client.sendRequest(message, timeoutSeconds: timeoutSeconds)
        switch reply.payload {
        case .capabilityResponse(let resp):
            guard resp.pluginID == pluginID else {

                throw MacHooError.invalidWirePayload(
                    reason: "Capability response pluginID '\(resp.pluginID)' does not match '\(pluginID)'."
                )

            }
            if resp.accepted {

                return resp

            }
            let message = resp.errorMessage ?? "Host rejected capability '\(action)'."
            if let code = resp.errorCode {

                throw MacHooError.invalidWirePayload(reason: "\(code.rawValue): \(message)")

            }
            throw MacHooError.invalidWirePayload(reason: message)
        case .ack(let ack):
            if ack.accepted && acceptLegacyAck {

                return CapabilityResponsePayload(
                    inReplyTo: ack.inReplyTo,
                    pluginID: pluginID,
                    accepted: true,
                    payloadJSON: ack.message
                )

            }
            if ack.accepted {

                throw MacHooError.invalidWirePayload(
                    reason: "Host did not confirm capability '\(action)' with a capability response."
                )

            }
            throw MacHooError.invalidWirePayload(
                reason: ack.message ?? "Host rejected capability '\(action)'."
            )
        case .error(let err):
            throw MacHooError.invalidWirePayload(reason: "\(err.code.rawValue): \(err.message)")
        default:
            throw MacHooError.invalidWirePayload(reason: "Unexpected reply frame for capability '\(action)'.")
        }

    }

    private func dispatchMediaCommandV2(
        _ request: MediaCommandRequest,
        pluginID: String
    ) async throws -> MediaCommandResult {

        var args: [String: String] = ["requestID": request.requestID]
        if let expectedTrack = request.expectedTrackID { args["expectedTrackID"] = expectedTrack }
        if let expectedSession = request.expectedSessionID { args["expectedSessionID"] = expectedSession }

        switch request.action {
        case .playPause:
            args["command"] = "playPause"
        case .nextTrack:
            args["command"] = "nextTrack"
        case .previousTrack:
            args["command"] = "previousTrack"
        case .seek(let seconds):
            args["command"] = "seek"
            args["seconds"] = String(seconds)
        case .setVolume(let volume):
            args["command"] = "setVolume"
            args["volume"]  = String(volume)
        case .setRepeatMode(let mode):
            args["command"] = "setRepeatMode"
            args["mode"]    = mode.rawValue
        case .setShuffle(let enabled):
            args["command"] = "setShuffle"
            args["enabled"] = enabled ? "true" : "false"
        case .setFavorite(let enabled):
            args["command"] = "setFavorite"
            args["enabled"] = enabled ? "true" : "false"
        case .playQueueItem(let id):
            args["command"] = "playQueueItem"
            args["itemID"]  = id
        case .moveQueueItem(let id, let beforeID):
            args["command"] = "moveQueueItem"
            args["itemID"]  = id
            if let beforeID { args["beforeID"] = beforeID }
        case .removeQueueItem(let id):
            args["command"] = "removeQueueItem"
            args["itemID"]  = id
        case .refreshQueue:
            args["command"] = "refreshQueue"
        case .selectOutputDevice(let id):
            args["command"]  = "selectOutputDevice"
            args["deviceID"] = id
        }

        let wire = MacHooWireMessage(
            payload: .capabilityRequest(
                CapabilityRequestPayload(
                    pluginID: pluginID,
                    capabilityAction: "media.command",
                    arguments: args
                )
            )
        )

        return try await withCheckedThrowingContinuation { continuation in

            let reqID = request.requestID
            let timer = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(10), tolerance: .milliseconds(200))
                guard !Task.isCancelled, let self,
                      let (pending, _) = self.pendingMediaCommands.removeValue(forKey: reqID)
                else { return }
                pending.resume(
                    returning: MediaCommandResult(
                        requestID: reqID,
                        status: .timedOut,
                        reason: "Timed out waiting for host media readback."
                    )
                )
            }
            pendingMediaCommands[reqID] = (continuation, timer)

            Task { @MainActor [weak self] in
                guard let self else { return }
                do {

                    let ackReply = try await self.client.sendRequest(wire, timeoutSeconds: 5.0)
                    switch ackReply.payload {
                    case .error(let err):
                        if let (pending, task) = self.pendingMediaCommands.removeValue(forKey: reqID) {

                            task.cancel()
                            pending.resume(
                                returning: MediaCommandResult(
                                    requestID: reqID,
                                    status: .rejected,
                                    reason: err.message
                                )
                            )

                        }
                    case .capabilityResponse(let resp) where !resp.accepted:
                        if let (pending, task) = self.pendingMediaCommands.removeValue(forKey: reqID) {

                            task.cancel()
                            pending.resume(
                                returning: MediaCommandResult(
                                    requestID: reqID,
                                    status: .rejected,
                                    reason: resp.errorMessage ?? "Media command rejected."
                                )
                            )

                        }
                    default:
                        break
                    }

                } catch {

                    if let (pending, task) = self.pendingMediaCommands.removeValue(forKey: reqID) {

                        task.cancel()
                        pending.resume(throwing: error)

                    }

                }
            }

        }

    }

    private func dispatchExtensionIntent(
        _ invocation: ExtensionIntentInvocation,
        pluginID: String
    ) async throws -> ExtensionIntentResult {

        var args: [String: String] = [
            "invocationID": invocation.invocationID,
            "targetPluginID": invocation.targetPluginID,
            "intentID": invocation.intentID,
            "payloadJSON": invocation.payloadJSON
        ]
        if let leaseToken = invocation.leaseToken { args["leaseToken"] = leaseToken }

        let wire = MacHooWireMessage(
            payload: .capabilityRequest(
                CapabilityRequestPayload(
                    pluginID: pluginID,
                    capabilityAction: "extensionIntent.invoke",
                    arguments: args
                )
            )
        )

        return try await withCheckedThrowingContinuation { continuation in

            let invID = invocation.invocationID
            let timer = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(15), tolerance: .milliseconds(250))
                guard !Task.isCancelled, let self,
                      let (pending, _) = self.pendingIntentInvocations.removeValue(forKey: invID)
                else { return }
                pending.resume(
                    returning: ExtensionIntentResult(
                        invocationID: invID,
                        pluginID: invocation.targetPluginID,
                        intentID: invocation.intentID,
                        isError: true,
                        errorMessage: "Timed out waiting for extension intent result."
                    )
                )
            }
            pendingIntentInvocations[invID] = (continuation, timer)

            Task { @MainActor [weak self] in
                guard let self else { return }
                do {

                    let ackReply = try await self.client.sendRequest(wire, timeoutSeconds: 5.0)
                    switch ackReply.payload {
                    case .error(let err):
                        if let (pending, task) = self.pendingIntentInvocations.removeValue(forKey: invID) {

                            task.cancel()
                            pending.resume(
                                returning: ExtensionIntentResult(
                                    invocationID: invID,
                                    pluginID: invocation.targetPluginID,
                                    intentID: invocation.intentID,
                                    isError: true,
                                    errorMessage: err.message
                                )
                            )

                        }
                    case .capabilityResponse(let resp) where !resp.accepted:
                        if let (pending, task) = self.pendingIntentInvocations.removeValue(forKey: invID) {

                            task.cancel()
                            pending.resume(
                                returning: ExtensionIntentResult(
                                    invocationID: invID,
                                    pluginID: invocation.targetPluginID,
                                    intentID: invocation.intentID,
                                    isError: true,
                                    errorMessage: resp.errorMessage ?? "Extension intent rejected."
                                )
                            )

                        }
                    default:
                        break
                    }

                } catch {

                    if let (pending, task) = self.pendingIntentInvocations.removeValue(forKey: invID) {

                        task.cancel()
                        pending.resume(throwing: error)

                    }

                }
            }

        }

    }

    private func failAllPendingCorrelations(reason: String) {

        let media = pendingMediaCommands
        pendingMediaCommands.removeAll()
        for (reqID, (continuation, timer)) in media {

            timer.cancel()
            continuation.resume(
                returning: MediaCommandResult(requestID: reqID, status: .rejected, reason: reason)
            )

        }

        let intents = pendingIntentInvocations
        pendingIntentInvocations.removeAll()
        for (invID, (continuation, timer)) in intents {

            timer.cancel()
            continuation.resume(
                returning: ExtensionIntentResult(
                    invocationID: invID,
                    pluginID: plugin.manifest.id,
                    isError: true,
                    errorMessage: reason
                )
            )

        }

    }

    private func cancelActions() {

        pendingActions.removeAll()
        for task in actions.values { task.cancel() }
        actions.removeAll()

    }

    private func dispatch(_ action: PluginAction, in context: IPCPluginContext) {

        let id = UUID()
        actions[id] = Task { @MainActor [weak self] in

            guard let self, !Task.isCancelled, self.context === context, isStarted else { return }
            defer { actions[id] = nil }
            do {

                try await plugin.handleAction(action, in: context)
                guard !Task.isCancelled, self.context === context, isStarted else { return }
                _ = writeDevelopmentCheckpoint()

            } catch {}

        }

    }

    private func writeDevelopmentCheckpoint() -> Bool {

        guard checkpointRecovery,
              let checkpointStateURL,
              let developmentSession,
              let reloadEpoch,
              generation > 0
        else { return false }

        guard let stateData = plugin.captureReloadState() else {

            removeOwnedCheckpointIfPresent()
            return false

        }
        guard stateData.count <= ReloadStatePayload.maxStateBytes else { return false }

        let envelope = PluginReloadEnvelope(
            pluginID: plugin.manifest.id,
            generation: generation,
            epoch: reloadEpoch,
            payload: stateData,
            developmentSession: developmentSession,
            kind: .checkpoint
        )
        do {

            // A misconfigured URL must never replace a handoff, another session or a newer worker.
            if let existing = try PluginReloadStateStore.load(from: checkpointStateURL, expectedPluginID: plugin.manifest.id) {

                let previous = existing.envelope
                guard previous.kind == .checkpoint, previous.epoch == reloadEpoch,
                      previous.developmentSession == developmentSession,
                      previous.generation == generation || (isStarting && previous.generation == predecessor)
                else { return false }

            }
            try PluginReloadStateStore.write(envelope, to: checkpointStateURL)
            return true

        } catch {

            return false

        }

    }

    private func removeOwnedCheckpointIfPresent() {

        guard checkpointRecovery,
              let checkpointStateURL,
              let developmentSession,
              let reloadEpoch
        else { return }
        PluginReloadStateStore.removeOwnedCheckpoint(
            at: checkpointStateURL,
            expectedPluginID: plugin.manifest.id,
            expectedGeneration: generation,
            expectedEpoch: reloadEpoch,
            expectedDevelopmentSession: developmentSession
        )

    }

    private func acceptsState(generation source: UInt64) -> Bool {

        // A legacy supervisor may not provide generation metadata. The host authenticates its session.
        guard let predecessor else { return ProcessInfo.processInfo.environment["MACHOO_RELOAD_GENERATION"] == nil }
        return source == predecessor && source < generation

    }

    private func restorePending(in context: IPCPluginContext) async throws {

        if let pendingRestore, !restored {

            restored = true
            self.pendingRestore = nil
            await plugin.restoreReloadState(pendingRestore, in: context)

        }
        try Task.checkCancellation()
        guard client.isConnected else { throw MacHooServiceError.inactive }

    }

    private func handleIncoming(_ message: MacHooWireMessage) {

        switch message.payload {
        case .pluginAction(let payload):
            guard payload.pluginID == plugin.manifest.id, let context else { return }
            let action = payload.makeAction()
            guard actions.count + pendingActions.count < 64 else { return }
            if isStarted { dispatch(action, in: context) }
            else if isStarting { pendingActions.append(action) }

        case .hostEvent(let event):
            applyHostEvent(event)

        case .reloadRestoreState(let saved):
            guard saved.pluginID == plugin.manifest.id, !restored, acceptsState(generation: saved.generation), let context,
                let data = try? saved.decodedStateData() else { return }
            if isStarting, pendingRestore == nil {

                pendingRestore = data

            } else if isStarted {

                restored = true
                let id = UUID()
                actions[id] = Task { @MainActor [weak self] in

                    guard let self, !Task.isCancelled, self.context === context else { return }
                    defer { actions[id] = nil }
                    await plugin.restoreReloadState(data, in: context)
                    guard !Task.isCancelled, self.context === context, isStarted else { return }
                    _ = writeDevelopmentCheckpoint()

                }

            }

        case .hibernateNotice(let notice):
            guard notice.pluginID == plugin.manifest.id else { return }
            Task { @MainActor in
                await stop(preparingForReload: true)
            }

        case .ack, .error, .handshake, .activityUpsert, .activityDismiss, .capabilityRequest,
             .capabilityResponse, .reloadNotice, .surfaceUpsert, .surfacePatch, .surfaceDismiss,
             .contributionSync, .mcpResult, .reloadSaveState, .launcherResult, .extensionIntentResult:
            break
        }

    }

    private func applyHostEvent(_ event: HostEventPayload) {

        if let target = event.targetPluginID, target != plugin.manifest.id { return }
        if let grants = capabilities.permissionReport?.granted, !event.kind.isAllowed(by: grants) { return }

        // Silent try? decoding keeps forward-compatible host event schema tweaks from wedging
        // the whole IPC dispatch loop for unrelated capabilities.
        switch event.kind {
        case .permissionsChanged:
            guard event.targetPluginID == plugin.manifest.id else { return }
            guard let update = try? event.decode(PermissionUpdate.self), update.granted.count <= 128 else {

                capabilities.pushPermissions([])
                return

            }
            var declared = plugin.manifest.requiredPermissions
            if declared.contains(.mediaControl) { declared.insert(.mediaRead) }
            let granted = Set(update.granted.compactMap(PluginPermission.init(rawValue:)))
            capabilities.pushPermissions(
                granted.intersection(declared),
                playerHandoff: declared.contains(.surfaceOverride) && update.granted.contains("floatingMediaPlayer")
            )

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
            // Avoid `try?` on optional decoding — Swift's SE-0230 flattens `Optional<T?>` and
            // silently swallows explicit JSON `null` playback-clear payloads.
            do {

                let value = try event.decode(MediaPlaybackSnapshot?.self)
                capabilities.pushMediaPlayback(value)

            } catch {}
        case .weather:
            // A malformed replacement must not leave the prior location available after a host change.
            capabilities.pushWeather(try? event.decode(WeatherSnapshot?.self))
        case .vpnChanged:
            do {

                let value = try event.decode(VPNSnapshot?.self)
                capabilities.pushVPN(value)

            } catch {}
        case .networkChanged:
            if let value = try? event.decode(NetworkStatusSnapshot.self) {

                capabilities.pushNetwork(value)

            }
        case .driveEvent:
            if let value = try? event.decode(MountedDriveEvent.self) {

                capabilities.pushDriveEvent(value)

            }
        case .sleepAssertionChanged:
            guard event.targetPluginID == plugin.manifest.id,
                  plugin.manifest.requiredPermissions.contains(.sleepAssertion),
                  capabilities.permissionReport?.granted?.contains(.sleepAssertion) == true
            else { return }
            // Avoid `try?` on optional decoding — Swift's SE-0230 flattens `Optional<T?>` and
            // silently swallows explicit JSON `null` lease-release payloads.
            do {

                let value = try event.decode(SleepAssertionState?.self)
                if let value, !value.isValidHostUpdate { return }
                capabilities.pushSleepAssertion(value)

            } catch {}
        case .overlayChanged:
            if let value = try? event.decode(OverlaySurfaceUpdate.self), value.descriptor.pluginID == plugin.manifest.id {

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
        case .mediaLyrics:
            do {

                let value = try event.decode(MediaLyricsSnapshot?.self)
                capabilities.pushMediaLyrics(value)

            } catch {}
        case .mediaCommandResult:
            if let value = try? event.decode(MediaCommandResult.self) {

                if let (continuation, timer) = pendingMediaCommands.removeValue(forKey: value.requestID) {

                    timer.cancel()
                    continuation.resume(returning: value)

                }
                capabilities.pushMediaCommandResult(value)

            }
        case .launcherQuery:
            if let value = try? event.decode(LauncherQueryEvent.self) {

                capabilities.pushLauncherQuery(value)

            }
        case .hotkeyTriggered:
            if let value = try? event.decode(HotkeyTriggeredEvent.self) {

                capabilities.pushHotkeyTriggered(value)

            }
        case .devicesChanged:
            if let value = try? event.decode([ConnectedDeviceSnapshot].self) {

                capabilities.pushConnectedDevices(value)

            }
        case .extensionIntentInvoked:
            if let value = try? event.decode(ExtensionIntentInvocation.self) {

                capabilities.pushExtensionIntent(value)

            }
        case .extensionIntentResult:
            if let value = try? event.decode(ExtensionIntentResult.self),
               let (continuation, timer) = pendingIntentInvocations.removeValue(forKey: value.invocationID)
            {

                timer.cancel()
                continuation.resume(returning: value)

            }
        case .capabilityResponse:
            break
        }

    }

}

// MARK: - Private IPC Host Context

@MainActor
private final class IPCPluginContext: MacHooHostContext {

    // MARK: - Properties

    let pluginID: String
    var environment: HostEnvironmentInfo = .default
    let storage: any PluginStorage
    let capabilities: any HostCapabilities

    private let client: MacHooIPCClient
    // Local shadow map lets update(_:) enforce .activityNotFound and activeActivities() answer
    // synchronously without blocking the main actor on a Unix socket round-trip.
    private var activeByID: [String: NotchActivity] = [:]

    // MARK: - Lifecycle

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

    // MARK: - MacHooHostContext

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
