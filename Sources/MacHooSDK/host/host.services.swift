import Foundation

public enum MacHooServiceError: Error, Equatable {

    case inactive
    case undeclared(PluginPermission)
    case denied(PluginPermission)
    case unavailable
    case invalidValue
    case command(MediaCommandStatus, String?)

}

/// One instance per activation. The host still authorizes every request against the current session.
@MainActor
@dynamicMemberLookup
public final class MacHooServices {

    public let context: any MacHooHostContext
    public let lifetime = MacHooLifetime()
    public let permissions: Set<PluginPermission>
    public var storage: any PluginStorage { context.storage }
    public var music: MacHooMusic { MacHooMusic(services: self) }

    public init(context: any MacHooHostContext, permissions: Set<PluginPermission>) {

        self.context = context
        self.permissions = permissions
        lifetime.track(context.capabilities.permissionReport)

    }

    /// Expose the actual capability interfaces without a second provider or a global registry.
    public subscript<Value>(dynamicMember path: KeyPath<any HostCapabilities, Value>) -> Value {

        context.capabilities[keyPath: path]

    }

    public var battery: MacHooState<SystemBatterySnapshot?> {

        power.battery

    }

    public var connectedDevices: MacHooState<[ConnectedDeviceSnapshot]> {

        let service = context.capabilities.devices
        return guardedState(
            requiring: .devices, fallback: [], current: { service.connectedDevices }, events: service.onDevicesChanged
        )

    }

    public func require(_ permission: PluginPermission) throws {

        switch status(for: permission) {

        case .inactive: throw MacHooServiceError.inactive
        case .undeclared: throw MacHooServiceError.undeclared(permission)
        case .denied: throw MacHooServiceError.denied(permission)
        case .unknown, .granted: return

        }

    }

    /// Publish standard host content with existing camera placement and activity behavior.
    public func show(
        _ title: String, subtitle: String? = nil, symbol: String? = nil, progress: Double? = nil,
        id: String = "notice"
    ) throws {

        guard lifetime.active else { throw MacHooServiceError.inactive }
        let content = NotchContent(title: title, subtitle: subtitle, symbolName: symbol, progress: progress)
        try content.validate()
        try context.publish(.init(id: id, pluginID: context.pluginID, content: content))

    }

    /// Publish an interactive tree. A manifest declaration never substitutes for a live host grant.
    public func show(
        _ kind: MacHooSurfaceKind, id: String, title: String, node: MacHooViewNode,
        width: Double? = nil, height: Double? = nil, policy: MacHooFloatingSurfacePolicy? = nil,
        handoff: MacHooSurfaceHandoffPolicy? = nil
    ) async throws {

        try await show(
            kind, id: id, title: title, node: node, width: width, height: height, policy: policy,
            handoff: handoff, focusedKeys: nil
        )

    }

    /// Declares optional focused shortcuts while preserving the same panel permission and button actions.
    public func show(
        _ kind: MacHooSurfaceKind, id: String, title: String, node: MacHooViewNode,
        width: Double? = nil, height: Double? = nil, policy: MacHooFloatingSurfacePolicy? = nil,
        handoff: MacHooSurfaceHandoffPolicy? = nil, focusedKeys: MacHooFocusedKeys?
    ) async throws {

        guard let permission = PluginPermission(rawValue: kind.rawValue) else { throw MacHooServiceError.unavailable }
        try require(permission)
        if let handoff {

            let scopedPlayer = handoff.domain == "floatingMediaPlayer" && handoff.preserveAuxiliaryHostSurfaces
                && (kind == .floatingPopover || kind == .pinnedMiniWidget) && permitsPlayerHandoff
            if !scopedPlayer { try require(.surfaceOverride) }

        }
        let payload = SurfaceUpsertPayload(
            pluginID: context.pluginID, surfaceID: id, kind: kind, title: title,
            preferredWidth: width, preferredHeight: height, node: node,
            floatingPolicy: policy, handoffPolicy: handoff, focusedKeys: focusedKeys
        )
        try payload.validate()
        try await runCommand(requiring: permission) { try await context.capabilities.surfaces.publishSurface(payload) }

    }

}

/// A cancellable entry point for simple extensions. Existing MacHooPlugin implementations remain compatible.
@MainActor
public final class MacHooFeature: MacHooPlugin {

    public let manifest: PluginManifest
    private let start: @MainActor (MacHooServices) async throws -> Void
    private let action: @MainActor (PluginAction, MacHooServices) async throws -> Void
    public private(set) var services: MacHooServices?

    public init(
        manifest: PluginManifest,
        action: @escaping @MainActor (PluginAction, MacHooServices) async throws -> Void = { _, _ in },
        start: @escaping @MainActor (MacHooServices) async throws -> Void
    ) {

        self.manifest = manifest
        self.start = start
        self.action = action

    }

    public func activate(in context: any MacHooHostContext) async throws {

        guard context.pluginID == manifest.id else { throw MacHooServiceError.unavailable }
        services?.lifetime.disconnect()
        let scope = MacHooServices(context: context, permissions: manifest.requiredPermissions)
        services = scope
        do {

            try await start(scope)
            try Task.checkCancellation()
            guard services === scope else { throw MacHooServiceError.inactive }

        } catch {

            scope.lifetime.disconnect()
            if services === scope { services = nil }
            throw error

        }

    }

    public func deactivate() async {

        services?.lifetime.disconnect()
        services = nil

    }

    public func handleAction(_ event: PluginAction, in context: any MacHooHostContext) async throws {

        guard event.pluginID == manifest.id, let services, services.context === context
        else { throw MacHooServiceError.inactive }
        try await action(event, services)

    }

}

