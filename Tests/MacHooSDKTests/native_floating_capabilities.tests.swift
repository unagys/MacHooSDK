import Foundation
import SwiftUI
import Testing
@testable import MacHooSDK
import MacHooSDKTesting

@Suite("Native Floating Scene & Extended Media Capabilities")
struct NativeFloatingCapabilitiesTests {

    @MainActor
    private final class MinimalPlugin: MacHooPlugin {

        let manifest = PluginManifest(
            id: "dev.example.minimal",
            name: "Minimal",
            version: "1.0.0",
            summary: "Default compatibility check.",
            author: "Test",
            category: .media,
            symbolName: "music.note"
        )

    }

    @MainActor
    private final class NativeFloatingSamplePlugin: MacHooPlugin {

        let manifest = PluginManifest(
            id: "dev.example.native-player",
            name: "Native Player",
            version: "1.0.0",
            summary: "Provides a native SwiftUI floating scene.",
            author: "Test",
            category: .media,
            symbolName: "music.note"
        )

        var nativeFloatingScene: NativeFloatingScene? {
            NativeFloatingScene(
                id: "main_card",
                pluginID: manifest.id,
                title: "Native Player",
                supportedPresets: [.compact, .medium, .large],
                defaultPreset: .medium,
                handoffPolicy: MacHooSurfaceHandoffPolicy(
                    domain: "floatingMediaPlayer",
                    preserveAuxiliaryHostSurfaces: true
                ),
                content: { preset in
                    Text("Preset: \(preset.rawValue)")
                        .frame(width: 200, height: 80)
                },
                makeAuxiliaryPanel: { panelID in
                    panelID == "output" ? AnyView(Text("Output")) : nil
                },
                makeMenuBarLabel: {
                    AnyView(Image(systemName: "music.note"))
                }
            )
        }

    }

    @Test("Existing plugins default nativeFloatingScene to nil and HostCapabilities default to safe no-ops")
    @MainActor
    func backwardsCompatibleDefaults() async throws {

        let minimal = MinimalPlugin()
        #expect(minimal.nativeFloatingScene == nil)

        let noop = DefaultHostCapabilities.noop
        #expect(try await noop.mediaCatalog.search(query: "test", limit: 10).isEmpty)
        #expect(try await noop.mediaCatalog.loadArtist(id: "a1") == nil)
        #expect(try await noop.mediaCatalog.loadMostPlayed(limit: 5).isEmpty)
        #expect(try await noop.mediaCatalog.loadPlaylists().isEmpty)
        #expect(noop.mediaEqualizer.currentEqualizer == nil)
        #expect(noop.mediaEqualizer.liveSpectrumLevels().isEmpty)
        #expect(noop.mediaArtwork.motionArtworkURL(forReference: "ref-1") == nil)
        #expect(noop.audioRouting.currentRoutes.isEmpty)

    }

    @Test("NativeFloatingScene renders presets, auxiliary panels, and menu bar labels")
    @MainActor
    func nativeFloatingSceneFactories() throws {

        let plugin = NativeFloatingSamplePlugin()
        let scene  = try #require(plugin.nativeFloatingScene)

        #expect(scene.id == "main_card")
        #expect(scene.supportedPresets == [.compact, .medium, .large])
        #expect(scene.defaultPreset == .medium)
        #expect(scene.handoffPolicy?.domain == "floatingMediaPlayer")
        #expect(scene.sizeForPreset(.compact) == CGSize(width: 264, height: 92))
        #expect(scene.sizeForPreset(.medium) == CGSize(width: 348, height: 208))
        #expect(scene.sizeForPreset(.large) == CGSize(width: 420, height: 448))
        #expect(scene.makeAuxiliaryPanel?("output") != nil)
        #expect(scene.makeAuxiliaryPanel?("unknown") == nil)
        #expect(scene.makeMenuBarLabel != nil)

        let rendered = try MacHooSnapshotRenderer.render(
            scene.makeContent(.medium),
            size: CGSize(width: 200, height: 80)
        )
        #expect(rendered.pixelWidth == 400)
        #expect(rendered.pixelHeight == 160)

        // Normalization: blank IDs, duplicate presets, unsupported default, mismatched policy, and invalid sizes.
        let normalized = NativeFloatingScene(
            id: "   ",
            pluginID: "dev.example.native-player",
            title: "Normalized",
            supportedPresets: [.compact, .compact, .large],
            defaultPreset: .medium,
            floatingPolicy: MacHooFloatingSurfacePolicy(
                supportedSizePresets: [.medium],
                activeSizePreset: .medium
            ),
            sizeForPreset: { _ in CGSize(width: CGFloat.nan, height: -5) },
            content: { _ in Text("Card") }
        )
        #expect(normalized.id == "default")
        #expect(normalized.supportedPresets == [.compact, .large])
        #expect(normalized.defaultPreset == .compact)
        #expect(normalized.floatingPolicy.supportedSizePresets == [.compact, .large])
        #expect(normalized.floatingPolicy.activeSizePreset == .compact)
        #expect(normalized.sizeForPreset(.compact) == NativeFloatingScene.defaultSize(for: .compact))

    }

