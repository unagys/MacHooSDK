import AppKit
import Combine
import Foundation
import MacHooSDK
@testable import MacHooSimulator
import MacHooUI
import Observation
import SwiftUI
import Testing

// MARK: - Simulator Motion & Hover Overlay Tests

@Suite("Simulator native motion & hover overlay", .serialized)
@MainActor
struct SimulatorMotionTests {

    private let pluginID = "com.example.simulator.motion"
    private let grants: Set<PluginPermission> = [.ipc, .expandedPanel, .mediaRead, .mediaControl, .systemEvents]

    @Test("Motion policy maps all five transition hints and honors both simulator and OS Reduce Motion")
    func motionPolicyMatrixAndReduceMotion() {

        // Both simulator toggle and OS preference must independently activate Reduced Motion.
        #expect(!SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: false,
            environment: HostEnvironmentInfo(prefersReducedMotion: false)
        ))
        #expect(SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: true,
            environment: HostEnvironmentInfo(prefersReducedMotion: false)
        ))
        #expect(SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: false,
            environment: HostEnvironmentInfo(prefersReducedMotion: true)
        ))
        #expect(SimulatorMotionPolicy.isReducedMotion(
            osReduceMotion: true,
            environment: HostEnvironmentInfo(prefersReducedMotion: true)
        ))

        for hint in MacHooTransitionHint.allCases {

            let normal  = SimulatorMotionPolicy.resolve(hint: hint, reducedMotion: false)
            let reduced = SimulatorMotionPolicy.resolve(hint: hint, reducedMotion: true)

            #expect(normal.hint == hint)
            #expect(reduced.hint == hint)
            #expect(!reduced.allowsDirectionalTravel, "Reduced Motion must never allow directional travel for \(hint).")

            switch hint {
            case .none:
                #expect(normal.curve == .none && normal.animation == nil && normal.duration == 0)
                #expect(normal.contentBehavior == .identity)
                #expect(normal.structuralTransition == .identity)
                #expect(reduced.curve == .none && reduced.animation == nil && reduced.duration == 0)
                #expect(reduced.contentBehavior == .identity)
                #expect(reduced.structuralTransition == .identity)

            case .smooth:
                #expect(normal.curve == .smooth && normal.animation != nil && normal.duration > 0)
                #expect(normal.contentBehavior == .identity)
                #expect(normal.structuralTransition == .opacity)
                #expect(!normal.allowsDirectionalTravel)
                #expect(reduced.curve == .crossfade && reduced.animation != nil && reduced.duration <= 0.18)
                #expect(reduced.contentBehavior == .opacity)
                #expect(reduced.structuralTransition == .opacity)

            case .crossfade:
                #expect(normal.curve == .crossfade && normal.animation != nil && normal.duration > 0)
                #expect(normal.contentBehavior == .opacity)
                #expect(normal.structuralTransition == .opacity)
                #expect(!normal.allowsDirectionalTravel)
                #expect(reduced.curve == .crossfade && reduced.animation != nil && reduced.duration <= 0.18)
                #expect(reduced.contentBehavior == .opacity)

            case .numericText:
                #expect(normal.curve == .smooth && normal.animation != nil && normal.duration > 0)
                #expect(normal.contentBehavior == .numericText)
                #expect(normal.structuralTransition == .opacity)
                #expect(!normal.allowsDirectionalTravel)
                #expect(reduced.curve == .crossfade && reduced.animation != nil && reduced.duration <= 0.18)
                #expect(reduced.contentBehavior == .opacity)

            case .cardSlide:
                #expect(normal.curve == .slide && normal.animation != nil && normal.duration > 0)
                #expect(normal.contentBehavior == .opacity)
                #expect(normal.structuralTransition == .slideAndOpacity)
                #expect(normal.allowsDirectionalTravel)
                #expect(reduced.curve == .crossfade && reduced.animation != nil && reduced.duration <= 0.18)
                #expect(reduced.structuralTransition == .opacity)
            }

        }

    }

    @Test("Hover controller supports synchronous interruptible reversals and idempotent teardown with zero timers")
    func hoverControllerInterruptibleLifecycle() {

        let controller = SimulatorHoverController()
        var changes: [Bool] = []
        let subscription = controller.$isHovered.dropFirst().sink { changes.append($0) }
        defer { subscription.cancel() }
        #expect(!controller.isHovered)
        #expect(changes.count == 0)

        // Two exits during cleanup must not invalidate the view twice.
        controller.setHovered(false)
        #expect(changes.count == 0)

        // Interruptible enter -> exit -> enter -> exit settles synchronously.
        controller.setHovered(true)
        controller.setHovered(true)
        #expect(controller.isHovered && changes.count == 1)

        controller.setHovered(false)
        #expect(!controller.isHovered && changes.count == 2)

        controller.setHovered(true)
        #expect(controller.isHovered && changes.count == 3)

        controller.reset()
        #expect(!controller.isHovered && changes.count == 4)

        #expect(changes == [true, false, true, false])
        controller.reset()
        #expect(!controller.isHovered && changes.count == 4)

    }

    @Test("Mounted .animated preserves descendant state identity and button actions across hints and Reduce Motion")
    func mountedAnimatedPreservesStateIdentityAndActionHits() async throws {

        var actions: [(String, [String: String])] = []
        let state = AnimatedHarnessState(
            hint: .smooth,
            count: 1,
            prefersReducedMotion: false
        )
        var disclosureBinding: Binding<Bool>?

        let pane = MotionPane(
            AnimatedHarnessView(
                state: state,
                pluginID: pluginID,
                onAction: { id, params in actions.append((id, params)) },
                captureDisclosure: { disclosureBinding = $0 }
            ),
            size: CGSize(width: 340, height: 180)
        )
        defer { pane.close() }

        _ = try await pane.waitForButton("Trigger")
        let initialBinding = try #require(disclosureBinding)
        #expect(initialBinding.wrappedValue == false)
        initialBinding.wrappedValue = true
        pane.layout()
        #expect(initialBinding.wrappedValue == true)
        #expect(pane.accessibleText.contains("Count 1"))

        // Cycle every transition hint and Reduce Motion while updating discrete content.
        let steps: [(MacHooTransitionHint, Int, Bool)] = [
            (.numericText, 2, false),
            (.crossfade, 3, false),
            (.cardSlide, 4, false),
            (.cardSlide, 5, true),
            (.none, 6, true),
            (.smooth, 7, false)
        ]
        for (hint, count, reduced) in steps {

            state.hint                 = hint
            state.count                = count
            state.prefersReducedMotion = reduced
            try await pane.waitForText("Count \(count)")
            let currentBinding = try #require(disclosureBinding)
            #expect(
                currentBinding.wrappedValue == true,
                "Expected local disclosure state to survive hint=\(hint.rawValue) reduced=\(reduced)."
            )

        }

        let button  = try await pane.waitForButton("Trigger")
        let pressed = button.accessibilityPerformPress?()
        try #require(pressed == true)
        #expect(actions.count == 1)
        #expect(actions[0].0 == "motion.tap")
        #expect(actions[0].1 == ["step": "7"])

    }

    @Test("Mounted .hoverOverlay keeps layout size and content state intact, dims scrim, and routes actions")
    func mountedHoverOverlayScrimActionsIdentityAndLifecycle() async throws {

        var actions: [(String, [String: String])] = []
        let state = HoverHarnessState(
            scrimOpacity: 0.55,
            transition: .none,
            prefersReducedMotion: false,
            hoverOverride: false
        )
        var disclosureBinding: Binding<Bool>?

        let pane = MotionPane(
            HoverHarnessView(
                state: state,
                pluginID: pluginID,
                onAction: { id, params in actions.append((id, params)) },
                captureDisclosure: { disclosureBinding = $0 }
            ),
            size: CGSize(width: 340, height: 180)
        )
        defer { pane.close() }

        // 1. Resting state (not hovered): expand disclosure first, verify base control, and capture steady resting baseline.
        let baseButton = try await pane.waitForButton("Base Action")
        #expect(pane.button("Overlay Action") == nil)
        let binding = try #require(disclosureBinding)
        binding.wrappedValue = true
        try await pane.waitForText("Inner Body")
        #expect(binding.wrappedValue == true)

        let baseBitmap    = try pane.capture()
        let baseLuminance = averageCenterLuminance(in: baseBitmap)
        let baseCardFrame = try #require(pane.button("Base Action")?.accessibilityFrame?())

        try #require(baseButton.accessibilityPerformPress?() == true)
        #expect(actions.map(\.0) == ["base.tap"])

        // 2. Immediate `.none` hover reveal: scrim visibly darkens, overlay button mounts & presses, content frame stays fixed.
        state.hoverOverride = true
        let overlayButton   = try await pane.waitForButton("Overlay Action")
        let hoveredBitmap   = try pane.capture()
        let hoveredLum      = averageCenterLuminance(in: hoveredBitmap)
        #expect(hoveredLum < baseLuminance - 0.10, "Expected dark hover scrim to reduce luminance (\(hoveredLum) vs \(baseLuminance)).")

        try #require(overlayButton.accessibilityPerformPress?() == true)
        #expect(actions.map(\.0) == ["base.tap", "overlay.tap"])

        let hoveredBaseFrame = try #require(pane.button("Base Action")?.accessibilityFrame?())
        #expect(abs(hoveredBaseFrame.origin.y - baseCardFrame.origin.y) < 1.0)
        #expect(abs(hoveredBaseFrame.size.width - baseCardFrame.size.width) < 1.0)

        // 3. Rapid interruptible hover flips across all transition hints & Reduce Motion preserve content disclosure state.
        for (hint, reduced) in [
            (MacHooTransitionHint.smooth, false),
            (.crossfade, false),
            (.numericText, false),
            (.cardSlide, false),
            (.cardSlide, true),
            (.none, true)
        ] {

            state.transition           = hint
            state.prefersReducedMotion = reduced
            state.hoverOverride        = false
            pane.layout()
            state.hoverOverride        = true
            _ = try await pane.waitForButton("Overlay Action")
            #expect(try #require(disclosureBinding).wrappedValue == true)

        }

        // 4. Exit hover: overlay disappears cleanly, luminance restores, and base action remains pressable.
        state.transition    = .none
        state.hoverOverride = false
        try await waitUntil {
            pane.layout()
            return pane.button("Overlay Action") == nil
        }
        let exitedBitmap = try pane.capture()
        let exitedLum    = averageCenterLuminance(in: exitedBitmap)
        #expect(abs(exitedLum - baseLuminance) < 0.03, "Expected exited luminance (\(exitedLum)) to match resting (\(baseLuminance)).")
        let baseAfter = try await pane.waitForButton("Base Action")
        try #require(baseAfter.accessibilityPerformPress?() == true)
        #expect(actions.map(\.0) == ["base.tap", "overlay.tap", "base.tap"])

    }

    @Test("Bound .animated and .hoverOverlay retain no stale data or stuck hover across permission revocation")
    func boundAnimatedAndHoverOverlayPermissionInvalidation() async throws {

        let session = MotionIPCSession()
        defer { session.stop() }
        try await session.connect(pluginID, grants: grants)
        let model = session.model

        let node = MacHooHoverOverlay(
            scrimOpacity: 0.45,
            transition: .cardSlide,
            content: {
                MacHooVStack(spacing: 4) {
                    MacHooText(.musicTitle, weight: .semibold).transition(.crossfade)
                    MacHooText(.batteryPercentage).transition(.numericText)
                }
                .frame(minWidth: 240, minHeight: 72)
            },
            overlay: {
                MacHooVStack(spacing: 4) {
                    MacHooText(.musicArtist).transition(.smooth)
                    MacHooPlayPauseButton()
                        .enabled(when: .status(domain: .mediaRead, state: .available))
                        .transition(.cardSlide)
                }
            }
        )
        let surface = SurfaceUpsertPayload(
            pluginID: pluginID,
            surfaceID: "motion-bound",
            kind: .expandedPanel,
            title: "Motion Bound",
            cameraCutoutLayout: .belowCamera,
            node: node
        )
        try await session.send(.surfaceUpsert(surface))
        #expect(model.runScenario(id: "media").succeeded)
        #expect(model.runScenario(id: "battery").succeeded)
        let batteryText = try #require(model.bindings.text(.batteryPercentage, for: pluginID))

        let hoverState = BoundMotionHarnessState(hoverOverride: true, prefersReducedMotion: false)
        let pane       = MotionPane(
            BoundMotionHarnessView(
                node: node,
                pluginID: pluginID,
                bindings: model.bindings,
                state: hoverState
            ),
            size: CGSize(width: 320, height: 140)
        )
        defer { pane.close() }

        // Authorized + hovered: bound title, artist, battery numeric text, and Pause button render and work.
        let pauseButton  = try await pane.waitForButton("Pause")
        let activeLabels = pane.accessibleText
        #expect(activeLabels.contains("Midnight Groove"))
        #expect(activeLabels.contains("Simulator Trio"))
        #expect(activeLabels.contains(batteryText))

        try #require(pauseButton.accessibilityPerformPress?() == true)
        _ = try await pane.waitForButton("Play")
        try await waitUntil { session.results.count >= 1 }
        #expect(session.results.first?.status == .confirmed)
        #expect(session.results.first?.confirmedSnapshot?.isPlaying == false)
        #expect(session.actions.isEmpty)

        // Revoke media and system-event grants while hovered: immediate lock, zero stale bound labels.
        #expect(model.server.setGrantedPermissions([.ipc, .expandedPanel], for: pluginID))
        try await pane.waitForText("Bound Surface Locked")
        let revokedLabels = pane.accessibleText
        let sensitive     = Set(["Midnight Groove", "Simulator Trio", "Play", "Pause", batteryText])
        #expect(revokedLabels.isDisjoint(with: sensitive))

        // Broadcast while revoked cannot leak into the locked view or cache.
        #expect(model.runScenario(id: "media").succeeded)
        #expect(model.runScenario(id: "battery").succeeded)
        pane.layout()
        #expect(pane.accessibleText.isDisjoint(with: sensitive))

        // Re-grant with no hover override and no fresh media sample: no stale track data or stuck hover overlay.
        hoverState.hoverOverride = nil
        #expect(model.server.setGrantedPermissions(grants, for: pluginID))
        try await session.send(.surfaceUpsert(surface))
        try await waitUntil {
            pane.layout()
            return !pane.accessibleText.contains("Bound Surface Locked")
        }
        let regrantedLabels = pane.accessibleText
        #expect(regrantedLabels.isDisjoint(with: sensitive))
        #expect(pane.button("Play") == nil && pane.button("Pause") == nil)

    }

    @Test("Deeply nested .animated and .hoverOverlay render without runaway generic recursion and dispatch leaf actions")
    func deepNestedAnimatedAndHoverOverlayRenderCleanly() async throws {

        var actions: [String] = []
        var nested: MacHooViewNode = MacHooButton(id: "deep.leaf", title: "Deep Leaf")
        let hints: [MacHooTransitionHint] = [.none, .smooth, .crossfade, .numericText, .cardSlide]
        for depth in 0..<5 {

            let hint = hints[depth % hints.count]
            nested = MacHooHoverOverlay(
                scrimOpacity: 0.2,
                transition: hint,
                content: { nested.transition(hint) },
                overlay: { MacHooText("Layer \(depth)") }
            )

        }
        try nested.validateTree()

        let pane = MotionPane(
            MacHooNodeRendererView(node: nested, pluginID: pluginID) { id, _ in
                actions.append(id)
            }
            .environment(\.macHooEnvironment, HostEnvironmentInfo(surfaceKind: .dynamicIsland, prefersReducedMotion: false))
            .environment(\.simulatorHoverOverride, false),
            size: CGSize(width: 280, height: 100)
        )
        defer { pane.close() }

        let leaf    = try await pane.waitForButton("Deep Leaf")
        _           = try pane.capture()
        let pressed = leaf.accessibilityPerformPress?()
        try #require(pressed == true)
        #expect(actions == ["deep.leaf"])

    }

}

