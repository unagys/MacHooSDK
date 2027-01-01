import Foundation
import MacHooSDK

/// Provides a controllable `HostCapabilities` test double that records outbound capability calls
/// and injects synthetic host events.
@MainActor
public final class MockHostCapabilities: HostCapabilities {

    // MARK: - Backing & Recorded Calls

    /// Underlying `DefaultHostCapabilities` container wired to record every capability invocation.
    public let backing = DefaultHostCapabilities()

    public var permissionReport: MacHooPermissionReport? { backing.permissionReport }

    /// Simulates a grant update or partial revocation, clearing any removed capability snapshots.
    public func simulatePermissions(_ granted: Set<PluginPermission>) {

        backing.pushPermissions(granted)

    }

    /// Stores `(requestID, actionID)` pairs recorded from `notifications.respond(...)`.
    public private(set) var notificationResponses: [(requestID: String, actionID: String)] = []

    /// Stores `(requestID, instanceToken, actionID)` tuples recorded from `notifications.respond(...)`.
    public private(set) var notificationResponseTokens: [(requestID: String, instanceToken: String?, actionID: String)] = []

    /// Stores file URLs recorded from `transfer.revealFile(at:)`.
    public private(set) var revealedFileURLs: [URL] = []

    /// Stores media transport commands recorded from `media.sendTransportCommand(_:)`.
    public private(set) var sentMediaCommands: [MediaTransportCommand] = []

    /// Stores haptic feedback styles recorded from `haptics.play(_:)`.
    public private(set) var playedHaptics: [HapticFeedbackStyle] = []

    /// Tracks the number of times `vpn.refreshVPNStatus()` has been invoked.
    public private(set) var vpnRefreshCount = 0

    /// Stores volume UUIDs recorded from `drives.ejectDrive(...)`.
    public private(set) var ejectedVolumeUUIDs: [String] = []

    /// Stores `(volumeUUID, connectionToken)` pairs recorded from `drives.ejectDrive(...)`.
    public private(set) var ejectedDriveRequests: [(volumeUUID: String, connectionToken: String?)] = []

    /// Stores sleep assertions recorded from `sleepAssertion.acquireAssertion(_:)`.
    public private(set) var acquiredSleepAssertions: [SleepAssertionState] = []

    /// Stores sleep assertion identifiers recorded from `sleepAssertion.releaseAssertion(id:)`.
    public private(set) var releasedSleepAssertionIDs: [String] = []

    /// Stores `(descriptor, metadata)` pairs recorded from `overlay.presentOverlay(_:metadata:)`.
    public private(set) var presentedOverlays: [(descriptor: OverlaySurfaceDescriptor, metadata: [String: String])] = []

    /// Stores overlay identifiers recorded from `overlay.dismissOverlay(id:)`.
    public private(set) var dismissedOverlayIDs: [String] = []

    /// Stores strings recorded from `clipboard.writeText(_:)`.
    public private(set) var writtenClipboardTexts: [String] = []

    /// Stores `(name, input)` pairs recorded from `shortcuts.runShortcut(named:input:)`.
    public private(set) var runShortcutCalls: [(name: String, input: String?)] = []

    /// Stores active declarative surfaces published via `surfaces.publishSurface(_:)`, updated in place by patches.
    public private(set) var publishedSurfaces: [SurfaceUpsertPayload] = []

    /// Stores partial surface patches recorded from `surfaces.patchSurface(_:)`.
    public private(set) var patchedSurfaces: [SurfacePatchPayload] = []

    /// Stores latest contribution payloads recorded per plugin from `surfaces.syncContributions(_:)`.
    public private(set) var syncedContributions: [ContributionSyncPayload] = []

    /// Stores MCP tool results recorded from `surfaces.submitMCPResult(_:)`.
    public private(set) var submittedMCPResults: [MCPToolResultPayload] = []

    /// Stores dynamic Launcher query results recorded from `surfaces.submitLauncherResults(_:)`.
    public private(set) var submittedLauncherResults: [LauncherQueryResultPayload] = []

    /// Stores correlated media command requests recorded from `media.sendCommand(_:)`.
    public private(set) var sentMediaCommandRequests: [MediaCommandRequest] = []

