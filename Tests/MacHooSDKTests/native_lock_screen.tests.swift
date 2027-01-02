import Foundation
import Observation
import SwiftUI
import Testing
@testable import MacHooSDK
import MacHooSDKTesting

@Suite("Native Lock Screen Scene Contract")
struct NativeLockScreenTests {

    @MainActor
    private final class MinimalPlugin: MacHooPlugin {

        let manifest = PluginManifest(
            id: "dev.example.minimal-lock",
            name: "Minimal",
            version: "1.0.0",
            summary: "Verifies backwards-compatible defaults.",
            author: "Test",
            category: .system,
            symbolName: "lock.fill"
        )

    }

    @MainActor
    @Observable
    final class StageProbeModel {

        var title = "Idle"
        var page = LockScreenPlayerPage.compact
        var redacted = false
        var updateCount = 0

    }

    @MainActor
    private final class SampleLockScreenPlugin: MacHooPlugin {

        let manifest = PluginManifest(
            id: "dev.example.lock-screen",
            name: "Sample Lock Screen",
            version: "1.0.0",
            summary: "Native Lock Screen test scene.",
            author: "Test",
            category: .system,
            symbolName: "lock.fill",
            requiredPermissions: [.systemEvents, .overlay, .mediaRead]
        )

        let probe = StageProbeModel()

        var nativeLockScreenScene: NativeLockScreenScene? {
            let probeRef = probe
            return NativeLockScreenScene(
                id: "primary_lock",
                pluginID: manifest.id,
                title: manifest.name,
                handoffPolicy: MacHooSurfaceHandoffPolicy(
                    domain: NativeLockScreenScene.handoffDomain,
                    preserveAuxiliaryHostSurfaces: true
                ),
                backdrop: { ctx in
                    Color.black
                        .opacity(ctx.snapshot.reducedMotion ? 1.0 : 0.9)
                        .frame(width: 160, height: 100)
                },
                clock: { ctx in
                    Text(ctx.snapshot.mode.rawValue)
                        .frame(width: 160, height: 60)
                },
                content: { ctx in
                    Text(ctx.snapshot.reduceSensitiveContent ? "Redacted" : (ctx.playback?.title ?? "Idle"))
                        .frame(width: 160, height: 80)
                },
                stage: { _ in
                    Text("\(probeRef.title)-\(probeRef.page.rawValue)")
                        .frame(width: 240, height: 140)
                },
                makeNotchUnlockView: { mode in
                    AnyView(Text("Beat: \(mode.rawValue)").frame(width: 120, height: 32))
                },
                onUpdateContext: { ctx in
                    probeRef.updateCount += 1
                    probeRef.title       = ctx.playback?.title ?? "Idle"
                    probeRef.redacted    = ctx.snapshot.reduceSensitiveContent
                }
            )
        }

    }

    @Test("Legacy plugins default nativeLockScreenScene to nil")
    @MainActor
    func legacyDefaultIsNil() {

        let minimal = MinimalPlugin()
        #expect(minimal.nativeLockScreenScene == nil)

    }