// MARK: - Test Harnesses

@MainActor
@Observable
private final class AnimatedHarnessState {

    var hint: MacHooTransitionHint
    var count: Int
    var prefersReducedMotion: Bool

    init(hint: MacHooTransitionHint, count: Int, prefersReducedMotion: Bool) {

        self.hint                 = hint
        self.count                = count
        self.prefersReducedMotion = prefersReducedMotion

    }

}

private struct AnimatedHarnessView: View {

    let state: AnimatedHarnessState
    let pluginID: String
    let onAction: (String, [String: String]) -> Void
    let captureDisclosure: @MainActor (Binding<Bool>) -> Void

    var body: some View {

        let node = MacHooVStack(spacing: 6) {
            MacHooText("Count \(state.count)")
            MacHooDisclosure(id: "motion.disc", title: "Details", isExpanded: false, actionID: nil) {
                MacHooText("Preserved Body")
            }
            MacHooButton(id: "motion.tap", title: "Trigger", parameters: ["step": "\(state.count)"])
        }
        .transition(state.hint)

        MacHooNodeRendererView(node: node, pluginID: pluginID, onAction: onAction)
            .disclosureGroupStyle(MotionDisclosureProbe(capture: captureDisclosure))
            .environment(
                \.macHooEnvironment,
                HostEnvironmentInfo(surfaceKind: .dynamicIsland, prefersReducedMotion: state.prefersReducedMotion)
            )

    }

}