    /// Stores in-memory plugin-scoped Keychain secrets for `secrets`.
    public var storedSecrets: [String: String] = [:]

    /// Stores registered global hotkey bindings from `hotkeys.registerHotkey(_:)`.
    public private(set) var registeredHotkeys: [HotkeyBinding] = []

    /// Stores window snap commands recorded from `windowControl.performSnap(_:)`.
    public private(set) var performedWindowSnaps: [WindowSnapAction] = []

    /// Stores inter-extension intent invocations recorded from `extensionIntents.invokeIntent(_:)`.
    public private(set) var invokedExtensionIntents: [ExtensionIntentInvocation] = []

    /// Stores inter-extension intent results recorded from `extensionIntents.submitIntentResult(_:)`.
    public private(set) var submittedExtensionIntentResults: [ExtensionIntentResult] = []

    /// Stores OAuth2 PKCE authorization requests recorded from `oauth.authorize(_:)`.
    public private(set) var oauthAuthorizeRequests: [OAuthTokenRequest] = []

    /// Stores revoked OAuth provider identifiers recorded from `oauth.revoke(providerID:)`.
    public private(set) var revokedOAuthProviders: [String] = []

    /// Configurable OAuth status map returned by `oauth.tokenStatus(for:)` and updated on `authorize(_:)`.
    public var oauthStatusByProvider: [String: OAuthTokenStatus] = [:]

    /// Configurable active window frame returned by `windowControl.activeWindowFrame()`.
    public var stubActiveWindowFrame: WindowFrameSnapshot?

    /// Stores file dialog requests recorded from `fileDialog.presentFileDialog(_:)`.
    public private(set) var presentedFileDialogs: [FileDialogRequest] = []

    /// Configurable result returned by `fileDialog.presentFileDialog(_:)`.
    public var stubFileDialogResult = FileDialogResult(cancelled: true)

    /// Stores AI assist requests recorded from `aiAssist.run(_:)`.
    public private(set) var aiAssistRequests: [AIAssistRequest] = []

    /// Configurable response returned by `aiAssist.run(_:)`.
    public var stubAIAssistResponse = AIAssistResponse(outputText: "", isOnDevice: true)

    /// Stores local notifications posted via `notifications.postNotification(_:)`.
    public private(set) var postedNotifications: [LocalNotificationRequest] = []

    /// Stores external URLs opened via `system.openURL(_:)`.
    public private(set) var openedURLs: [URL] = []

    /// Stores app bundle identifiers launched via `system.openApplication(bundleID:)`.
    public private(set) var openedAppBundleIDs: [String] = []

    /// Stores semantic sound cues played via `haptics.playSoundCue(_:)`.
    public private(set) var playedSoundCues: [AudioCueStyle] = []

    // MARK: - HostCapabilities Conformance

    /// Exposes the mock system-events capability backed by `backing`.
    public var system: any SystemEventsCapability { backing }

    /// Exposes the mock notification-bridge capability backed by `backing`.
    public var notifications: any NotificationBridgeCapability { backing }

    /// Exposes the mock file-transfer capability backed by `backing`.
    public var transfer: any TransferCapability { backing }

    /// Exposes the mock media-playback capability backed by `backing`.
    public var media: any MediaCapability { backing }

    /// Exposes the mock weather capability backed by `backing`.
    public var weather: any WeatherCapability { backing }

    /// Exposes the mock haptics capability backed by `backing`.
    public var haptics: any HapticsCapability { backing }

    /// Exposes the mock VPN capability backed by `backing`.
    public var vpn: any VPNCapability { backing }

    /// Exposes the mock network-status capability backed by `backing`.
    public var network: any NetworkCapability { backing }

    /// Exposes the mock mounted-drives capability backed by `backing`.
    public var drives: any DriveCapability { backing }

    /// Exposes the mock sleep-assertion capability backed by `backing`.
    public var sleepAssertion: any SleepAssertionCapability { backing }

    /// Exposes the mock overlay capability backed by `backing`.
    public var overlay: any OverlayCapability { backing }

