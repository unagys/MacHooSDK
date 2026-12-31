import Foundation
import MacHooSDK
import MacHooSDKTesting
import Testing

/// Verifies `MacHooUI` DSL validation, live IPC surfaces and contributions, and Ed25519 bundle signing.
@Suite("MacHooUI, 9-Surface Platform, Extended Capabilities & Signed Store")
struct UISurfacesStoreTests {

    // MARK: - Tests

    @Test("MacHooUI DSL builds, validates, round-trips JSON, and rejects malformed trees")
    func uiDSLValidationAndRoundTrip() throws {

        let tree = MacHooGlassCard(cornerRadius: 18, padding: 12, accentHex: "#0A84FF") {
            MacHooCameraRow(
                leading: { MacHooSymbol("bolt.fill", size: 16, weight: .semibold, colorHex: "#30D158") },
                centerBelowCamera: { MacHooText("Live Control", style: .headline, weight: .semibold) },
                trailing: { MacHooBadge("120Hz", colorHex: "#0A84FF") }
            )
            MacHooSparkline([0.2, 0.5, 0.9, 0.65], colorHex: "#30D158", height: 26)
            MacHooToggle(key: "turbo", title: "Turbo Mode", isOn: true)
            MacHooSlider(key: "level", title: "Level", value: 0.5, in: 0...1, step: 0.1)
            MacHooPicker(
                key: "mode",
                title: "Mode",
                options: [
                    MacHooPickerOption(id: "auto", label: "Auto"),
                    MacHooPickerOption(id: "manual", label: "Manual")
                ],
                selectedID: "auto"
            )
            MacHooDropZone(id: "compress", title: "Drop files to compress", acceptedTypes: ["public.item"])
            MacHooHStack {
                MacHooButton(id: "apply", title: "Apply", symbolName: "checkmark", role: .primary)
                MacHooSpacer()
                MacHooButton(id: "reset", title: "Reset", role: .destructive)
            }
        }

        try tree.validate()
        let encoded = try JSONEncoder().encode(tree)
        let decoded = try JSONDecoder().decode(MacHooViewNode.self, from: encoded)
        #expect(decoded == tree)

        // Depth > 12 must fail closed before a pathological AST blows the host's SwiftUI layout
        // stack or stalls the main actor walking maliciously nested containers.
        var deep: MacHooViewNode = .text(value: "leaf")
        for _ in 0..<14 { deep = .padded(top: 1, leading: 1, bottom: 1, trailing: 1, child: deep) }
        #expect(throws: MacHooError.self) { try deep.validate() }

        // Non-finite floats (`NaN`/`inf`) poison CoreGraphics path geometry and break JSON.
        let badSpark = MacHooSparkline([0.1, .nan, 0.3])
        #expect(throws: MacHooError.self) { try badSpark.validate() }

        let badHex = MacHooText("Bad", colorHex: "not-a-color")
        #expect(throws: MacHooError.self) { try badHex.validate() }

        // Cap inline base64 images at 256 KiB decoded so a rogue plugin cannot balloon NDJSON
        // frames or blow the host's memory budget with raw bitmaps.
        let hugeB64 = Data(repeating: 0xAA, count: 300_000).base64EncodedString()
        let badImg  = MacHooViewNode.image(base64Data: hugeB64, width: 64, height: 64, cornerRadius: 8)
        #expect(throws: MacHooError.self) { try badImg.validate() }

        // Duplicate option IDs make `selectedID` ambiguous and corrupt host picker tag identity.
        let badPicker = MacHooPicker(
            key: "dup",
            title: "Dup",
            options: [MacHooPickerOption(id: "a", label: "A"), MacHooPickerOption(id: "a", label: "B")],
            selectedID: "a"
        )
        #expect(throws: MacHooError.self) { try badPicker.validate() }

    }

    @Test("SurfaceUpsert, ContributionSync, and MCPToolResult round-trip over live Unix socket IPC")
    @MainActor
    func liveIPCSurfacesContributionsAndMCP() async throws {

        // WARNING: Keep the socket under `/tmp` with an 8-char suffix; Darwin caps `sun_path` at
        // 104 bytes (NUL included) and `NSTemporaryDirectory()` burns half of that up front.
        let tempDir   = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString.prefix(8))", isDirectory: true)
        let socketURL = tempDir.appending(path: "h.sock")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let server = MacHooIPCServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        var receivedMCPResults: [MCPToolResultPayload] = []
        server.onMCPResult = { result in receivedMCPResults.append(result) }

