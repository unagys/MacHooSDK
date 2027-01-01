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
        caps.stubSpectrumLevels = [0.2, 0.7, 0.9]
        caps.stubMotionArtworkURLs["ref-live"] = URL(fileURLWithPath: "/tmp/cover.mp4")

        let results = try await caps.mediaCatalog.search(query: "M83", limit: 15)
        #expect(results.tracks == [track])
        #expect(try await caps.mediaCatalog.loadArtist(id: "a1") == artist)
        #expect(try await caps.mediaCatalog.loadMostPlayed(limit: 5) == [track])
        #expect(try await caps.mediaCatalog.loadPlaylists().count == 1)
        try await caps.mediaCatalog.playCatalogItem(id: "t1", kind: .track)
        try await caps.mediaCatalog.addTrackToPlaylist(trackID: "t1", playlistID: "p1")

        #expect(caps.searchedCatalogQueries.count == 1)
        #expect(caps.playedCatalogItems.first?.id == "t1")
        #expect(caps.addedPlaylistTracks.first?.playlistID == "p1")

        // Equalizer + clamping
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
        #expect(caps.mediaEqualizer.liveSpectrumLevels() == [0.2, 0.7, 0.9])

        try await caps.mediaEqualizer.setEnabled(true)
        try await caps.mediaEqualizer.selectPreset("Jazz")
        try await caps.mediaEqualizer.setBandGains([99, -99, .infinity])
        try await caps.mediaEqualizer.setPreamp(-99)
        try await caps.mediaEqualizer.setAutomixEnabled(true)
        #expect(caps.setEqualizerBandsCalls.last == [12, -12, 0])
        #expect(caps.setEqualizerPreampCalls.last == [-12].first)

        // Motion artwork URL resolution
        #expect(caps.mediaArtwork.motionArtworkURL(forReference: "ref-live")?.path == "/tmp/cover.mp4")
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

        // Revoking media and audioDevice permissions clears cached equalizer and routes immediately.
        caps.simulatePermissions([])
        #expect(caps.mediaEqualizer.currentEqualizer == nil)
        #expect(caps.audioRouting.currentRoutes.isEmpty)
        #expect(observedRoutes.isEmpty)

    }

}