    /// Exposes the mock clipboard capability backed by `backing`.
    public var clipboard: any ClipboardCapability { backing }

    /// Exposes the mock frontmost-application capability backed by `backing`.
    public var activeApp: any ActiveAppCapability { backing }

    /// Exposes the mock system-statistics capability backed by `backing`.
    public var systemStats: any SystemStatsCapability { backing }

    /// Exposes the mock calendar capability backed by `backing`.
    public var calendar: any CalendarCapability { backing }

    /// Exposes the mock Focus-mode capability backed by `backing`.
    public var focus: any FocusCapability { backing }

    /// Exposes the mock audio-device capability backed by `backing`.
    public var audioDevice: any AudioDeviceCapability { backing }

    /// Exposes the mock URL-routing capability backed by `backing`.
    public var urlRoutes: any URLRouteCapability { backing }

    /// Exposes the mock Apple Shortcuts capability backed by `backing`.
    public var shortcuts: any ShortcutsCapability { backing }

    /// Exposes the mock declarative-surface publishing capability backed by `backing`.
    public var surfaces: any SurfacePublishingCapability { backing }

    /// Exposes the mock Keychain secrets capability backed by `backing`.
    public var secrets: any SecretsCapability { backing }

    /// Exposes the mock OAuth2 PKCE capability backed by `backing`.
    public var oauth: any OAuthCapability { backing }

    /// Exposes the mock global hotkeys capability backed by `backing`.
    public var hotkeys: any HotkeyCapability { backing }

    /// Exposes the mock window control capability backed by `backing`.
    public var windowControl: any WindowControlCapability { backing }

    /// Exposes the mock scoped file dialog capability backed by `backing`.
    public var fileDialog: any FileDialogCapability { backing }

    /// Exposes the mock connected devices capability backed by `backing`.
    public var devices: any DevicesCapability { backing }

    /// Exposes the mock on-device AI assist capability backed by `backing`.
    public var aiAssist: any AIAssistCapability { backing }

    /// Exposes the mock inter-extension intents capability backed by `backing`.
    public var extensionIntents: any ExtensionIntentsCapability { backing }

    /// Exposes the mock media catalog capability backed by `backing`.
    public var mediaCatalog: any MediaCatalogCapability { backing }

    /// Exposes the mock media equalizer capability backed by `backing`.
    public var mediaEqualizer: any MediaEqualizerCapability { backing }

    /// Exposes the mock native media artwork capability backed by `backing`.
    public var mediaArtwork: any MediaArtworkCapability { backing }

    /// Exposes the mock rich audio routing capability backed by `backing`.
    public var audioRouting: any AudioRoutingCapability { backing }

    // MARK: - Native Media Test Stubs & Recorders

    public var stubSearchResults = MediaSearchResults.empty
    public var stubArtistsByID: [String: MediaArtistDetail] = [:]
    public var stubMostPlayed: [MediaCatalogItem] = []
    public var stubPlaylists: [MediaPlaylistSummary] = []
    public var stubSpectrumLevels: [Double] = []
    public var stubMotionArtworkURLs: [String: URL] = [:]

    public private(set) var searchedCatalogQueries: [(query: String, limit: Int)] = []
    public private(set) var playedCatalogItems: [(id: String, kind: MediaCatalogItemKind)] = []
    public private(set) var addedPlaylistTracks: [(trackID: String, playlistID: String)] = []
    public private(set) var equalizerEnabledCalls: [Bool] = []
    public private(set) var selectedEqualizerPresets: [String] = []
    public private(set) var setEqualizerBandsCalls: [[Double]] = []
    public private(set) var setEqualizerPreampCalls: [Double] = []
    public private(set) var setAutomixEnabledCalls: [Bool] = []
    public private(set) var selectedAudioRoutes: [String] = []
    public private(set) var toggledAudioRoutes: [(id: String, selected: Bool)] = []
    public private(set) var setAudioRouteVolumes: [(id: String, volume: Double)] = []

    // MARK: - Lifecycle