@MainActor
@Observable
private final class HoverHarnessState {

    var scrimOpacity: Double
    var transition: MacHooTransitionHint
    var prefersReducedMotion: Bool
    var hoverOverride: Bool?

    init(
        scrimOpacity: Double,
        transition: MacHooTransitionHint,
        prefersReducedMotion: Bool,
        hoverOverride: Bool?
    ) {

        self.scrimOpacity         = scrimOpacity
        self.transition           = transition
        self.prefersReducedMotion = prefersReducedMotion
        self.hoverOverride        = hoverOverride

    }

}

private struct HoverHarnessView: View {

    let state: HoverHarnessState
    let pluginID: String
    let onAction: (String, [String: String]) -> Void
    let captureDisclosure: @MainActor (Binding<Bool>) -> Void

    var body: some View {

        let node = MacHooHoverOverlay(
            scrimOpacity: state.scrimOpacity,
            transition: state.transition,
            content: {
                MacHooVStack(spacing: 6) {
                    MacHooButton(id: "base.tap", title: "Base Action")
                    MacHooDisclosure(id: "hover.disc", title: "Inner", isExpanded: false, actionID: nil) {
                        MacHooText("Inner Body")
                    }
                }
                .frame(minWidth: 240, minHeight: 96)
                .background(.custom(hex: "#FFFFFF"), cornerRadius: 10)
            },
            overlay: {
                MacHooVStack(spacing: 4) {
                    MacHooText("Hover Controls")
                    MacHooButton(id: "overlay.tap", title: "Overlay Action")
                }
            }
        )

        MacHooNodeRendererView(node: node, pluginID: pluginID, onAction: onAction)
            .disclosureGroupStyle(MotionDisclosureProbe(capture: captureDisclosure))
            .environment(
                \.macHooEnvironment,
                HostEnvironmentInfo(surfaceKind: .dynamicIsland, prefersReducedMotion: state.prefersReducedMotion)
            )
            .environment(\.simulatorHoverOverride, state.hoverOverride)

    }

}

