import Foundation
import HelloActivityPlugin
import MacHooSDK
import MacHooSDKTesting
import Testing

/// Verifies `.machooext` bundle packaging, integrity checks, extended host capabilities, and example plugin hot-swap.
@Suite("Extension Bundles & Extended Capabilities")
struct ExtensionBundleAndExtendedCapabilitiesTests {

    // MARK: - Tests

    @Test("Retention requests survive validation while legacy bundle bytes omit the option")
    func installationStorage() throws {

        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let executable = root.appending(path: "runner")
        let bundle     = root.appending(path: "Demo.machooext", directoryHint: .isDirectory)
        let url        = bundle.appending(path: "extension.json")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
        let plugin = PluginManifest(
            id: "dev.machoo.test.storage", name: "Demo", version: "1.0.0", summary: "Storage example."
        )
        _ = try ExtensionBundleTool.pack(plugin: plugin, executableURL: executable, destinationBundleURL: bundle)
        var payload = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        #expect(payload["persistentData"] == nil)

        let installed = root.appending(path: "Installed.machooext", directoryHint: .isDirectory)
        let packed = try ExtensionBundleTool.pack(
            plugin: plugin, executableURL: executable, destinationBundleURL: installed, persistentData: true
        )
        #expect(packed.persistentData == true)
        #expect(try ExtensionBundleTool.validateBundle(at: installed) == packed)

        for requested in [true, false] {

            payload["persistentData"] = requested
            try JSONSerialization.data(withJSONObject: payload).write(to: url)
            let manifest = try ExtensionBundleTool.validateBundle(at: bundle)
            let output   = try JSONEncoder().encode(manifest)
            let fields   = try #require(JSONSerialization.jsonObject(with: output) as? [String: Any])
            #expect(fields["persistentData"] as? Bool == requested)

        }

        payload["persistentData"] = "true"
        try JSONSerialization.data(withJSONObject: payload).write(to: url)
        #expect(throws: (any Error).self) { try ExtensionBundleTool.validateBundle(at: bundle) }

    }

    @Test("Packs, validates, and rejects tampered or symlinked .machooext bundles")
    func packValidateAndRejectTampering() throws {

        let tempDir = FileManager.default.temporaryDirectory
            .appending(path: "machoo-pack-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fakeBinary = tempDir.appending(path: "demo-runner")
        try Data("#!/bin/sh\necho ok\n".utf8).write(to: fakeBinary)
        // `validateBundle(at:)` enforces POSIX execute bits alongside `lstat` regular-file checks;
        // without 0755 here the bundle would be rejected before SHA-256 verification ever runs.
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBinary.path)

        let licenseURL = tempDir.appending(path: "LICENSE.txt")
        try Data("MIT License\n".utf8).write(to: licenseURL)

        let readmeURL = tempDir.appending(path: "README.md")
        try Data("# Demo\n".utf8).write(to: readmeURL)

        let bundleURL = tempDir.appending(path: "Demo.machooext", directoryHint: .isDirectory)
        let manifest  = PluginManifest(
            id: "dev.machoo.test.demo",
            name: "Demo",
            version: "1.0.0",
            summary: "Demo packaged extension.",
            requiredPermissions: [.ipc, .systemEvents]
        )

        let packed = try ExtensionBundleTool.pack(
            plugin: manifest,
            executableURL: fakeBinary,
            arguments: ["--feature", "demo"],
            destinationBundleURL: bundleURL,
            backupSchema: PluginBackupSchema(boolKeys: ["enabled"]),
            licenseURL: licenseURL,
            readmeURL: readmeURL
        )

        let validated = try ExtensionBundleTool.validateBundle(at: bundleURL)
        #expect(validated == packed)
        #expect(validated.arguments == ["--feature", "demo"])
        #expect(validated.backupSchema.boolKeys == ["enabled"])

        let note = bundleURL.appending(path: "local.txt")
        try Data("local".utf8).write(to: note)
        #expect(throws: MacHooError.self) {

            try ExtensionBundleTool.pack(plugin: manifest, executableURL: fakeBinary, destinationBundleURL: bundleURL)

        }
        #expect((try? Data(contentsOf: note)) == Data("local".utf8))
        #expect((try? ExtensionBundleTool.validateBundle(at: bundleURL)) == packed)
        try FileManager.default.removeItem(at: note)
        let linkedDoc = tempDir.appending(path: "link.md")
        try FileManager.default.createSymbolicLink(at: linkedDoc, withDestinationURL: readmeURL)
        #expect(throws: MacHooError.self) {