    /// Creates a mock host capabilities container with all outbound recording hooks installed.
    public init() {

        // SAFETY: Every closure installed on `backing` must capture `[weak self]` — `self` owns
        // `backing` strongly, so a single strong capture here leaks the whole harness and every
        // recorded snapshot for the rest of the test process.
        //
        // Wire the `*WithToken` hooks because `DefaultHostCapabilities` prefers them over the
        // tokenless fallbacks, then mirror into both arrays so legacy and token-aware tests pass.
        backing.onRespondToRequestWithToken = { [weak self] requestID, instanceToken, actionID in
            self?.notificationResponses.append((requestID: requestID, actionID: actionID))
            self?.notificationResponseTokens.append((requestID: requestID, instanceToken: instanceToken, actionID: actionID))
        }
        backing.onRevealFile = { [weak self] url in
            self?.revealedFileURLs.append(url)
        }
        backing.onMediaCommand = { [weak self] command in
            self?.sentMediaCommands.append(command)
        }
        backing.onHaptic = { [weak self] style in
            self?.playedHaptics.append(style)
        }
        backing.onRefreshVPN = { [weak self] in
            self?.vpnRefreshCount += 1
        }
        backing.onEjectDriveWithToken = { [weak self] uuid, connectionToken in
            self?.ejectedVolumeUUIDs.append(uuid)
            self?.ejectedDriveRequests.append((volumeUUID: uuid, connectionToken: connectionToken))
        }
        backing.onAcquireSleepAssertion = { [weak self] state in
            self?.acquiredSleepAssertions.append(state)
        }
        backing.onReleaseSleepAssertion = { [weak self] id in
            self?.releasedSleepAssertionIDs.append(id)
        }
        backing.onPresentOverlay = { [weak self] descriptor, metadata in
            self?.presentedOverlays.append((descriptor: descriptor, metadata: metadata))
        }
        backing.onDismissOverlay = { [weak self] id in
            self?.dismissedOverlayIDs.append(id)
        }
        backing.onWriteClipboard = { [weak self] text in
            self?.writtenClipboardTexts.append(text)
        }
        backing.onRunShortcut = { [weak self] name, input in
            self?.runShortcutCalls.append((name: name, input: input))
        }
        backing.onSearchCatalog = { [weak self] query, limit in
            self?.searchedCatalogQueries.append((query: query, limit: limit))
            return self?.stubSearchResults ?? .empty
        }
        backing.onLoadArtist = { [weak self] id in
            self?.stubArtistsByID[id]
        }
        backing.onLoadMostPlayed = { [weak self] limit in
            Array((self?.stubMostPlayed ?? []).prefix(limit))
        }
        backing.onLoadPlaylists = { [weak self] in
            self?.stubPlaylists ?? []
        }
        backing.onPlayCatalogItem = { [weak self] id, kind in
            self?.playedCatalogItems.append((id: id, kind: kind))
        }
        backing.onAddTrackToPlaylist = { [weak self] trackID, playlistID in
            self?.addedPlaylistTracks.append((trackID: trackID, playlistID: playlistID))
        }
        backing.onLiveSpectrumLevels = { [weak self] in
            self?.stubSpectrumLevels ?? []
        }
        backing.onSetEqualizerEnabled = { [weak self] enabled in
            self?.equalizerEnabledCalls.append(enabled)
        }
        backing.onSelectEqualizerPreset = { [weak self] preset in
            self?.selectedEqualizerPresets.append(preset)
        }
        backing.onSetEqualizerBands = { [weak self] bands in
            self?.setEqualizerBandsCalls.append(bands)
        }
        backing.onSetEqualizerPreamp = { [weak self] preamp in
            self?.setEqualizerPreampCalls.append(preamp)
        }
        backing.onSetAutomixEnabled = { [weak self] enabled in
            self?.setAutomixEnabledCalls.append(enabled)
        }
        backing.onResolveMotionArtworkURL = { [weak self] ref in
            self?.stubMotionArtworkURLs[ref]
        }
        backing.onSelectAudioRoute = { [weak self] id in
            self?.selectedAudioRoutes.append(id)
        }
        backing.onSetAudioRouteSelected = { [weak self] id, selected in
            self?.toggledAudioRoutes.append((id: id, selected: selected))
        }
        backing.onSetAudioRouteVolume = { [weak self] id, volume in
            self?.setAudioRouteVolumes.append((id: id, volume: volume))
        }
        backing.onPublishSurface = { [weak self] surface in
            // Upsert by `(pluginID, surfaceID, kind)` to match `MacHooIPCServer`'s `surfacesByKey`.
            self?.publishedSurfaces.removeAll { $0.pluginID == surface.pluginID && $0.surfaceID == surface.surfaceID && $0.kind == surface.kind }
            self?.publishedSurfaces.append(surface)
        }
        backing.onPatchSurface = { [weak self] patch in
            guard let self else { return }
            self.patchedSurfaces.append(patch)
            // Unlike `MacHooIPCServer` (which replies `.invalidPayload` on unknown surface IDs),
            // patches against an unpublished surface are still logged and quietly skipped here.
            if let idx = self.publishedSurfaces.firstIndex(where: {
                $0.pluginID == patch.pluginID && $0.surfaceID == patch.surfaceID && $0.kind == patch.kind
            }) {

                let existing = self.publishedSurfaces[idx]
                self.publishedSurfaces[idx] = try existing.applying(patch)

            }
        }
        backing.onDismissSurface = { [weak self] surfaceID, kind in
            // `nil` acts as a wildcard on either dimension, matching wire `SurfaceDismissPayload`.
            self?.publishedSurfaces.removeAll { entry in
                (surfaceID == nil || entry.surfaceID == surfaceID) && (kind == nil || entry.kind == kind)
            }
        }
        backing.onSyncContributions = { [weak self] payload in
            self?.syncedContributions.removeAll { $0.pluginID == payload.pluginID }
            self?.syncedContributions.append(payload)
        }
        backing.onSubmitMCPResult = { [weak self] result in
            self?.submittedMCPResults.append(result)
        }
        backing.onSubmitLauncherResults = { [weak self] payload in
            self?.submittedLauncherResults.append(payload)
        }
        backing.onMediaCommandRequest = { [weak self] request in
            self?.sentMediaCommandRequests.append(request)
            if let expected = request.expectedTrackID,
               let current = self?.backing.currentPlayback?.trackID,
               expected != current
            {

                return MediaCommandResult(
                    requestID: request.requestID,
                    status: .staleTrack,
                    confirmedSnapshot: self?.backing.currentPlayback,
                    reason: "Active track changed before command executed."
                )

            }
            return MediaCommandResult(
                requestID: request.requestID,
                status: .confirmed,
                confirmedSnapshot: self?.backing.currentPlayback
            )
        }
        backing.onReadSecret = { [weak self] key in
            self?.storedSecrets[key]
        }
        backing.onWriteSecret = { [weak self] value, key in
            self?.storedSecrets[key] = value
        }
        backing.onDeleteSecret = { [weak self] key in
            self?.storedSecrets.removeValue(forKey: key)
        }
        backing.onRegisterHotkey = { [weak self] binding in
            self?.registeredHotkeys.removeAll { $0.id == binding.id }
            self?.registeredHotkeys.append(binding)
        }
        backing.onUnregisterHotkey = { [weak self] id in
            self?.registeredHotkeys.removeAll { $0.id == id }
        }
        backing.onPerformWindowSnap = { [weak self] action in
            self?.performedWindowSnaps.append(action)
        }
        backing.onInvokeExtensionIntent = { [weak self] invocation in
            self?.invokedExtensionIntents.append(invocation)
            return ExtensionIntentResult(
                invocationID: invocation.invocationID,
                pluginID: invocation.targetPluginID,
                isError: false,
                outputJSON: #"{"ok":true}"#
            )
        }
        backing.onSubmitExtensionIntentResult = { [weak self] result in
            self?.submittedExtensionIntentResults.append(result)
        }
        backing.onAuthorizeOAuth = { [weak self] request in
            self?.oauthAuthorizeRequests.append(request)
            let status = self?.oauthStatusByProvider[request.providerID]
                ?? OAuthTokenStatus(providerID: request.providerID, isAuthorized: true, grantedScopes: request.scopes)
            self?.oauthStatusByProvider[request.providerID] = status
            return status
        }
        backing.onOAuthStatus = { [weak self] providerID in
            self?.oauthStatusByProvider[providerID] ?? OAuthTokenStatus(providerID: providerID, isAuthorized: false)
        }
        backing.onRevokeOAuth = { [weak self] providerID in
            self?.revokedOAuthProviders.append(providerID)
            self?.oauthStatusByProvider[providerID] = OAuthTokenStatus(providerID: providerID, isAuthorized: false)
        }
        backing.onQueryActiveWindow = { [weak self] in
            self?.stubActiveWindowFrame
        }
        backing.onPresentFileDialog = { [weak self] request in
            self?.presentedFileDialogs.append(request)
            return self?.stubFileDialogResult ?? FileDialogResult(cancelled: true)
        }
        backing.onRunAIAssist = { [weak self] request in
            self?.aiAssistRequests.append(request)
            return self?.stubAIAssistResponse ?? AIAssistResponse(outputText: "", isOnDevice: true)
        }
        backing.onPostNotification = { [weak self] request in
            self?.postedNotifications.append(request)
        }
        backing.onOpenURL = { [weak self] url in
            self?.openedURLs.append(url)
        }
        backing.onOpenApplication = { [weak self] bundleID in
            self?.openedAppBundleIDs.append(bundleID)
        }
        backing.onPlaySoundCue = { [weak self] cue in
            self?.playedSoundCues.append(cue)
        }

    }