@MainActor
@Observable
private final class BoundMotionHarnessState {

    var hoverOverride: Bool?
    var prefersReducedMotion: Bool

    init(hoverOverride: Bool?, prefersReducedMotion: Bool) {

        self.hoverOverride        = hoverOverride
        self.prefersReducedMotion = prefersReducedMotion

    }

}

private struct BoundMotionHarnessView: View {

    let node: MacHooViewNode
    let pluginID: String
    let bindings: SimulatorBindingStore
    let state: BoundMotionHarnessState

    var body: some View {

        MacHooNodeRendererView(node: node, pluginID: pluginID, bindings: bindings) { _, _ in
            Issue.record("Native simulator playback command unexpectedly escaped to plugin callback.")
        }
        .environment(
            \.macHooEnvironment,
            HostEnvironmentInfo(surfaceKind: .dynamicIsland, prefersReducedMotion: state.prefersReducedMotion)
        )
        .environment(\.simulatorHoverOverride, state.hoverOverride)

    }

}

private struct MotionDisclosureProbe: DisclosureGroupStyle {

    let capture: @MainActor (Binding<Bool>) -> Void

    func makeBody(configuration: Configuration) -> some View {

        let _ = capture(configuration.$isExpanded)
        VStack(alignment: .leading, spacing: 4) {
            configuration.label
            if configuration.isExpanded { configuration.content }
        }

    }

}

