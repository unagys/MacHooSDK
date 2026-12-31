import Foundation
import MacHooSDK
import MacHooSDKTesting
import MacHooUI
import Testing

/// Verifies `MacHooUI` v1.1 nodes, templates, validation bounds, atomic keyed patching, and wire compatibility.
@Suite("MacHooUI v2 Module, Rich Nodes, Semantic Tokens, Patching & Templates")
struct MacHooUIV2ModuleTests {

    // MARK: - Tests

    @Test("Encodes, decodes, and validates all v1.1 MacHooUI nodes and generic templates")
    func v11NodesAndTemplatesRoundTrip() throws {

        // Pin to a deterministic epoch inside the 2000...2200 validation window so `liveTimer`
        // round-trips without `Date` drift or range rejections.
        let refDate = Date(timeIntervalSince1970: 1_800_000_000)
        let tree = MacHooVStack(spacing: 10) {

            MacHooTemplates.cameraSafeHeader(
                title: "Build Monitor",
                subtitle: "Zero-IPC live timer & CA rings",
                symbolName: "hammer.fill",
                badgeText: "v1.1",
                accentHex: "#34C759"
            )

            MacHooGrid(columns: 2, spacing: 8) {

                MacHooTemplates.metricTile(
                    id: "metric-cpu",
                    title: "CPU",
                    value: "12%",
                    subtitle: "Nominal",
                    symbolName: "cpu",
                    accentHex: "#0A84FF"
                )
                MacHooActivityRings(
                    [
                        MacHooRingItem(value: 0.85, color: .positive, label: "Tests"),
                        MacHooRingItem(value: 0.42, color: .accent, label: "Cache"),
                        MacHooRingItem(value: 0.65, color: .custom(hex: "#FF9F0A"), label: "Build"),
                    ],
                    size: 48,
                    lineWidth: 5
                )

            }

            MacHooHStack(spacing: 8) {

                MacHooAppIcon(bundleID: "com.apple.dt.Xcode", size: 24)
                MacHooLiveTimer(referenceDate: refDate, style: .timer, countingDown: true, color: .accent)
                    .keyed("live-timer")
                MacHooWaveform([0.1, 0.4, 0.9, 0.6, 0.3], color: .info, height: 22)

            }

            MacHooFilePreview(path: "/tmp/archive.zip", size: 36)
            MacHooSegmented(
                key: "tab",
                options: [
                    MacHooPickerOption(id: "overview", label: "Overview"),
                    MacHooPickerOption(id: "logs", label: "Logs"),
                ],
                selectedID: "overview",
                actionID: "tab.select"
            )
            MacHooDisclosure(id: "advanced", title: "Advanced", symbolName: "slider.horizontal.3", isExpanded: true) {

                MacHooTemplates.secretInputRow(
                    key: "api_key",
                    title: "API Key",
                    placeholder: "sk-...",
                    submitActionID: "secret.save"
                )
                MacHooTextArea(key: "note", placeholder: "Release note", value: "Ready", maxHeight: 80, submitActionID: "note.save")
                MacHooStepper(key: "retries", title: "Retries", value: 3, min: 1, max: 10, step: 1, unit: "x", actionID: "retries.set")

            }

            MacHooMarkdown("**Passed** `36/36` tests cleanly.", maxLines: 2, color: .positive)
            MacHooTemplates.codeCopyCard(label: "Verification", code: "482-910", masked: true)
            MacHooTemplates.statusRow(title: "Status", subtitle: "All green", symbolName: "checkmark.seal", badgeText: "OK")
            MacHooTemplates.keyValueGrid([("Latency", "1.2 ms"), ("RAM", "42 MB")], columns: 2)
            MacHooTemplates.emptyState(
                symbolName: "tray",
                title: "Empty",
                message: "Nothing queued.",
                actionID: "refresh",
                actionTitle: "Refresh"
            )

        }

        // Exercise both `MacHooUI`'s native `validateTree()` and `MacHooSDK`'s `validate()` bridge.
        try tree.validateTree()
        try tree.validate()

        let data    = try JSONEncoder().encode(tree)
        let decoded = try JSONDecoder().decode(MacHooViewNode.self, from: data)
        #expect(decoded == tree)

    }

    @Test("Rejects invalid v1.1 node bounds, duplicate keyed IDs, traversal filePreview paths, and malformed tokens")
    func v11ValidationRejectsInvalidInputs() {

        // Duplicate `.keyed` IDs make `surface.patch` targeting non-deterministic and break
        // host SwiftUI view identity.
        let dupKeys = MacHooVStack {
            MacHooText("A").keyed("dup")
            MacHooText("B").keyed("dup")
        }
        #expect(throws: MacHooUIValidationError.self) { try dupKeys.validateTree() }

        // Empty, non-finite, out-of-range, or >48-bar waveforms would corrupt render-server
        // geometry or turn a compact notch strip into an unbounded bar allocation.
        #expect(throws: MacHooUIValidationError.self) { try MacHooWaveform([]).validateTree() }
        #expect(throws: MacHooUIValidationError.self) { try MacHooWaveform([.nan]).validateTree() }
        #expect(throws: MacHooUIValidationError.self) { try MacHooWaveform([1.5]).validateTree() }
        #expect(throws: MacHooUIValidationError.self) {
            try MacHooWaveform(Array(repeating: 0.5, count: 49)).validateTree()
        }