    // MARK: - Event Simulation

    /// Pushes a synthetic Caps Lock transition to connected `system.onCapsLockChanged` listeners.
    ///
    /// - Parameters:
    ///   - isEnabled: `true` when Caps Lock is engaged, or `false` when disengaged.
    ///   - date: Timestamp attached to the synthesized `CapsLockEvent`.
    public func simulateCapsLock(_ isEnabled: Bool, at date: Date = Date()) {

        backing.pushCapsLock(CapsLockEvent(isEnabled: isEnabled, observedAt: date))

    }

    /// Pushes a synthetic macOS session lock transition to `system.onScreenLockChanged` listeners.
    ///
    /// - Parameters:
    ///   - locked: `true` when the session is locked, or `false` when unlocked.
    public func simulateScreenLock(_ locked: Bool) {

        backing.pushScreenLock(locked)

    }

    /// Pushes a synthetic display sleep transition to `system.onDisplaySleepChanged` listeners.
    ///
    /// - Parameters:
    ///   - asleep: `true` when displays are asleep, or `false` when awake.
    public func simulateDisplaySleep(_ asleep: Bool) {

        backing.pushDisplaySleep(asleep)

    }

    /// Pushes a synthetic battery snapshot to `system.onBatteryChanged` listeners.
    ///
    /// - Parameters:
    ///   - snapshot: Battery charge, charging state, and Low Power Mode values to emit.
    public func simulateBattery(_ snapshot: SystemBatterySnapshot) {

        backing.pushBattery(snapshot)

    }