        let plugin = ShowcaseSurfacePlugin()
        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socketURL)
        try await runner.start()
        try await waitUntil {
            server.activeSurfaces.count == 2 && server.contributionsByPlugin[plugin.manifest.id] != nil
        }

        #expect(server.activeSurfaces.count == 2)
        #expect(server.activeSurfaces.contains { $0.kind == .shelfWidget && $0.acceptsFileDrops })
        #expect(server.activeSurfaces.contains { $0.kind == .settingsForm })

        let synced = try #require(server.contributionsByPlugin[plugin.manifest.id])
        #expect(synced.launcherItems.count == 1)
        #expect(synced.actionRingItems.count == 1)
        #expect(synced.mcpTools.count == 1)

        server.broadcastEvent(
            try HostEventPayload.encode(
                kind: .shelfFileDropped,
                value: ShelfFileDropEvent(
                    surfaceID: "drop-shelf",
                    dropZoneID: "compress",
                    dropToken: "drop-tok-1",
                    filePaths: ["/tmp/demo.png"]
                ),
                targetPluginID: plugin.manifest.id
            )
        )
        server.broadcastEvent(
            try HostEventPayload.encode(
                kind: .urlRoute,
                value: URLRouteEvent(pluginID: plugin.manifest.id, path: "inspect", queryItems: ["tab": "live"]),
                targetPluginID: plugin.manifest.id
            )
        )
        server.broadcastEvent(
            try HostEventPayload.encode(
                kind: .mcpToolInvoked,
                value: MCPToolInvocationEvent(invocationID: "inv-7", toolName: "showcase.ping", argumentsJSON: "{\"x\":1}"),
                targetPluginID: plugin.manifest.id
            )
        )

        try await waitUntil {
            plugin.droppedFiles == ["/tmp/demo.png"]
                && plugin.routedPaths == ["inspect"]
                && receivedMCPResults.count == 1
        }

        #expect(plugin.droppedFiles == ["/tmp/demo.png"])
        #expect(plugin.routedPaths == ["inspect"])
        #expect(receivedMCPResults.count == 1)
        #expect(receivedMCPResults.first?.invocationID == "inv-7")
        #expect(receivedMCPResults.first?.contentText == "pong:{\"x\":1}")

        // Disconnecting without `.reloadNotice(.prepare)` must scrub live surfaces and synced
        // contributions alike so dead plugins never leave phantom Launcher or Action Ring entries.
        await runner.stop()
        try await waitUntil {
            server.activeSurfaces.isEmpty && server.contributionsByPlugin.isEmpty
        }
        #expect(server.activeSurfaces.isEmpty)
        #expect(server.contributionsByPlugin.isEmpty)

    }

    @Test("Ed25519 bundle signing verifies authentic bundles and rejects tampering or untrusted keys")
    func ed25519SigningAndCatalogValidation() throws {

        let tempDir   = FileManager.default.temporaryDirectory.appending(path: "machoo-sig-\(UUID().uuidString)")
        let binURL    = tempDir.appending(path: "DemoRunner")
        let bundleURL = tempDir.appending(path: "Demo.machooext", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        try Data("#!/bin/sh\necho ok\n".utf8).write(to: binURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binURL.path)

        let manifest = PluginManifest(
            id: "dev.machoo.signed.demo",
            name: "Signed Demo",
            version: "1.2.0",
            summary: "Signed bundle test.",
            category: .utilities,
            requiredPermissions: [.ipc, .expandedPanel, .shelfWidget, .menuBarExtra, .lockScreenWidget, .settingsForm, .floatingPopover]
        )
        _ = try ExtensionBundleTool.pack(plugin: manifest, executableURL: binURL, destinationBundleURL: bundleURL)

        let keys     = try ExtensionPublisherKeyPair.generate(keyID: "machoo-official-2026")
        let envelope = try ExtensionBundleSigner.signBundle(
            at: bundleURL,
            privateKeyBase64: keys.privateKeyBase64,
            keyID: keys.keyID
        )

        let verified = try ExtensionBundleVerifier.verifySignedBundle(
            at: bundleURL,
            trustedPublicKeys: [keys.keyID: keys.publicKeyBase64]
        )
        #expect(verified.manifest.plugin.id == "dev.machoo.signed.demo")
        #expect(verified.signature.keyID == "machoo-official-2026")

        // SAFETY: Verification must fail closed against an empty keyring; a valid signature from
        // an unknown publisher key is indistinguishable from a self-signed forgery.
        #expect(throws: Error.self) {
            _ = try ExtensionBundleVerifier.verifySignedBundle(at: bundleURL, trustedPublicKeys: [:])
        }

        let listing = ExtensionStoreListing(
            id: manifest.id,
            name: manifest.name,
            version: manifest.version,
            summary: manifest.summary,
            author: "MacHoo",
            publisherKeyID: keys.keyID,
            downloadURL: "https://github.com/unagys/MacHoo-Features/releases/download/v1.2.0/Demo.machooext.zip",
            archiveSHA256: envelope.executableSHA256,
            ed25519Signature: envelope.signatureBase64,
            surfaces: [.shelfWidget, .expandedPanel]
        )
        let catalog = ExtensionStoreCatalog(
            publisherPublicKeys: [keys.keyID: keys.publicKeyBase64],
            extensions: [listing]
        )
        try catalog.validate()

        // SAFETY: Cleartext HTTP downloads must be rejected even when the SHA-256 and Ed25519
        // signature fields are syntactically valid.
        let insecureListing = ExtensionStoreListing(
            id: manifest.id,
            name: manifest.name,
            version: manifest.version,
            summary: manifest.summary,
            author: "MacHoo",
            publisherKeyID: keys.keyID,
            downloadURL: "http://insecure.example.com/demo.zip",
            archiveSHA256: envelope.executableSHA256,
            ed25519Signature: envelope.signatureBase64
        )
        #expect(throws: MacHooError.self) { try insecureListing.validate() }

        // SAFETY: Mutating `bin/DemoRunner` after signing breaks both the bundle hash and the
        // canonical Ed25519 payload, catching post-sign supply-chain tampering.
        try Data("#!/bin/sh\necho tampered\n".utf8).write(to: bundleURL.appending(path: "bin/DemoRunner"))
        #expect(throws: Error.self) {
            _ = try ExtensionBundleVerifier.verifySignedBundle(
                at: bundleURL,
                trustedPublicKeys: [keys.keyID: keys.publicKeyBase64]
            )
        }

    }

    // MARK: - Private Helpers

    /// Polls a main-actor predicate in 15 ms intervals until it returns `true` or `timeoutMilliseconds` expires.
    @MainActor
    private func waitUntil(timeoutMilliseconds: Int = 2_000, condition: @MainActor () -> Bool) async throws {

        let attempts = max(1, timeoutMilliseconds / 15)
        for _ in 0..<attempts {

            if condition() { return }
            // HACK: Bounded 15 ms polling lets `DispatchSourceRead` socket callbacks drain on
            // the main actor without hard-coding a brittle fixed sleep.
            try await Task.sleep(for: .milliseconds(15))

        }

    }

}