    @Test("NativeLockScreenScene normalizes IDs, validates handoff domain, and renders all four surfaces")
    @MainActor
    func sceneFactoriesAndNormalization() throws {

        let plugin = SampleLockScreenPlugin()
        let scene  = try #require(plugin.nativeLockScreenScene)

        #expect(scene.id == "primary_lock")
        #expect(scene.handoffPolicy?.domain == "system.lock_screen")
        try scene.handoffPolicy?.validate()
        #expect(scene.supportsPreviewMode)
        #expect(scene.supportsSecondaryDisplays)

        let ctx = NativeLockScreenContext(
            snapshot: NativeLockScreenSnapshot(
                mode: .preview,
                displayRole: .primary,
                viewportSize: CGSize(width: 1512, height: 982),
                controlsEnabled: true,
                playerPage: .lyrics,
                reduceSensitiveContent: false
            ),
            playback: MediaPlaybackSnapshot(isPlaying: true, title: "Midnight City", artist: "M83")
        )

        // Update persistent model via onUpdateContext without rebuilding scene.
        plugin.probe.page = .lyrics
        scene.onUpdateContext?(ctx)
        #expect(plugin.probe.updateCount == 1)
        #expect(plugin.probe.title == "Midnight City")
        #expect(plugin.probe.page == .lyrics)
        #expect(!plugin.probe.redacted)

        // Subsequent track metadata update preserves page selection and forwards privacy redaction.
        let redactedCtx = NativeLockScreenContext(
            snapshot: NativeLockScreenSnapshot(
                mode: .locked,
                displayRole: .primary,
                reduceSensitiveContent: true
            ),
            playback: MediaPlaybackSnapshot(isPlaying: true, title: "Private Song", artist: "Artist")
        )
        scene.onUpdateContext?(redactedCtx)
        #expect(plugin.probe.updateCount == 2)
        #expect(plugin.probe.page == .lyrics)
        #expect(plugin.probe.redacted)

        // Render all four native surface factories + optional notch beat offscreen.
        let backdropImg = try MacHooSnapshotRenderer.render(scene.makeBackdrop(ctx), size: CGSize(width: 160, height: 100))
        let clockImg    = try MacHooSnapshotRenderer.render(scene.makeClock(ctx), size: CGSize(width: 160, height: 60))
        let contentImg  = try MacHooSnapshotRenderer.render(scene.makeContent(redactedCtx), size: CGSize(width: 160, height: 80))
        let stageImg    = try MacHooSnapshotRenderer.render(scene.makeStage(ctx), size: CGSize(width: 240, height: 140))
        let beatView    = try #require(scene.makeNotchUnlockView?(.unlocking))
        let beatImg     = try MacHooSnapshotRenderer.render(beatView, size: CGSize(width: 120, height: 32))

        #expect(backdropImg.pixelWidth == 320 && backdropImg.pixelHeight == 200)
        #expect(clockImg.pixelWidth == 320 && clockImg.pixelHeight == 120)
        #expect(contentImg.pixelWidth == 320 && contentImg.pixelHeight == 160)
        #expect(stageImg.pixelWidth == 480 && stageImg.pixelHeight == 280)
        #expect(beatImg.pixelWidth == 240 && beatImg.pixelHeight == 64)

        // Blank and overlong IDs normalize cleanly.
        let normalizedBlank = NativeLockScreenScene(
            id: "   \n ",
            pluginID: "dev.example.lock-screen",
            title: "Normalized",
            backdrop: { _ in EmptyView() },
            clock: { _ in EmptyView() },
            content: { _ in EmptyView() },
            stage: { _ in EmptyView() }
        )
        #expect(normalizedBlank.id == "default")

        let overlong = String(repeating: "a", count: 200)
        let normalizedLong = NativeLockScreenScene(
            id: overlong,
            pluginID: "dev.example.lock-screen",
            title: "Long",
            backdrop: { _ in EmptyView() },
            clock: { _ in EmptyView() },
            content: { _ in EmptyView() },
            stage: { _ in EmptyView() }
        )
        #expect(normalizedLong.id.count == 128)

    }

    @Test("Lock Screen snapshots clamp out-of-bounds values in init and Codable decoding")
    func snapshotNormalizationAndCodableRoundTrip() throws {

        let accessory = LockScreenAccessoryBattery(
            id: "pods",
            name: "Wireless Earbuds",
            percent: 145,
            casePercent: -12,
            isCharging: true
        )
        #expect(accessory.percent == 100)
        #expect(accessory.casePercent == 0)

        let widget = LockScreenWidgetEntry(
            id: "w1",
            kind: "battery",
            title: "Battery",
            subtitle: "Charging",
            symbolName: "battery.100",
            progress: 2.5
        )
        #expect(widget.progress == 1.0)

        let snapshot = NativeLockScreenSnapshot(
            mode: .locked,
            displayRole: .primary,
            viewportSize: CGSize(width: -10, height: CGFloat.nan),
            controlsEnabled: true,
            playerPage: .queue,
            reduceSensitiveContent: true,
            reducedMotion: false,
            isDisplayAsleep: false,
            isCharging: true,
            batteryLevel: 125,
            accessories: [accessory],
            wallpaper: .standard,
            widgets: [widget],
            profileDisplayName: "User"
        )
        #expect(snapshot.viewportSize == NativeLockScreenSnapshot.defaultViewportSize)
        #expect(snapshot.batteryLevel == 100)

        let encoded = try JSONEncoder().encode(snapshot)
        let decoded = try JSONDecoder().decode(NativeLockScreenSnapshot.self, from: encoded)
        #expect(decoded == snapshot)

        // Malformed out-of-range JSON values are clamped on decode.
        let rawAccessory = Data(#"{"id":"a","name":"Headphones","percent":-20,"casePercent":250}"#.utf8)
        let decodedAccessory = try JSONDecoder().decode(LockScreenAccessoryBattery.self, from: rawAccessory)
        #expect(decodedAccessory.percent == 0)
        #expect(decodedAccessory.casePercent == 100)

        let rawWidget = Data(#"{"id":"w","kind":"weather","title":"Weather","symbolName":"sun.max","progress":-5.0}"#.utf8)
        let decodedWidget = try JSONDecoder().decode(LockScreenWidgetEntry.self, from: rawWidget)
        #expect(decodedWidget.progress == 0.0)

    }

}