@MainActor
public struct MacHooMusic {

    let services: MacHooServices
    private var provider: any MediaCapability { services.context.capabilities.media }
    public var currentTrack: MediaPlaybackSnapshot? { services.canRequest(.mediaRead) ? provider.currentPlayback : nil }
    public var isPlaying: Bool? { currentTrack?.isPlaying }
    public var duration: Double? { currentTrack?.duration }
    public var volume: Double? { currentTrack?.volume }
    public var artwork: Data? { currentTrack?.artworkData }
    public var lyrics: MediaLyricsSnapshot? { services.canRequest(.mediaLyrics) ? provider.currentLyrics : nil }
    public var queue: [MediaQueueItem]? { currentTrack?.queue }
    public var shuffle: Bool? { currentTrack?.isShuffled }
    public var repeatMode: MediaRepeatMode? { currentTrack?.repeatMode }
    public var outputDevices: [AudioDeviceSnapshot.Output]? {

        services.canRequest(.audioDevice) ? services.context.capabilities.audioDevice.currentOutput?.outputDevices : nil

    }

    /// Project the last anchor. An unknown duration does not force a live stream back to zero.
    public func elapsed(at date: Date = .now) -> Double? {

        guard let track = currentTrack else { return nil }
        let delta = max(0, date.timeIntervalSince1970 - (track.clockAnchorEpoch ?? date.timeIntervalSince1970))
        let value = max(0, track.elapsed + (track.isPlaying ? delta * (track.playbackRate ?? 0) : 0))
        return track.duration > 0 ? min(value, track.duration) : value

    }

    public var elapsedTime: Double? { elapsed() }
    public var playback: MacHooState<MediaPlaybackSnapshot?> {

        let media = provider
        return services.guardedOptionalSignalState(
            requiring: .mediaRead, current: { media.currentPlayback }, events: media.onPlaybackChanged
        )

    }

    public var playbackChanged: MacHooEvents<MediaPlaybackSnapshot?> { playback.changes }
    public var trackChanged: MacHooEvents<MediaPlaybackSnapshot> {

        let source = playbackChanged
        let media = provider
        return .init(owner: source.owner) { receive in

            var prior = media.currentPlayback
            return source.subscribe { next in

                let old = prior
                prior = next
                guard let next else { return }
                if let old, old.sessionID == next.sessionID, old.trackID == next.trackID,
                    next.trackID != nil || (old.title == next.title && old.artist == next.artist && old.album == next.album)
                { return }
                receive(next)

            }

        }

    }

    public var artworkChanged: MacHooEvents<Data?> { playback.map { $0?.artworkData }.changes }
    public var volumeChanged: MacHooEvents<Double?> { playback.map { $0?.volume }.changes }
    public var queueChanged: MacHooEvents<[MediaQueueItem]?> { playback.map { $0?.queue }.changes }
    public var lyricsChanged: MacHooEvents<MediaLyricsSnapshot?> {

        let media = provider
        return services.guardedOptionalSignalState(
            requiring: .mediaLyrics, current: { media.currentLyrics }, events: media.onLyricsChanged
        ).changes

    }
    public var outputChanged: MacHooEvents<AudioDeviceSnapshot> {

        services.guardedEvents(
            requiring: .audioDevice, from: services.context.capabilities.audioDevice.onAudioDeviceChanged
        ).removeDuplicates()

    }

    /// Use the visible session and track as guards. Only an authoritative confirmation counts as success.
    @discardableResult
    public func send(_ action: MediaControlAction) async throws -> MediaCommandResult {

        try services.require(.mediaControl)
        try Task.checkCancellation()
        let sample = currentTrack
        switch action {

        case .seek(let value):
            guard value.isFinite, value >= 0, sample?.canSeek != false, value <= (sample?.duration ?? 0)
            else { throw MacHooServiceError.invalidValue }
        case .setVolume(let value):
            guard (0...1).contains(value) else { throw MacHooServiceError.invalidValue }
        case .selectOutputDevice:
            try services.require(.audioDevice)
        case .setFavorite where sample?.canFavorite == false,
             .setRepeatMode where sample?.canRepeat == false,
             .setShuffle where sample?.canShuffle == false:
            throw MacHooServiceError.unavailable
        default: break

        }
        switch action {

        case .setVolume, .selectOutputDevice: break
        default: guard sample?.trackID != nil else { throw MacHooServiceError.unavailable }

        }
        let request = MediaCommandRequest(
            expectedTrackID: sample?.trackID, expectedSessionID: sample?.sessionID, action: action
        )
        let result = try await services.runCommand(requiring: .mediaControl) {

            if case .selectOutputDevice = action {

                return try await services.runCommand(requiring: .audioDevice) { try await provider.sendCommand(request) }

            }
            return try await provider.sendCommand(request)

        }
        guard result.requestID == request.requestID, result.status == .confirmed
        else { throw MacHooServiceError.command(result.status, result.reason) }
        return result

    }

    public func togglePlayback() async throws { try await send(.playPause) }
    public func next() async throws { try await send(.nextTrack) }
    public func previous() async throws { try await send(.previousTrack) }
    public func seek(to seconds: Double) async throws { try await send(.seek(positionSeconds: seconds)) }
    public func setVolume(_ value: Double) async throws { try await send(.setVolume(value)) }

    public func toggleFavorite() async throws {

        guard let favorite = currentTrack?.isFavorite else { throw MacHooServiceError.unavailable }
        try await send(.setFavorite(!favorite))

    }

}