    /// Pushes a synthetic interactive notification request to `notifications.onRequestReceived` listeners.
    ///
    /// - Parameters:
    ///   - event: Incoming notification request payload to emit.
    public func simulateNotificationRequest(_ event: NotificationRequestEvent) {

        backing.pushNotificationRequest(event)

    }

    /// Pushes a synthetic verification or pairing code update to `notifications.onCodeReceived` listeners.
    ///
    /// - Parameters:
    ///   - event: Follow-up code event matching an active notification channel.
    public func simulateNotificationCode(_ event: NotificationCodeEvent) {

        backing.pushNotificationCode(event)

    }

    /// Pushes a synthetic outbound transfer update to `transfer.onOutgoingTransfer` listeners.
    ///
    /// - Parameters:
    ///   - event: Transfer lifecycle payload to emit.
    public func simulateOutgoingTransfer(_ event: TransferEvent) {

        backing.pushOutgoingTransfer(event)

    }

    /// Pushes a synthetic media playback snapshot to `media.onPlaybackChanged` listeners.
    ///
    /// - Parameters:
    ///   - snapshot: Current playback metadata, or `nil` when no media is active.
    public func simulateMediaPlayback(_ snapshot: MediaPlaybackSnapshot?) {

        backing.pushMediaPlayback(snapshot)

    }