        #expect(throws: MacHooUIValidationError.self) { try MacHooActivityRings([]).validateTree() }
        #expect(throws: MacHooUIValidationError.self) {
            try MacHooActivityRings([MacHooRingItem(value: 0.5, color: .custom(hex: "not-hex"))]).validateTree()
        }

        // SAFETY: Reject malformed bundle IDs, relative paths, and `..` traversal segments before
        // the host ever hands them to LaunchServices or QuickLook.
        #expect(throws: MacHooUIValidationError.self) { try MacHooAppIcon(bundleID: "../etc").validateTree() }
        #expect(throws: MacHooUIValidationError.self) { try MacHooFilePreview(path: "relative/file.txt").validateTree() }
        #expect(throws: MacHooUIValidationError.self) { try MacHooFilePreview(path: "/tmp/../etc/passwd").validateTree() }

        #expect(throws: MacHooUIValidationError.self) {
            try MacHooViewNode.grid(columns: 0, spacing: 8, children: []).validateTree()
        }
        #expect(throws: MacHooUIValidationError.self) {
            try MacHooViewNode.grid(columns: 7, spacing: 8, children: []).validateTree()
        }

        // Non-finite epochs blow up Foundation date math and host live-timer formatting.
        #expect(throws: MacHooUIValidationError.self) {
            try MacHooViewNode.liveTimer(referenceEpochSeconds: .infinity).validateTree()
        }

    }

    @Test("Applies atomic keyed surface patches and rejects unknown targets or post-patch constraint violations")
    @MainActor
    func keyedPatchingAndIPCWireRoundTrip() async throws {

        let initial = MacHooVStack {
            MacHooText("12%").keyed("cpu-val")
            MacHooText("Idle").keyed("status-val")
        }

        let patched = try initial.applying(patches: [
            MacHooNodePatch(targetNodeID: "cpu-val", replacement: MacHooText("47%")),
            MacHooNodePatch(targetNodeID: "status-val", replacement: MacHooBadge("Active", colorHex: "#34C759")),
        ])
        #expect(patched != initial)

        // Patching replaces only the inner child and preserves the outer `.keyed("cpu-val")`
        // wrapper so subsequent ticks keep addressing the same node without losing view identity.
        let patchedAgain = try patched.applying(patches: [
            MacHooNodePatch(targetNodeID: "cpu-val", replacement: MacHooText("51%")),
        ])
        let encoded = String(decoding: try JSONEncoder().encode(patchedAgain), as: UTF8.self)
        #expect(encoded.contains("51%"))
        #expect(encoded.contains("Active"))

        // SAFETY: Patch batches are atomic and fail closed on unknown or duplicate targets so a
        // half-applied diff never leaves a live surface in a torn state.
        #expect(throws: MacHooUIValidationError.self) {
            _ = try initial.applying(patches: [
                MacHooNodePatch(targetNodeID: "does-not-exist", replacement: MacHooText("X"))
            ])
        }

        #expect(throws: MacHooUIValidationError.self) {
            _ = try initial.applying(patches: [
                MacHooNodePatch(targetNodeID: "cpu-val", replacement: MacHooText("1")),
                MacHooNodePatch(targetNodeID: "cpu-val", replacement: MacHooText("2")),
            ])
        }

        // WARNING: Pin `sentAt` to a whole second; `MacHooWireCodec` uses `.iso8601`, which drops
        // fractional seconds and would fail `decoded == wire` on `Date()`.
        let fixedDate    = Date(timeIntervalSince1970: 1_760_000_000)
        let patchPayload = SurfacePatchPayload(
            pluginID: "dev.machoo.test.patch",
            surfaceID: "panel",
            kind: .expandedPanel,
            patches: [MacHooNodePatch(targetNodeID: "cpu-val", replacement: MacHooText("64%"))]
        )
        let wire    = MacHooWireMessage(sentAt: fixedDate, payload: .surfacePatch(patchPayload))
        try wire.validate()
        let codec   = MacHooWireCodec()
        let decoded = try codec.decode(try codec.encode(wire))
        #expect(decoded == wire)

        // Wire compatibility contract: a v1.0.0 client speaking to a v1.1.0 host codec must keep
        // decoding cleanly across backwards-compatible minor bumps.
        let v10Message = MacHooWireMessage(
            protocolVersion: MacHooProtocolVersion(major: 1, minor: 0, patch: 0),
            sentAt: fixedDate,
            payload: .surfaceUpsert(
                SurfaceUpsertPayload(
                    pluginID: "dev.machoo.test.patch",
                    surfaceID: "panel",
                    kind: .expandedPanel,
                    title: "Panel",
                    node: initial
                )
            )
        )
        #expect(try codec.decode(try codec.encode(v10Message)) == v10Message)

        let mock = MockHostCapabilities()
        try await mock.surfaces.publishSurface(
            SurfaceUpsertPayload(
                pluginID: "dev.machoo.test.patch",
                surfaceID: "panel",
                kind: .expandedPanel,
                title: "Panel",
                node: initial
            )
        )
        try await mock.surfaces.patchSurface(patchPayload)
        #expect(mock.patchedSurfaces.count == 1)
        let updatedJSON = String(decoding: try JSONEncoder().encode(mock.publishedSurfaces[0].node), as: UTF8.self)
        #expect(updatedJSON.contains("64%"))

    }

}