@MainActor
private final class MotionOffscreenWindow: NSWindow {

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }

}

@MainActor
private final class MotionPane {

    private let window: NSWindow
    private let host: NSView

    init(_ view: some View, size: CGSize) {

        _ = NSApplication.shared
        let bounds = NSRect(origin: .zero, size: size)
        window     = MotionOffscreenWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance           = NSAppearance(named: .darkAqua)
        let hosting = NSHostingView(
            rootView: view
                .frame(width: size.width, height: size.height)
                .environment(\.accessibilityEnabled, true)
                .environment(\.controlActiveState, .key)
                .environment(\.colorScheme, .dark)
        )
        hosting.sizingOptions = []
        host                  = hosting
        window.contentView    = host
        host.frame            = bounds

    }

    func layout() {

        host.layoutSubtreeIfNeeded()
        host.displayIfNeeded()

    }

    func close() {

        #expect(!window.isVisible)
        window.contentView = nil
        window.close()

    }

    private var elements: [AnyObject] {

        var pending = host.accessibilityChildren() ?? []
        var result  = [AnyObject]()
        var seen    = Set<ObjectIdentifier>()
        while let value = pending.popLast() {

            let element = value as AnyObject
            guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
            result.append(element)
            pending += element.accessibilityChildren?() ?? []

        }
        return result

    }