    /// Pushes a synthetic weather snapshot to `weather.onWeatherChanged` listeners.
    ///
    /// - Parameters:
    ///   - snapshot: Current weather conditions, or `nil` when unavailable.
    public func simulateWeather(_ snapshot: WeatherSnapshot?) {

        backing.pushWeather(snapshot)

    }

    /// Pushes a synthetic VPN snapshot to `vpn.onVPNChanged` listeners.
    ///
    /// - Parameters:
    ///   - snapshot: Active VPN status, or `nil` when disconnected.
    public func simulateVPN(_ snapshot: VPNSnapshot?) {

        backing.pushVPN(snapshot)

    }

    /// Pushes a synthetic network connectivity snapshot to `network.onNetworkChanged` listeners.
    ///
    /// - Parameters:
    ///   - snapshot: Network reachability and interface snapshot to emit.
    public func simulateNetwork(_ snapshot: NetworkStatusSnapshot) {

        backing.pushNetwork(snapshot)

    }

    /// Pushes a synthetic mounted-drive event to `drives.onDriveEvent` listeners.
    ///
    /// - Parameters:
    ///   - event: Volume mount, unmount, or ejection payload to emit.
    public func simulateDriveEvent(_ event: MountedDriveEvent) {

        backing.pushDriveEvent(event)

    }

    /// Pushes a synthetic clipboard entry to `clipboard.onClipboardChanged` listeners.
    ///
    /// - Parameters:
    ///   - entry: Clipboard snapshot to emit.
    public func simulateClipboard(_ entry: ClipboardEntrySnapshot) {

        backing.pushClipboard(entry)

    }

    /// Pushes a synthetic frontmost-application snapshot to `activeApp.onActiveAppChanged` listeners.
    ///
    /// - Parameters:
    ///   - app: Active application metadata to emit.
    public func simulateActiveApp(_ app: ActiveAppSnapshot) {

        backing.pushActiveApp(app)

    }

    /// Pushes a synthetic system-statistics snapshot to `systemStats.onStatsChanged` listeners.
    ///
    /// - Parameters:
    ///   - stats: CPU, memory, and thermal statistics to emit.
    public func simulateSystemStats(_ stats: SystemStatsSnapshot) {

        backing.pushSystemStats(stats)

    }

    /// Pushes a synthetic list of upcoming calendar events to `calendar.onEventsChanged` listeners.
    ///
    /// - Parameters:
    ///   - events: Upcoming calendar event summaries to emit.
    public func simulateCalendar(_ events: [CalendarEventSummary]) {

        backing.pushCalendarEvents(events)

    }

    /// Pushes a synthetic Focus state snapshot to `focus.onFocusChanged` listeners.
    ///
    /// - Parameters:
    ///   - focus: Current Focus mode metadata to emit.
    public func simulateFocus(_ focus: FocusStateSnapshot) {

        backing.pushFocus(focus)

    }

    /// Pushes a synthetic audio output device snapshot to `audioDevice.onAudioDeviceChanged` listeners.
    ///
    /// - Parameters:
    ///   - audio: Current output device and mute status to emit.
    public func simulateAudioDevice(_ audio: AudioDeviceSnapshot) {

        backing.pushAudioDevice(audio)

    }

    /// Pushes a synthetic shelf file-drop event to `surfaces.onFileDropped` listeners.
    ///
    /// - Parameters:
    ///   - event: Dropped file URLs and target metadata to emit.
    public func simulateFileDrop(_ event: ShelfFileDropEvent) {

        backing.pushFileDrop(event)

    }

    /// Pushes a synthetic deep-link URL route event to `urlRoutes.onURLRoute` listeners.
    ///
    /// - Parameters:
    ///   - event: Verified route payload targeting a plugin.
    public func simulateURLRoute(_ event: URLRouteEvent) {

        backing.pushURLRoute(event)

    }

    /// Pushes a synthetic MCP tool invocation to `surfaces.onMCPToolInvoked` listeners.
    ///
    /// - Parameters:
    ///   - event: Tool invocation payload to emit.
    public func simulateMCPInvocation(_ event: MCPToolInvocationEvent) {

        backing.pushMCPInvocation(event)

    }

