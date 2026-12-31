import AppKit
import Foundation
import MacHooSDK
@testable import MacHooSimulator
import MacHooUI
import SwiftUI
import Testing

// MARK: - Mounted Disclosure

/// A disclosure style receives the actual mounted binding, even across recursive type erasure.
private struct DisclosureProbe: DisclosureGroupStyle {

    let capture: @MainActor (Binding<Bool>) -> Void

    func makeBody(configuration: Configuration) -> some View {

        let _ = capture(configuration.$isExpanded)
        VStack {
            configuration.label
            if configuration.isExpanded { configuration.content }
        }

    }

}

// MARK: - Settings Simulator Controls Tests

@Suite("Settings Simulator Controls (Disclosure, Slider & Color)")
struct SettingsSimulatorControlsTests {

    @Test("Simulator disclosure toggles locally when actionID is nil on collapsible SettingsSection")
    @MainActor
    func simulatorLocalDisclosureTogglesWithoutActionID() throws {

        var dispatchedActions: [(String, [String: String])] = []
        let node = MacHooDisclosure(
            id: "section.advanced",
            title: "Advanced",
            symbolName: "slider.horizontal.3",
            isExpanded: false,
            actionID: nil
        ) {
            MacHooText("Revealed Child Content")
        }

        let renderer = MacHooNodeRendererView(
            node: node,
            pluginID: "dev.machoo.test.sim-disclosure",
            onAction: { actionID, params in
                dispatchedActions.append((actionID, params))
            }
        )
        _ = NSApplication.shared
        var mounted: Binding<Bool>?
        let host = NSHostingView(rootView: renderer.disclosureGroupStyle(DisclosureProbe { mounted = $0 }))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 140),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer {

            window.contentView = nil
            window.close()

        }
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let collapsed = host.fittingSize.height
        let binding = try #require(mounted)
        #expect(binding.wrappedValue == false)
        binding.wrappedValue = true
        host.layoutSubtreeIfNeeded()
        #expect(binding.wrappedValue == true, "Expected nil-actionID disclosure binding to toggle locally to true.")
        #expect(host.fittingSize.height > collapsed)
        binding.wrappedValue = false
        host.layoutSubtreeIfNeeded()
        #expect(binding.wrappedValue == false)
        #expect(host.fittingSize.height == collapsed)
        #expect(dispatchedActions.isEmpty)
        #expect(!window.isVisible)

    }

    @Test("Simulator disclosure matches native stateful contract for local toggle, IPC callback, and AST refresh")
    @MainActor
    func simulatorDisclosureMatchesNativeStatefulContract() {

        var events: [(String, [String: String])] = []
        let controller = SimulatorDisclosureController(disclosureID: "section.advanced", initialExpanded: false)
        #expect(controller.isExpanded == false)

        // Local nil-actionID toggle flips state without emitting IPC actions.
        controller.setExpanded(true, disclosureID: "section.advanced", actionID: nil) { id, params in
            events.append((id, params))
        }
        #expect(controller.isExpanded == true)
        #expect(events.isEmpty)

        // Parent AST republish with unchanged initialExpanded preserves user's local expansion.
        controller.syncExternal(disclosureID: "section.advanced", initialExpanded: false)
        #expect(controller.isExpanded == true)

        // Non-nil actionID updates local state AND emits ["id": ..., "expanded": ...] matching native host.
        controller.setExpanded(false, disclosureID: "section.advanced", actionID: "disc.toggle") { id, params in
            events.append((id, params))
        }
        #expect(controller.isExpanded == false)
        #expect(events.count == 1)
        #expect(events[0].0 == "disc.toggle")
        #expect(events[0].1 == ["id": "section.advanced", "expanded": "false"])

        // Explicit external change to initialExpanded or disclosureID syncs cleanly.
        controller.syncExternal(disclosureID: "section.advanced", initialExpanded: true)
        #expect(controller.isExpanded == true)

        controller.syncExternal(disclosureID: "section.other", initialExpanded: false)
        #expect(controller.isExpanded == false)

    }

    @Test("Simulator slider coalesces drag ticks, snaps steps, handles discrete edits, and flushes safely on disappear")
    @MainActor
    func simulatorSliderCoalescesDragTicksSnapsStepAndFlushesLifecycle() {

        var emitted: [(String, [String: String])] = []
        let controller = SimulatorSliderController(
            key: "dimOpacity",
            actionID: "mhsf.tag.r1.f5",
            value: 0.35,
            minVal: 0.0,
            maxVal: 1.0,
            step: 0.05,
            onAction: { id, params in emitted.append((id, params)) }
        )

        // Continuous drag across many raw ticks produces ZERO actions mid-drag and ONE snapped final action.
        controller.editingChanged(true)
        for tick in [0.37, 0.44, 0.51, 0.62, 0.74] {

            controller.updateDraft(tick)

        }
        #expect(emitted.isEmpty)
        #expect(abs(controller.draftValue - 0.75) < 1e-9)

        controller.editingChanged(false)
        #expect(emitted.count == 1)
        #expect(emitted[0].0 == "mhsf.tag.r1.f5")
        #expect(emitted[0].1["key"] == "dimOpacity")
        #expect(abs((Double(emitted[0].1["value"] ?? "") ?? -1) - 0.75) < 1e-9)

        // Dragging away and returning to committed value emits zero writes.
        controller.editingChanged(true)
        controller.updateDraft(0.20)
        controller.updateDraft(0.75)
        controller.editingChanged(false)
        #expect(emitted.count == 1)

        // Discrete non-drag adjustment (e.g. keyboard/accessibility) emits immediately.
        controller.updateDraft(0.50)
        #expect(emitted.count == 2)
        #expect(abs((Double(emitted[1].1["value"] ?? "") ?? -1) - 0.50) < 1e-9)

        // A refresh in the same action epoch preserves the thumb. A new epoch retires pending input.
        controller.syncExternal(
            key: "dimOpacity",
            actionID: "mhsf.tag.r2.f5",
            value: 0.25,
            minVal: 0.0,
            maxVal: 1.0,
            step: 0.05,
            onAction: { id, params in emitted.append((id, params)) }
        )
        #expect(abs(controller.draftValue - 0.25) < 1e-9)

        controller.editingChanged(true)
        controller.updateDraft(0.45)
        controller.syncExternal(
            key: "dimOpacity", actionID: "mhsf.tag.r3.f5", value: 0.25,
            minVal: 0.0, maxVal: 1.0, step: 0.05, onAction: { id, params in emitted.append((id, params)) }
        )
        controller.flushOnDisappear()
        #expect(!controller.isEditing)
        #expect(emitted.count == 2)
        #expect(abs(controller.draftValue - 0.25) < 1e-9)
        controller.editingChanged(true)
        controller.updateDraft(0.80)
        controller.syncExternal(
            key: "dimOpacity",
            actionID: "mhsf.tag.r3.f5",
            value: 0.25,
            minVal: 0.0,
            maxVal: 1.0,
            step: 0.05,
            onAction: { id, params in emitted.append((id, params)) }
        )
        #expect(abs(controller.draftValue - 0.80) < 1e-9)

        // Disappearing mid-drag flushes the pending final value once within its original action epoch.
        controller.flushOnDisappear()
        controller.flushOnDisappear()
        #expect(emitted.count == 3)
        #expect(emitted[2].0 == "mhsf.tag.r3.f5")
        #expect(abs((Double(emitted[2].1["value"] ?? "") ?? -1) - 0.80) < 1e-9)

        // Switching bound key discards any in-flight drag without cross-writing onto the new key.
        controller.editingChanged(true)
        controller.updateDraft(0.95)
        controller.syncExternal(
            key: "otherSlider",
            actionID: "mhsf.tag.r4.f9",
            value: 0.10,
            minVal: 0.0,
            maxVal: 1.0,
            step: 0.10,
            onAction: { id, params in emitted.append((id, params)) }
        )
        controller.flushOnDisappear()
        #expect(emitted.count == 3)
        #expect(abs(controller.draftValue - 0.10) < 1e-9)

    }

    @Test("Simulator color picker coalesces continuous drags, flushes final color on disappear, and cancels on key swap")
    @MainActor
    func simulatorColorPickerCoalescesDragsAndPreservesLifecycleSafety() async throws {

        var emitted: [(String, [String: String])] = []
        let controller = SimulatorColorPickerController(
            key: "accentColor",
            actionID: "mhsf.tag.r1.f6",
            hexValue: "#0A84FF",
            debounceNanoseconds: 35_000_000,
            onAction: { id, params in
                #expect(!Task.isCancelled, "A receiving action may check for cancellation before persisting.")
                emitted.append((id, params))
            }
        )
        #expect(controller.supportsOpacity == false)

        // Rapid continuous color-wheel ticks update local draft immediately without per-tick commits.
        let start = ContinuousClock.now
        for hex in ["#112233", "#223344", "#334455", "#445566", "#FF2D55"] {

            controller.selectHex(hex)

        }
        #expect(controller.draftHex == "#FF2D55")
        #expect(emitted.isEmpty)

        // Parallel AppKit tests can occupy the main actor longer than a wall-clock polling deadline.
        let delivery = try #require(controller.pendingCommit)
        await delivery.value
        #expect(start.duration(to: .now) >= .milliseconds(35))
        #expect(!delivery.isCancelled)
        #expect(controller.pendingCommit == nil)
        #expect(emitted.count == 1)
        let firstEvent = try #require(emitted.first)
        #expect(firstEvent.0 == "mhsf.tag.r1.f6")
        #expect(firstEvent.1 == ["key": "accentColor", "value": "#FF2D55"])

        // Dragging away and returning to committed hex cancels pending write -> zero emissions.
        controller.selectHex("#00AA00")
        let returned = try #require(controller.pendingCommit)
        controller.selectHex("#FF2D55")
        await returned.value
        #expect(returned.isCancelled)
        #expect(emitted.count == 1)

        // Disappearing while debounce is pending flushes final color ONCE and cancels background task.
        controller.selectHex("#AA11CC")
        let disappearing = try #require(controller.pendingCommit)
        controller.handleDisappear()
        #expect(emitted.count == 2)
        let secondEvent = try #require(emitted.last)
        #expect(secondEvent.1 == ["key": "accentColor", "value": "#AA11CC"])
        await disappearing.value
        #expect(disappearing.isCancelled)
        #expect(emitted.count == 2)

        // Switching key cancels pending debounce task without writing old color to new key.
        controller.selectHex("#123456")
        let replaced = try #require(controller.pendingCommit)
        controller.syncExternal(
            key: "overlayTint",
            actionID: "mhsf.tag.r2.f7",
            hexValue: "#10203080",
            onAction: { id, params in emitted.append((id, params)) }
        )
        #expect(controller.supportsOpacity == true)
        #expect(controller.draftHex == "#10203080")
        await replaced.value
        #expect(replaced.isCancelled)
        #expect(emitted.count == 2)

    }

    @Test("Simulator slider, color, and disclosure integrate cleanly with file-backed SettingsForm with single write per gesture")
    @MainActor
    func simulatorControlsIntegrateEndToEndWithFileBackedSettingsForm() async throws {

        struct AppearancePrefs: Sendable, Equatable {

            var opacity: Double          = 0.35
            var accent: SettingsColor    = SettingsColor(red: 0x0A, green: 0x84, blue: 0xFF)
            var debugMode: Bool          = false

        }

        let schema = try SettingsFormSchema<AppearancePrefs>(
            surfaceID: "appearance.prefs",
            title: "Appearance",
            defaults: AppearancePrefs()
        ) {
            SettingsSection(id: "visual", title: "Visual") {
                SettingsField.slider(key: "opacity", title: "Opacity", binding: \.opacity, in: 0.0...1.0, step: 0.05)
                SettingsField.color(key: "accent", title: "Accent", binding: \.accent)
            }
            SettingsSection(id: "advanced", title: "Advanced", isCollapsible: true, initiallyExpanded: false) {
                SettingsField.toggle(key: "debugMode", title: "Debug Mode", binding: \.debugMode)
            }
        }

        let dir = FileManager.default.temporaryDirectory.appending(path: "machoo-sim-e2e-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try FilePluginStorage(pluginID: "dev.machoo.test.sim-e2e", directory: dir)
        let form  = try SettingsForm(schema: schema, storage: store)
        let tree  = try form.renderNode()

        // Locate emitted slider & color action IDs from the real SettingsForm AST.
        var sliderActionID: String?
        var colorActionID: String?
        func inspect(_ node: MacHooViewNode) {
            switch node {
            case .vstack(_, _, let c), .hstack(_, _, let c), .zstack(_, let c), .grid(_, _, let c):
                c.forEach(inspect)
            case .glassCard(_, _, _, let child), .keyed(_, let child), .disclosure(_, _, _, _, _, let child),
                 .padded(_, _, _, _, let child), .scroll(_, _, let child), .animated(_, let child),
                 .styled(_, _, _, _, _, _, _, _, _, _, let child), .contextMenu(_, let child):
                inspect(child)
            case .slider(let key, _, _, _, _, _, let actionID) where key == "opacity":
                sliderActionID = actionID
            case .colorPicker(let key, _, _, let actionID) where key == "accent":
                colorActionID = actionID
            default:
                break
            }
        }
        inspect(tree)

        let resolvedSliderID = try #require(sliderActionID)
        let resolvedColorID  = try #require(colorActionID)

        let dispatch: (String, [String: String]) -> Void = { actionID, params in
            var fullParams = params
            fullParams["surfaceID"] = schema.surfaceID
            let action = PluginAction(
                pluginID: form.pluginID,
                actionID: actionID,
                activityID: schema.surfaceID,
                parameters: fullParams
            )
            _ = form.apply(action)
        }

        // 10 slider drag ticks -> exactly ONE FilePluginStorage commit (revision 0 -> 1).
        let slider = SimulatorSliderController(
            key: "opacity",
            actionID: resolvedSliderID,
            value: 0.35,
            minVal: 0.0,
            maxVal: 1.0,
            step: 0.05,
            onAction: dispatch
        )
        slider.editingChanged(true)
        for step in 1...10 {

            slider.updateDraft(0.35 + Double(step) * 0.05)

        }
        #expect(try store.verifyIntegrity().revision == 0)
        slider.editingChanged(false)
        #expect(try store.verifyIntegrity().revision == 1)
        #expect(abs(form.values.opacity - 0.85) < 1e-9)

        // 8 color-wheel ticks -> exactly ONE FilePluginStorage commit (revision 1 -> 2).
        let colorPicker = SimulatorColorPickerController(
            key: "accent",
            actionID: resolvedColorID,
            hexValue: "#0A84FF",
            debounceNanoseconds: 25_000_000,
            onAction: dispatch
        )
        for hex in ["#101010", "#202020", "#303030", "#404040", "#505050", "#606060", "#707070", "#34C759"] {

            colorPicker.selectHex(hex)

        }
        #expect(try store.verifyIntegrity().revision == 1)
        let delivery = try #require(colorPicker.pendingCommit)
        await delivery.value
        #expect(!delivery.isCancelled)
        #expect(colorPicker.pendingCommit == nil)
        #expect(try store.verifyIntegrity().revision == 2)
        #expect(form.values.accent.hexString == "#34C759")

        // A reset invalidates both controls, including drafts that have yet to cross the socket.
        inspect(try form.renderNode())
        let activeSliderID = try #require(sliderActionID)
        let activeColorID = try #require(colorActionID)
        slider.syncExternal(
            key: "opacity", actionID: activeSliderID, value: form.values.opacity,
            minVal: 0, maxVal: 1, step: 0.05, onAction: dispatch
        )
        slider.editingChanged(true)
        slider.updateDraft(0.65)
        colorPicker.selectHex("#112233")
        _ = try form.reset()
        let resetRevision = try store.verifyIntegrity().revision
        let resetValues = form.values
        inspect(try form.renderNode())
        let resetSliderID = try #require(sliderActionID)
        let resetColorID = try #require(colorActionID)
        #expect(resetSliderID != activeSliderID)
        #expect(resetColorID != activeColorID)
        slider.syncExternal(
            key: "opacity", actionID: resetSliderID, value: resetValues.opacity,
            minVal: 0, maxVal: 1, step: 0.05, onAction: dispatch
        )
        colorPicker.syncExternal(
            key: "accent", actionID: resetColorID, hexValue: resetValues.accent.hexString, onAction: dispatch
        )
        slider.flushOnDisappear()
        colorPicker.handleDisappear()
        #expect(form.values.opacity == resetValues.opacity)
        #expect(form.values.accent == resetValues.accent)
        #expect(try store.verifyIntegrity().revision == resetRevision)

        // AppKit supplies the backing scale and pixel format for the native color well and slider.
        // A detached hosting view and a fixed 1x buffer do not describe the same drawing destination.
        _ = NSApplication.shared
        let bounds = NSRect(x: 0, y: 0, width: 340, height: 280)
        let window = NSWindow(contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer {

            window.contentView = nil
            window.close()

        }
        let host = NSHostingView(
            rootView: MacHooNodeRendererView(
                node: try form.renderNode(),
                pluginID: form.pluginID,
                onAction: dispatch
            )
            .frame(width: 340, height: 280)
        )
        window.contentView = host
        host.frame = bounds
        host.layoutSubtreeIfNeeded()
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        let image = try #require(rep.cgImage)
        let pixels = host.convertToBacking(bounds)
        #expect(image.width == Int(pixels.width))
        #expect(image.height == Int(pixels.height))
        #expect(!window.isVisible)

    }

}