// MARK: - Fixtures

/// Publishes declarative surfaces, syncs host contributions, and handles live IPC events for surface tests.
@MainActor
private final class ShowcaseSurfacePlugin: MacHooPlugin {

    let manifest = PluginManifest(
        id: "dev.machoo.test.showcase",
        name: "Showcase",
        version: "1.0.0",
        summary: "Exercises all 9 surfaces over live IPC.",
        category: .utilities,
        requiredPermissions: [.ipc, .shelfWidget, .launcher, .actionRing, .mcpTools, .urlRoutes]
    )

    var droppedFiles: [String] = []
    var routedPaths: [String]  = []

    private var dropSub: MacHooSubscription?
    private var routeSub: MacHooSubscription?
    private var mcpSub: MacHooSubscription?

    func activate(in context: any MacHooHostContext) async throws {

        dropSub = context.capabilities.surfaces.onFileDropped.connect { [weak self] event in
            self?.droppedFiles.append(contentsOf: event.filePaths)
        }
        routeSub = context.capabilities.urlRoutes.onURLRoute.connect { [weak self] event in
            self?.routedPaths.append(event.path)
        }
        mcpSub = context.capabilities.surfaces.onMCPToolInvoked.connect { [weak context] event in
            guard let context else { return }
            // Signal callbacks are synchronous, so hop into a `@MainActor` `Task` to send the
            // async MCP result back over the socket without stalling the read loop.
            Task { @MainActor in
                try? await context.capabilities.surfaces.submitMCPResult(
                    MCPToolResultPayload(
                        pluginID: "dev.machoo.test.showcase",
                        invocationID: event.invocationID,
                        toolName: event.toolName,
                        contentText: "pong:\(event.argumentsJSON)"
                    )
                )
            }
        }

        try await context.capabilities.surfaces.publishSurface(
            SurfaceUpsertPayload(
                pluginID: manifest.id,
                surfaceID: "drop-shelf",
                kind: .shelfWidget,
                title: "Quick Drop",
                symbolName: "tray.and.arrow.down.fill",
                acceptsFileDrops: true,
                acceptedFileTypes: ["public.item"],
                node: MacHooDropZone(id: "compress", title: "Drop files")
            )
        )

        try await context.capabilities.surfaces.publishSurface(
            SurfaceUpsertPayload(
                pluginID: manifest.id,
                surfaceID: "prefs",
                kind: .settingsForm,
                title: "Showcase Settings",
                node: MacHooVStack { MacHooToggle(key: "enabled", title: "Enabled", isOn: true) }
            )
        )

        try await context.capabilities.surfaces.syncContributions(
            ContributionSyncPayload(
                pluginID: manifest.id,
                launcherItems: [
                    LauncherItemContribution(id: "open", title: "Open Showcase", actionID: "open")
                ],
                actionRingItems: [
                    ActionRingItemContribution(id: "ring-open", title: "Showcase", symbolName: "sparkles", actionID: "open")
                ],
                mcpTools: [
                    MCPToolContribution(name: "showcase.ping", title: "Ping", description: "Echo arguments.")
                ]
            )
        )

    }

    func deactivate() async {

        dropSub?.disconnect(); dropSub = nil
        routeSub?.disconnect(); routeSub = nil
        mcpSub?.disconnect(); mcpSub = nil

    }

}