    /// Pushes a synthetic word-timed lyrics snapshot to `media.onLyricsChanged` listeners.
    public func simulateMediaLyrics(_ lyrics: MediaLyricsSnapshot?) {

        backing.pushMediaLyrics(lyrics)

    }

    /// Pushes a synthetic confirmed media command readback to `media.onCommandResult` listeners.
    public func simulateMediaCommandResult(_ result: MediaCommandResult) {

        backing.pushMediaCommandResult(result)

    }

    /// Pushes a synthetic live Launcher search query to `surfaces.onLauncherQuery` listeners.
    public func simulateLauncherQuery(_ event: LauncherQueryEvent) {

        backing.pushLauncherQuery(event)

    }

    /// Pushes a synthetic global hotkey event to `hotkeys.onHotkeyTriggered` listeners.
    public func simulateHotkeyTriggered(_ event: HotkeyTriggeredEvent) {

        backing.pushHotkeyTriggered(event)

    }

    /// Pushes a synthetic connected-accessories list to `devices.onDevicesChanged` listeners.
    public func simulateConnectedDevices(_ devices: [ConnectedDeviceSnapshot]) {

        backing.pushConnectedDevices(devices)

    }

    /// Pushes a synthetic incoming inter-extension intent to `extensionIntents.onIntentInvoked` listeners.
    public func simulateExtensionIntent(_ invocation: ExtensionIntentInvocation) {

        backing.pushExtensionIntent(invocation)

    }

    /// Pushes a synthetic equalizer snapshot (or `nil`) to `mediaEqualizer.onEqualizerChanged` listeners.
    public func simulateEqualizer(_ snapshot: MediaEqualizerSnapshot?) {

        backing.pushEqualizer(snapshot)

    }

    /// Pushes a synthetic rich audio output route list to `audioRouting.onRoutesChanged` listeners.
    public func simulateAudioRoutes(_ routes: [AudioOutputRoute]) {

        backing.pushAudioRoutes(routes)

    }

    // MARK: - Reset

    /// Clears recorded outbound capability call logs and counters without disconnecting listeners.
    public func resetRecordedCalls() {

        notificationResponses.removeAll()
        notificationResponseTokens.removeAll()
        revealedFileURLs.removeAll()
        sentMediaCommands.removeAll()
        playedHaptics.removeAll()
        vpnRefreshCount = 0
        ejectedVolumeUUIDs.removeAll()
        ejectedDriveRequests.removeAll()
        acquiredSleepAssertions.removeAll()
        releasedSleepAssertionIDs.removeAll()
        presentedOverlays.removeAll()
        dismissedOverlayIDs.removeAll()
        writtenClipboardTexts.removeAll()
        runShortcutCalls.removeAll()
        publishedSurfaces.removeAll()
        patchedSurfaces.removeAll()
        syncedContributions.removeAll()
        submittedMCPResults.removeAll()
        submittedLauncherResults.removeAll()
        sentMediaCommandRequests.removeAll()
        storedSecrets.removeAll()
        registeredHotkeys.removeAll()
        performedWindowSnaps.removeAll()
        invokedExtensionIntents.removeAll()
        submittedExtensionIntentResults.removeAll()
        oauthAuthorizeRequests.removeAll()
        revokedOAuthProviders.removeAll()
        presentedFileDialogs.removeAll()
        aiAssistRequests.removeAll()
        postedNotifications.removeAll()
        openedURLs.removeAll()
        openedAppBundleIDs.removeAll()
        playedSoundCues.removeAll()
        searchedCatalogQueries.removeAll()
        playedCatalogItems.removeAll()
        addedPlaylistTracks.removeAll()
        equalizerEnabledCalls.removeAll()
        selectedEqualizerPresets.removeAll()
        setEqualizerBandsCalls.removeAll()
        setEqualizerPreampCalls.removeAll()
        setAutomixEnabledCalls.removeAll()
        selectedAudioRoutes.removeAll()
        toggledAudioRoutes.removeAll()
        setAudioRouteVolumes.removeAll()

    }

}