    var accessibleText: Set<String> {

        var labels = Set<String>()
        for node in elements {

            if let title = node.accessibilityTitle?() { labels.insert(title) }
            if let label = node.accessibilityLabel?() { labels.insert(label) }
            if node.accessibilityRole?() == .staticText {

                let value: String? = node.accessibilityValue?()
                if let value { labels.insert(value) }

            }

        }
        return labels

    }

    func button(_ label: String) -> AnyObject? {

        elements.first {

            $0.accessibilityRole?() == .button &&
                ($0.accessibilityLabel?() == label || $0.accessibilityTitle?() == label)

        }

    }

    func waitForButton(_ name: String) async throws -> AnyObject {

        var found: AnyObject?
        try await waitUntil {

            self.layout()
            found = self.button(name)
            return found != nil

        }
        return try #require(found, "Missing mounted button '\(name)'.")

    }

    func waitForText(_ text: String) async throws {

        try await waitUntil {

            self.layout()
            return self.accessibleText.contains(text)

        }

    }

    func capture() throws -> NSBitmapImageRep {

        layout()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep

    }

}

@MainActor
private final class MotionIPCSession {

    let model: MacHooSimulatorModel
    private let client: MacHooIPCClient
    private(set) var actions: [PluginActionPayload] = []
    private(set) var results: [MediaCommandResult]  = []

    init() {

        let url = URL(fileURLWithPath: "/tmp/mh-mot-\(UUID().uuidString.prefix(8))/ui.sock")
        model   = MacHooSimulatorModel(socketURL: url)
        client  = MacHooIPCClient(socketURL: url)

    }

    func connect(_ id: String, grants: Set<PluginPermission>) async throws {

        model.useLocalFixturePermissionProvider(allowing: grants)
        try model.start()
        client.onMessage = { [weak self] message in

            switch message.payload {
            case .pluginAction(let action):
                self?.actions.append(action)
            case .hostEvent(let event) where event.kind == .mediaCommandResult:
                if let decoded = try? event.decode(MediaCommandResult.self) {

                    self?.results.append(decoded)

                }
            default:
                break
            }

        }
        try client.connect()
        try await send(.handshake(.init(
            pluginID: id,
            clientName: "MotionTests",
            clientVersion: "1.0.0",
            requestedPermissions: Array(grants),
            additionalEvents: [.permissionsChanged]
        )))

    }

    func send(_ payload: MacHooWireMessage.Payload) async throws {

        let reply = try await client.sendRequest(.init(payload: payload), timeoutSeconds: 2)
        guard case .ack(let ack) = reply.payload, ack.accepted else {

            throw MacHooError.invalidWirePayload(reason: "Unexpected simulator reply.")

        }

    }

    func stop() {

        client.disconnect()
        model.stop()
        try? FileManager.default.removeItem(at: client.socketURL.deletingLastPathComponent())

    }

}

@MainActor
private func waitUntil(_ ready: () -> Bool) async throws {

    let deadline = ContinuousClock.now + .seconds(2)
    while !ready() {

        try #require(ContinuousClock.now < deadline, "Timed out waiting for simulator view update.")
        try await Task.sleep(for: .milliseconds(10), tolerance: .milliseconds(2))

    }

}

private func averageCenterLuminance(in bitmap: NSBitmapImageRep) -> Double {

    let width  = bitmap.pixelsWide
    let height = bitmap.pixelsHigh
    guard width > 0, height > 0 else { return 0 }
    let x0 = width / 4
    let x1 = (width * 3) / 4
    let y0 = height / 4
    let y1 = (height * 3) / 4
    var sum   = 0.0
    var count = 0
    for y in stride(from: y0, to: y1, by: 2) {

        for x in stride(from: x0, to: x1, by: 2) {

            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
            sum += 0.2126 * Double(color.redComponent)
                + 0.7152 * Double(color.greenComponent)
                + 0.0722 * Double(color.blueComponent)
            count += 1

        }

    }
    return count > 0 ? sum / Double(count) : 0

}