            try ExtensionBundleTool.pack(
                plugin: manifest, executableURL: fakeBinary, destinationBundleURL: bundleURL, readmeURL: linkedDoc
            )

        }
        #expect((try? ExtensionBundleTool.validateBundle(at: bundleURL)) == packed)

        // SAFETY: Mutate the installed binary in place while leaving extension.json untouched.
        // `validateBundle(at:)` must re-hash the `lstat`-checked regular file on disk and fail
        // closed, because trusting a manifest's self-reported SHA-256 is pure security theater.
        let installedBinary = bundleURL.appending(path: "bin/demo-runner")
        try Data("#!/bin/sh\necho tampered\n".utf8).write(to: installedBinary)

        #expect(throws: MacHooError.self) {
            _ = try ExtensionBundleTool.validateBundle(at: bundleURL)
        }

    }

    @Test("Extended host capabilities bridge VPN, Network, Drives, Sleep Assertions, and Overlays")
    @MainActor
    func extendedCapabilitiesWorkEndToEnd() async throws {

        let caps = MockHostCapabilities()

        var observedVPN: VPNSnapshot?
        let vpnSub = caps.vpn.onVPNChanged.connect { observedVPN = $0 }
        defer { vpnSub.disconnect() }

        let vpnSnap = VPNSnapshot(id: "wg-1", name: "Office WireGuard", state: .connected, serverAddress: "10.0.0.1")
        caps.simulateVPN(vpnSnap)
        #expect(observedVPN == vpnSnap)
        try await caps.vpn.refreshVPNStatus()
        #expect(caps.vpnRefreshCount == 1)

        var observedDrive: MountedDriveEvent?
        let driveSub = caps.drives.onDriveEvent.connect { observedDrive = $0 }
        defer { driveSub.disconnect() }

        let drive = MountedDriveEvent(volumeUUID: "UUID-123", name: "BackupSSD", mountPath: "/Volumes/BackupSSD", kind: .mounted)
        caps.simulateDriveEvent(drive)
        #expect(observedDrive?.volumeUUID == "UUID-123")
        try await caps.drives.ejectDrive(volumeUUID: "UUID-123")
        #expect(caps.ejectedVolumeUUIDs == ["UUID-123"])

        let assertion = SleepAssertionState(assertionID: "awake-1", mode: .display, reason: "Presentation")
        try await caps.sleepAssertion.acquireAssertion(assertion)
        #expect(caps.acquiredSleepAssertions == [assertion])
        try await caps.sleepAssertion.releaseAssertion(id: "awake-1")
        #expect(caps.releasedSleepAssertionIDs == ["awake-1"])

        let overlay = OverlaySurfaceDescriptor(
            id: "lock",
            pluginID: "dev.machoo.test.overlay",
            title: "Lock Overlay",
            level: .lockOverlay,
            spansAllDisplays: true
        )
        try await caps.overlay.presentOverlay(overlay, metadata: ["style": "rounded"])
        #expect(caps.presentedOverlays.count == 1)
        try await caps.overlay.dismissOverlay(id: "lock")
        #expect(caps.dismissedOverlayIDs == ["lock"])

    }

    @Test("HelloActivityPlugin example preserves tap count across live hot-swap")
    @MainActor
    func helloExampleHotSwap() async throws {

        let harness = PluginTestHarness()
        let v1      = HelloActivityPlugin()

        try await harness.load(v1)
        try await harness.send(actionID: "wave", to: v1.manifest.id, activityID: "greeting")
        #expect(v1.tapCount == 1)

        // `v2` starts with a fresh zeroed `tapCount`; only a working reload-state handoff can
        // carry the restored count back into the republished activity subtitle.
        let v2     = HelloActivityPlugin()
        let result = try await harness.hotSwap(pluginID: v1.manifest.id, with: v2)
        #expect(result.restoredState == true)
        #expect(v2.tapCount == 1)
        #expect(harness.registry.activity(pluginID: v2.manifest.id, id: "greeting")?.content?.subtitle == "Waved 1×")

        await harness.tearDown()

    }

}
