import Foundation
import Testing
import MacHooSDK

@Suite("Media presentation")
struct MediaPresentationTests {

    @Test func nestedActionsAndAtomicPatches() throws {

        let style = MacHooPresentation(
            fillWidth: true, liquidGlass: true, replaceSymbols: true, compactProgress: true,
            lyricLines: 2, lyricSeekActionID: "line", swipeLeftActionID: "next", swipeRightActionID: "prev",
            dialog: .popover
        )
        let tree = MacHooViewNode.presentation(
            style: style,
            child: .keyed(id: "art", child: .mediaArtwork(motionReference: "example")),
            detail: .keyed(id: "position", child: .mediaProgress(
                clockAnchorEpoch: 10, elapsedAtAnchor: 3, duration: 20, seekActionID: "seek"
            ))
        )
        try tree.validateTree()
        let bytes = try JSONEncoder().encode(tree)
        #expect(try JSONDecoder().decode(MacHooViewNode.self, from: bytes) == tree)
        let result = try tree.applying(patches: [
            .init(targetNodeID: "art", replacement: .symbol(name: "pause.fill")),
            .init(targetNodeID: "position", replacement: .divider)
        ])
        #expect(result == .presentation(
            style: style, child: .keyed(id: "art", child: .symbol(name: "pause.fill")),
            detail: .keyed(id: "position", child: .divider)
        ))

    }

    @Test func invalidPresentation() {

        for style in [
            MacHooPresentation(lyricLines: 3), .init(lyricSeekActionID: ""), .init(swipeRightActionID: ""),
            .init(backdropData: Data(repeating: 1, count: 65_537).base64EncodedString()), .init(dialog: .alert)
        ] {

            #expect(throws: MacHooUIValidationError.self) {

                try MacHooViewNode.presentation(style: style, child: .divider).validateTree()

            }

        }

    }

    @Test @MainActor func outputRemovalAndPermissions() throws {

        let host = DefaultHostCapabilities()
        let legacy = AudioDeviceSnapshot(outputDeviceName: "Built-in", volume: 0.4, isMuted: false)
        host.pushAudioDevice(legacy)
        #expect(host.currentOutput == legacy)
        host.pushAudioDevice(.init(outputDeviceName: "", volume: 0, isMuted: true, outputDevices: []))
        #expect(host.currentOutput == nil)
        let permissions = try JSONDecoder().decode(
            [PluginPermission].self, from: Data(#"["mediaRead","surfaceOverride"]"#.utf8)
        )
        #expect(permissions == [.mediaRead, .surfaceOverride])

    }

    @Test func oldSnapshotsAndPolicies() throws {

        let decoder = JSONDecoder()
        let old = Data(#"{"isPlaying":true,"title":"Test","artist":"Artist","duration":90,"elapsed":12}"#.utf8)
        let state = try decoder.decode(MediaPlaybackSnapshot.self, from: old)
        #expect(state.sessionID == nil && state.canSeek == nil)
        let policy = try decoder.decode(MacHooFloatingSurfacePolicy.self, from: Data("{}".utf8))
        #expect(policy.desktopBackdrop == nil && policy.fullScreenAuxiliary == nil)
        let audio = AudioDeviceSnapshot(
            outputDeviceName: "Speaker", volume: 1, isMuted: false,
            outputDevices: [.init(id: "a", name: "Speaker", isCurrent: true)]
        )
        #expect(try decoder.decode(AudioDeviceSnapshot.self, from: JSONEncoder().encode(audio)) == audio)
        let snapshot = MediaPlaybackSnapshot(
            isPlaying: true, title: "Test", artist: "Artist", playbackRate: 1.5, discontinuitySequence: 8,
            sessionID: "session", isHiResLossless: true, isExplicit: false,
            canSeek: true, canFavorite: false, canRepeat: true, canShuffle: false
        )
        #expect(try decoder.decode(MediaPlaybackSnapshot.self, from: JSONEncoder().encode(snapshot)) == snapshot)

    }

}