    @Test("MockHostCapabilities records catalog, equalizer, artwork, and multi-route audio calls with clamping")
    @MainActor
    func mockHostCapabilitiesRoundTrip() async throws {

        let caps = MockHostCapabilities()

        let track = MediaCatalogItem(id: "t1", kind: .track, title: "Midnight City", subtitle: "M83", duration: 243)
        let artist = MediaArtistDetail(id: "a1", name: "M83", topTracks: [track])
        caps.stubSearchResults = MediaSearchResults(query: "M83", tracks: [track])
        caps.stubArtistsByID["a1"] = artist
        caps.stubMostPlayed = [track]
        caps.stubPlaylists = [MediaPlaylistSummary(id: "p1", name: "Favorites", trackCount: 42)]
        caps.stubSpectrumLevels = [0.2, 0.7, 0.9, .nan, .infinity, -0.5, 2.5]
        caps.stubMotionArtworkURLs["ref-live"] = URL(string: "https://example.invalid/cover.mp4")!

        // Exercise convenience overloads through the protocol existential (must hit concrete provider, not empty fallback).
        let catalog: any MediaCatalogCapability = caps.mediaCatalog
        let defaultSearch = try await catalog.search(query: "M83")
        #expect(defaultSearch.tracks == [track])
        let defaultMostPlayed = try await catalog.loadMostPlayed()
        #expect(defaultMostPlayed == [track])

        let results = try await caps.mediaCatalog.search(query: "M83", limit: 15)
        #expect(results.tracks == [track])
        #expect(try await caps.mediaCatalog.loadArtist(id: "a1") == artist)
        #expect(try await caps.mediaCatalog.loadMostPlayed(limit: 5) == [track])
        #expect(try await caps.mediaCatalog.loadPlaylists().count == 1)
        try await caps.mediaCatalog.playCatalogItem(id: "t1", kind: .track)
        try await caps.mediaCatalog.addTrackToPlaylist(trackID: "t1", playlistID: "p1")

        #expect(caps.searchedCatalogQueries.count == 2)
        #expect(caps.playedCatalogItems.first?.id == "t1")
        #expect(caps.addedPlaylistTracks.first?.playlistID == "p1")

        // Equalizer + clamping + non-finite spectrum sanitization
        var observedEQ: MediaEqualizerSnapshot?
        let eqSub = caps.mediaEqualizer.onEqualizerChanged.connect { observedEQ = $0 }
        defer { eqSub.disconnect() }

        let eq = MediaEqualizerSnapshot(
            isEnabled: true,
            presetName: "Bass Booster",
            bandGainsDB: [20, -25, .nan, 3.5],
            preampDB: 50,
            isAutomixEnabled: true
        )
        #expect(eq.bandGainsDB == [12, -12, 0, 3.5])
        #expect(eq.preampDB == 12)
        caps.simulateEqualizer(eq)
        #expect(observedEQ == eq)
        #expect(caps.mediaEqualizer.liveSpectrumLevels() == [0.2, 0.7, 0.9, 0, 0, 0, 1])

        try await caps.mediaEqualizer.setEnabled(true)
        try await caps.mediaEqualizer.selectPreset("Jazz")
        try await caps.mediaEqualizer.setBandGains([99, -99, .infinity])
        try await caps.mediaEqualizer.setPreamp(-99)
        try await caps.mediaEqualizer.setAutomixEnabled(true)
        #expect(caps.setEqualizerBandsCalls.last == [12, -12, 0])
        #expect(caps.setEqualizerPreampCalls.last == -12)

        // Motion artwork URL resolution
        #expect(caps.mediaArtwork.motionArtworkURL(forReference: "ref-live")?.absoluteString == "https://example.invalid/cover.mp4")
        #expect(caps.mediaArtwork.motionArtworkURL(forReference: "stale") == nil)

        // Multi-route audio switching + volume clamping
        var observedRoutes: [AudioOutputRoute] = []
        let routeSub = caps.audioRouting.onRoutesChanged.connect { observedRoutes = $0 }
        defer { routeSub.disconnect() }

        let routes = [
            AudioOutputRoute(id: "mac", name: "Built-in Speakers", transport: .builtIn, isCurrent: true, volume: 0.6),
            AudioOutputRoute(
                id: "living-room",
                name: "Living Room TV",
                transport: .wirelessTV,
                isSelected: true,
                supportsMultiRoute: true,
                volume: 1.5,
                batteryPercent: 120
            )
        ]
        #expect(routes[1].volume == 1.0)
        #expect(routes[1].batteryPercent == 100)
        caps.simulateAudioRoutes(routes)
        #expect(observedRoutes.count == 2)

        try await caps.audioRouting.selectRoute(id: "living-room")
        try await caps.audioRouting.setRouteSelected(id: "living-room", selected: true)
        try await caps.audioRouting.setRouteVolume(id: "living-room", volume: -0.5)
        #expect(caps.selectedAudioRoutes == ["living-room"])
        #expect(caps.toggledAudioRoutes.first?.selected == true)
        #expect(caps.setAudioRouteVolumes.first?.volume == 0)

        // Revoking media and audioDevice permissions clears caches, notifies observers, and gates subsequent calls.
        caps.simulatePermissions([])
        #expect(caps.mediaEqualizer.currentEqualizer == nil)
        #expect(observedEQ == nil)
        #expect(caps.audioRouting.currentRoutes.isEmpty)
        #expect(observedRoutes.isEmpty)
        #expect(caps.mediaArtwork.motionArtworkURL(forReference: "ref-live") == nil)
        #expect(caps.mediaEqualizer.liveSpectrumLevels().isEmpty)
        #expect(try await caps.mediaCatalog.search(query: "M83", limit: 5).isEmpty)
        #expect(try await caps.mediaCatalog.loadMostPlayed(limit: 5).isEmpty)
        await #expect(throws: MacHooServiceError.denied(.mediaControl)) {
            try await caps.mediaCatalog.playCatalogItem(id: "t1", kind: .track)
        }
        await #expect(throws: MacHooServiceError.denied(.mediaControl)) {
            try await caps.mediaEqualizer.setPreamp(1.0)
        }
        await #expect(throws: MacHooServiceError.denied(.audioDevice)) {
            try await caps.audioRouting.setRouteVolume(id: "living-room", volume: 0.5)
        }

        // Post-revocation pushes must be ignored instead of repopulating caches or notifying listeners.
        caps.simulateEqualizer(eq)
        caps.simulateAudioRoutes(routes)
        #expect(caps.mediaEqualizer.currentEqualizer == nil)
        #expect(observedEQ == nil)
        #expect(caps.audioRouting.currentRoutes.isEmpty)
        #expect(observedRoutes.isEmpty)

        // Nested synchronous revoke inside listener 1 must still deliver clear to listener 2.
        caps.simulatePermissions([.mediaRead, .mediaControl, .audioDevice])
        caps.simulateEqualizer(eq)
        caps.simulateAudioRoutes(routes)
        var listener2ClearedEQ = false
        var listener2ClearedRoutes = false
        var nestedRevokeFired = false
        let eqNested1 = caps.mediaEqualizer.onEqualizerChanged.connect { snap in
            if snap == nil && !nestedRevokeFired {
                nestedRevokeFired = true
                caps.simulatePermissions([])
            }
        }
        let eqNested2 = caps.mediaEqualizer.onEqualizerChanged.connect { snap in
            if snap == nil { listener2ClearedEQ = true }
        }
        let routeNested2 = caps.audioRouting.onRoutesChanged.connect { list in
            if list.isEmpty { listener2ClearedRoutes = true }
        }
        defer {
            eqNested1.disconnect()
            eqNested2.disconnect()
            routeNested2.disconnect()
        }
        caps.simulatePermissions([])
        #expect(listener2ClearedEQ)
        #expect(listener2ClearedRoutes)

        // Session teardown invalidates suspended async catalog reads so stale session results never leak.
        caps.simulatePermissions([.mediaRead])
        caps.backing.onSearchCatalog = { [weak caps] query, _ in
            caps?.backing.invalidateSession()
            return MediaSearchResults(query: query, tracks: [track])
        }
        defer { caps.backing.onSearchCatalog = nil }
        let staleSearch = try await caps.mediaCatalog.search(query: "M83", limit: 5)
        #expect(staleSearch.isEmpty)

        // Session teardown clears equalizer and audio routes cleanly.
        caps.simulatePermissions([.mediaRead, .mediaControl, .audioDevice])
        caps.simulateEqualizer(eq)
        caps.simulateAudioRoutes(routes)
        caps.backing.invalidateSession()
        #expect(caps.mediaEqualizer.currentEqualizer == nil)
        #expect(caps.audioRouting.currentRoutes.isEmpty)

    }

    @Test("Codable decoding enforces bounds and nested snapshot delivery preserves latest order")
    @MainActor
    func codableNormalizationAndNestedSnapshots() throws {

        let itemJSON = Data(#"{"id":"t1","kind":"track","title":"Song","subtitle":"Art","duration":-5,"isExplicit":false}"#.utf8)
        let decodedItem = try JSONDecoder().decode(MediaCatalogItem.self, from: itemJSON)
        #expect(decodedItem.duration == 0)

        let eqJSON = Data(#"{"isEnabled":true,"presetName":"Custom","availablePresets":["Flat"],"bandGainsDB":[99,-42,3],"preampDB":99,"isAutomixEnabled":true}"#.utf8)
        let decodedEQ = try JSONDecoder().decode(MediaEqualizerSnapshot.self, from: eqJSON)
        #expect(decodedEQ.bandGainsDB == [12, -12, 3])
        #expect(decodedEQ.preampDB == 12)

        let routeJSON = Data(#"{"id":"r1","name":"TV","transport":"wirelessTV","symbolName":"appletv.fill","isCurrent":true,"isSelected":false,"supportsMultiRoute":true,"volume":1.5,"batteryPercent":120}"#.utf8)
        let decodedRoute = try JSONDecoder().decode(AudioOutputRoute.self, from: routeJSON)
        #expect(decodedRoute.isSelected == true)
        #expect(decodedRoute.volume == 1.0)
        #expect(decodedRoute.batteryPercent == 100)

        // Nested push during first listener delivery must not overwrite second listener with stale snapshot A.
        let caps = DefaultHostCapabilities()
        let eqA = MediaEqualizerSnapshot(isEnabled: true, presetName: "A")
        let eqB = MediaEqualizerSnapshot(isEnabled: true, presetName: "B")
        var triggeredNested = false
        var listener2Presets: [String?] = []
        let sub1 = caps.onEqualizerChanged.connect { snap in
            if snap?.presetName == "A" && !triggeredNested {
                triggeredNested = true
                caps.pushEqualizer(eqB)
            }
        }
        let sub2 = caps.onEqualizerChanged.connect { snap in
            listener2Presets.append(snap?.presetName)
        }
        defer {
            sub1.disconnect()
            sub2.disconnect()
        }
        caps.pushEqualizer(eqA)
        #expect(caps.currentEqualizer?.presetName == "B")
        #expect(listener2Presets == ["B"])

    }

    @Test("NativeFloatingScene supports optional host-governed custom window presenter")
    @MainActor
    func nativeFloatingSceneCustomWindowPresenter() {

        @MainActor
        final class MockPresenter: MacHooNativeWindowPresenter {

            var isPresented = false
            var visibleCardFrame: CGRect?
            var dismissCalls: [(Bool, Bool)] = []

            func present(environment: HostEnvironmentInfo) {
                isPresented = true
                visibleCardFrame = CGRect(x: 100, y: 120, width: 344, height: 164)
            }

            func dismiss(preservePlacement: Bool, immediate: Bool) {
                isPresented = false
                visibleCardFrame = nil
                dismissCalls.append((preservePlacement, immediate))
            }

        }

        let defaultScene = NativeFloatingScene(
            id: "default-scene",
            pluginID: "com.example.default",
            title: "Default",
            content: { _ in Text("Default") }
        )
        #expect(defaultScene.makeWindowPresenter == nil)

        let mock = MockPresenter()
        let customScene = NativeFloatingScene(
            id: "custom-scene",
            pluginID: "com.example.custom",
            title: "Custom",
            content: { _ in Text("Custom") },
            makeWindowPresenter: { mock }
        )
        let presenter = customScene.makeWindowPresenter?()
        #expect(presenter != nil)
        presenter?.present(environment: HostEnvironmentInfo())
        #expect(mock.isPresented)
        #expect(mock.visibleCardFrame?.size == CGSize(width: 344, height: 164))
        presenter?.dismiss(preservePlacement: true, immediate: true)
        #expect(!mock.isPresented)
        #expect(mock.dismissCalls.count == 1)
        #expect(mock.dismissCalls[0].0 == true)
        #expect(mock.dismissCalls[0].1 == true)

    }

    @Test("MediaLyricsLoadState decoding and permission-gated lyric demand requests")
    @MainActor
    func lyricsLoadStateAndPermissionGatedDemand() async throws {

        // Legacy wire payload without loadState defaults to .ready for non-empty lines and .unavailable for empty.
        let legacyJSON = Data(#"{"trackID":"t1","lines":[{"id":"0","startSeconds":1,"endSeconds":3,"text":"Hello","words":[]}],"hasRomanization":false}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(MediaLyricsSnapshot.self, from: legacyJSON)
        #expect(decodedLegacy.loadState == .ready)

        let waiting = MediaLyricsSnapshot(trackID: "t1", lines: [], loadState: .waiting)
        let encoded = try JSONEncoder().encode(waiting)
        let roundTripped = try JSONDecoder().decode(MediaLyricsSnapshot.self, from: encoded)
        #expect(roundTripped.loadState == .waiting)

        let caps = MockHostCapabilities()
        var requests: [Bool] = []
        var withdraws = 0
        caps.backing.onRequestLyrics = { force in requests.append(force) }
        caps.backing.onWithdrawLyricsDemand = { withdraws += 1 }

        // Denied without .mediaLyrics permission.
        caps.simulatePermissions([.mediaRead])
        await caps.media.requestLyrics(forceRetry: false)
        caps.media.withdrawLyricsDemand()
        caps.backing.pushMediaLyrics(waiting)
        #expect(requests.isEmpty)
        #expect(withdraws == 0)
        #expect(caps.media.currentLyrics == nil)

        // Allowed once .mediaLyrics is granted.
        caps.simulatePermissions([.mediaRead, .mediaLyrics])
        await caps.media.requestLyrics(forceRetry: false)
        await caps.media.requestLyrics(forceRetry: true)
        caps.media.withdrawLyricsDemand()
        caps.backing.pushMediaLyrics(waiting)
        #expect(requests == [false, true])
        #expect(withdraws == 1)
        #expect(caps.media.currentLyrics?.loadState == .waiting)

    }

    @Test("MacHooTimedLyricLine preserves timed romanization spans, duet lane, background vocal, and instrumental metadata with legacy decode")
    func timedLyricLineRichMetadataAndLegacyDecode() throws {

        let legacy = Data(#"{"id":"l1","startSeconds":1.0,"endSeconds":3.0,"text":"Hello","words":[]}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(MacHooTimedLyricLine.self, from: legacy)
        #expect(decodedLegacy.romanizationWords.isEmpty)
        #expect(decodedLegacy.romanizationLocale == nil)
        #expect(decodedLegacy.vocalLane == 0)
        #expect(decodedLegacy.isBackgroundVocal == false)
        #expect(decodedLegacy.parentLineID == nil)
        #expect(decodedLegacy.isInstrumental == false)

        let rich = MacHooTimedLyricLine(
            id: "10",
            startSeconds: 5.0,
            endSeconds: 8.5,
            text: "그애는 너무",
            romanization: "geu ae neun neo mu",
            words: [
                MacHooTimedLyricWord(text: "그애는 ", startSeconds: 5.0, endSeconds: 6.5),
                MacHooTimedLyricWord(text: "너무", startSeconds: 6.5, endSeconds: 8.5),
            ],
            romanizationWords: [
                MacHooTimedLyricWord(text: "geu ae neun ", startSeconds: 5.0, endSeconds: 6.5),
                MacHooTimedLyricWord(text: "neo mu", startSeconds: 6.5, endSeconds: 8.5),
            ],
            romanizationLocale: "ko-Latn",
            vocalLane: 1,
            isBackgroundVocal: true,
            parentLineID: "9",
            isInstrumental: false
        )
        let roundTripped = try JSONDecoder().decode(MacHooTimedLyricLine.self, from: JSONEncoder().encode(rich))
        #expect(roundTripped == rich)
        #expect(roundTripped.romanizationWords.count == 2)
        #expect(roundTripped.vocalLane == 1)
        #expect(roundTripped.isBackgroundVocal == true)
        #expect(roundTripped.parentLineID == "9")

    }

    @Test("MacHooResourceBundle resolves exact and versioned sibling bundles while rejecting symlinks")
    func resourceBundleResolutionAndSymlinkRejection() throws {

        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("machoo-resbundle-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let macOSDir = tempRoot
            .appendingPathComponent("TestMod.bundle/Contents/MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: macOSDir, withIntermediateDirectories: true)
        let binaryURL = macOSDir.appendingPathComponent("FirstParty")
        FileManager.default.createFile(atPath: binaryURL.path, contents: Data())

        // 1. Versioned sibling `_r2.bundle` resolves cleanly even when unversioned bundle does not exist.
        let r2Dir = macOSDir.appendingPathComponent("TestPkg_TestMod_r2.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: r2Dir, withIntermediateDirectories: true)
        let markerFile = r2Dir.appendingPathComponent("shader.metallib")
        try Data([0x4d, 0x54, 0x4c]).write(to: markerFile)

        let resolvedR2 = MacHooResourceBundle.resolve(imageURL: binaryURL, bundleName: "TestPkg_TestMod")
        #expect(resolvedR2?.bundleURL.standardizedFileURL == r2Dir.standardizedFileURL)

        // 2. Higher revision `_r5.bundle` takes precedence over `_r2.bundle`, and unrelated sibling prefix `_renderer_r99.bundle` is ignored.
        let r5Dir = macOSDir.appendingPathComponent("TestPkg_TestMod_r5.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: r5Dir, withIntermediateDirectories: true)
        let decoyDir = macOSDir.appendingPathComponent("TestPkg_TestMod_renderer_r99.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: decoyDir, withIntermediateDirectories: true)
        let resolvedR5 = MacHooResourceBundle.resolve(imageURL: binaryURL, bundleName: "TestPkg_TestMod")
        #expect(resolvedR5?.bundleURL.standardizedFileURL == r5Dir.standardizedFileURL)

        // 3. Symlinked bundle directory AND symlinked Contents/Resources traversal are strictly rejected.
        let symRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("machoo-resbundle-sym-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: symRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: symRoot) }
        let symBinary = symRoot.appendingPathComponent("PluginBin")
        FileManager.default.createFile(atPath: symBinary.path, contents: Data())
        let symBundle = symRoot.appendingPathComponent("EvilPkg_Mod.bundle")
        try FileManager.default.createSymbolicLink(at: symBundle, withDestinationURL: r2Dir)

        #expect(MacHooResourceBundle.resolve(imageURL: symBinary, bundleName: "EvilPkg_Mod") == nil)

        let outsideRes = symRoot.appendingPathComponent("OutsideRes", isDirectory: true)
        let outsideBundle = outsideRes.appendingPathComponent("EscapedPkg_Mod.bundle", isDirectory: true)
        try FileManager.default.createDirectory(at: outsideBundle, withIntermediateDirectories: true)
        let resEscapeContents = symRoot.appendingPathComponent("Escape.bundle/Contents", isDirectory: true)
        let resEscapeMacOS    = resEscapeContents.appendingPathComponent("MacOS", isDirectory: true)
        try FileManager.default.createDirectory(at: resEscapeMacOS, withIntermediateDirectories: true)
        let resEscapeBin = resEscapeMacOS.appendingPathComponent("FirstParty")
        FileManager.default.createFile(atPath: resEscapeBin.path, contents: Data())
        try FileManager.default.createSymbolicLink(
            at: resEscapeContents.appendingPathComponent("Resources"),
            withDestinationURL: outsideRes
        )
        #expect(MacHooResourceBundle.resolve(imageURL: resEscapeBin, bundleName: "EscapedPkg_Mod") == nil)

        // 4. Malformed bundleName returns nil without invoking fallback.
        var fallbackInvoked = false
        #expect(
            MacHooResourceBundle.resolve(
                dsoHandle: #dsohandle,
                bundleName: "../Escape",
                fallback: { fallbackInvoked = true; return .main }
            ) == nil
        )
        #expect(fallbackInvoked == false)

    }

    @Test("MediaPlaybackSnapshot, MediaQueueItem, and MediaControlAction preserve new transition & queue metadata with legacy decode")
    func playbackTransitionAndQueueContracts() throws {

        let legacyPlayback = Data(#"{"isPlaying":true,"title":"Song","artist":"Art","duration":180,"elapsed":12}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(MediaPlaybackSnapshot.self, from: legacyPlayback)
        #expect(decodedLegacy.isArtworkLoading == nil)
        #expect(decodedLegacy.isArtworkTransitionActive == nil)
        #expect(decodedLegacy.canMoveQueue == nil)

        let legacyQueueItem = Data(#"{"id":"q1","title":"Next","artist":"Art","duration":200}"#.utf8)
        let decodedQueue = try JSONDecoder().decode(MediaQueueItem.self, from: legacyQueueItem)
        #expect(decodedQueue.canPlay == nil)
        #expect(decodedQueue.canRemove == nil)

        let rich = MediaPlaybackSnapshot(
            isPlaying: true,
            title: "Song",
            artist: "Art",
            duration: 200,
            elapsed: 10,
            queue: [MediaQueueItem(id: "q1", title: "Next", artist: "Art", duration: 180, canPlay: true, canRemove: true)],
            isArtworkLoading: true,
            isArtworkTransitionActive: true,
            canMoveQueue: true
        )
        let roundTripped = try JSONDecoder().decode(MediaPlaybackSnapshot.self, from: JSONEncoder().encode(rich))
        #expect(roundTripped == rich)
        #expect(roundTripped.isArtworkLoading == true)
        #expect(roundTripped.isArtworkTransitionActive == true)
        #expect(roundTripped.canMoveQueue == true)
        #expect(roundTripped.queue?.first?.canRemove == true)

        let actions: [MediaControlAction] = [
            .moveQueueItem(id: "q2", beforeID: "q1"),
            .moveQueueItem(id: "q2", beforeID: nil),
            .removeQueueItem(id: "q3"),
            .refreshQueue,
        ]
        let decodedActions = try JSONDecoder().decode([MediaControlAction].self, from: JSONEncoder().encode(actions))
        #expect(decodedActions == actions)

    }

}
