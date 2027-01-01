import AppKit
import FocusPulseExtension
import Foundation
import MacHooSDK
import MacHooSDKTesting
import QuartzCore
import SwiftUI
import Testing

/// Verifies measurement honesty and negative controls across state restoration, per-signal push
/// delivery, cadence-pill interruption evaluation, and direct-reference Core Animation teardown.
@Suite("FocusPulse Verification & Negative Controls")
@MainActor
struct FocusPulseVerificationTests {

    private static func ensureAppKitInitialized() {

        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)

    }

    // MARK: - Finding #5: Session Restoration vs. Settings-Only Negative Control

    @Test("Distinguishes settings-only recovery from full session snapshot restoration")
    func distinguishesMissingSessionSnapshotFromValidRestoration() async throws {

        let harness  = PluginTestHarness()
        let plugin   = FocusPulsePlugin()
        let manifest = try await harness.load(plugin)

        // Cold start: neither settings nor session snapshot existed prior to activation.
        #expect(!plugin.state.didRestoreSettings)
        #expect(!plugin.state.didRestoreSessionSnapshot)
        #expect(plugin.state.pulseCount == 0)

        let savedSettings = FocusPulseSettings(
            sessionLabel: "Deep Work",
            targetMinutes: 40,
            cooldownMinutes: 5,
            cadence: .deep,
            autoPauseOnLowPower: true,
            hapticsEnabled: true,
            accentHex: "#30D158"
        )
        if case .failure(let error) = plugin.applySettingsDraft(savedSettings) {

            Issue.record("Expected valid draft to save, got: \(error.localizedDescription)")

        }

        try await harness.send(actionID: "pulse", to: manifest.id)
        try await harness.send(actionID: "pulse", to: manifest.id)
        try await harness.send(actionID: "pulse", to: manifest.id)
        #expect(plugin.state.pulseCount == 3)

        // Disable writes `runtimeSnapshot` cleanly.
        try await harness.registry.disable(pluginID: manifest.id)

        // Valid warm restart restores both settings and session snapshot.
        try await harness.registry.enable(pluginID: manifest.id)
        #expect(plugin.state.didRestoreSettings)
        #expect(plugin.state.didRestoreSessionSnapshot)
        #expect(plugin.state.pulseCount == 3)
        #expect(plugin.state.selectedCadence == .deep)

        // Negative control: remove ONLY `runtimeSnapshot` while leaving every stored preference key intact.
        try await harness.registry.disable(pluginID: manifest.id)
        let storage = try #require(harness.registry.storage(for: manifest.id))
        storage.removeValue(forKey: FocusPulseSettings.StorageKey.runtimeSnapshot)

        let freshInstance = FocusPulsePlugin()
        try await harness.registry.enable(pluginID: manifest.id)
        #expect(plugin.state.didRestoreSettings)
        #expect(!plugin.state.didRestoreSessionSnapshot)
        #expect(plugin.state.pulseCount == 0)
        #expect(plugin.state.settings.sessionLabel == "Deep Work")

        // Also confirm on a brand-new plugin instance reading the exact same stripped storage.
        try await harness.registry.disable(pluginID: manifest.id)
        storage.removeValue(forKey: FocusPulseSettings.StorageKey.runtimeSnapshot)
        _ = try await harness.registry.hotSwap(pluginID: manifest.id, with: freshInstance)
        try await harness.registry.disable(pluginID: manifest.id)
        storage.removeValue(forKey: FocusPulseSettings.StorageKey.runtimeSnapshot)
        try await harness.registry.enable(pluginID: manifest.id)

        #expect(freshInstance.state.didRestoreSettings)
        #expect(!freshInstance.state.didRestoreSessionSnapshot)
        #expect(freshInstance.state.pulseCount == 0)
        #expect(freshInstance.state.phase == .ready)

        await harness.tearDown()

    }

    // MARK: - Finding #6: Per-Signal Observed Delivery Counters & Dropped-Callback Negative Control

    @Test("Measures per-signal push updates, verifies post-teardown silence per signal, and detects dropped callbacks")
    func measuresPerSignalDeliveriesAndDetectsDroppedCallbacks() async throws {

        let harness = PluginTestHarness()
        harness.capabilities.simulateFocus(FocusStateSnapshot(isActive: true, name: "Work", symbolName: "laptopcomputer"))
        harness.capabilities.simulateActiveApp(ActiveAppSnapshot(bundleID: "com.apple.dt.Xcode", localizedName: "Xcode"))
        harness.capabilities.simulateBattery(SystemBatterySnapshot(percentage: 86, isCharging: true, isLowPowerMode: false))
        harness.capabilities.simulateDisplaySleep(false)

        let plugin   = FocusPulsePlugin()
        let manifest = try await harness.load(plugin)

        #expect(plugin.state.telemetry.focusUpdateCount == 0)
        #expect(plugin.state.telemetry.activeAppUpdateCount == 0)
        #expect(plugin.state.telemetry.batteryUpdateCount == 0)
        #expect(plugin.state.telemetry.displaySleepUpdateCount == 0)

        // Push one event per signal and verify exact per-signal counter and observed payload.
        harness.capabilities.simulateFocus(FocusStateSnapshot(isActive: true, name: "Writing", symbolName: "pencil.line"))
        #expect(plugin.state.telemetry.focusUpdateCount == 1)
        #expect(plugin.state.telemetry.focusName == "Writing")
        #expect(plugin.state.telemetry.activeAppUpdateCount == 0)

        harness.capabilities.simulateActiveApp(ActiveAppSnapshot(bundleID: "com.apple.Terminal", localizedName: "Terminal"))
        #expect(plugin.state.telemetry.activeAppUpdateCount == 1)
        #expect(plugin.state.telemetry.activeAppName == "Terminal")

        harness.capabilities.simulateBattery(SystemBatterySnapshot(percentage: 74, isCharging: false, isLowPowerMode: false))
        #expect(plugin.state.telemetry.batteryUpdateCount == 1)
        #expect(plugin.state.telemetry.batteryPercentage == 74)

        harness.capabilities.simulateDisplaySleep(true)
        #expect(plugin.state.telemetry.displaySleepUpdateCount == 1)
        #expect(plugin.state.telemetry.isDisplayAsleep)

        harness.capabilities.simulateDisplaySleep(false)
        #expect(plugin.state.telemetry.displaySleepUpdateCount == 2)
        #expect(!plugin.state.telemetry.isDisplayAsleep)

        // Teardown must drop listener counts and produce zero post-teardown deliveries per signal.
        try await harness.registry.disable(pluginID: manifest.id)
        let preTeardownFocus   = plugin.state.telemetry.focusUpdateCount
        let preTeardownApp     = plugin.state.telemetry.activeAppUpdateCount
        let preTeardownBattery = plugin.state.telemetry.batteryUpdateCount
        let preTeardownSleep   = plugin.state.telemetry.displaySleepUpdateCount

        harness.capabilities.simulateFocus(FocusStateSnapshot(isActive: false, name: nil))
        harness.capabilities.simulateActiveApp(ActiveAppSnapshot(bundleID: "com.apple.Safari", localizedName: "Safari"))
        harness.capabilities.simulateBattery(SystemBatterySnapshot(percentage: 30, isCharging: false, isLowPowerMode: true))
        harness.capabilities.simulateDisplaySleep(true)

        #expect(plugin.state.telemetry.focusUpdateCount - preTeardownFocus == 0)
        #expect(plugin.state.telemetry.activeAppUpdateCount - preTeardownApp == 0)
        #expect(plugin.state.telemetry.batteryUpdateCount - preTeardownBattery == 0)
        #expect(plugin.state.telemetry.displaySleepUpdateCount - preTeardownSleep == 0)

        // Negative control: a connected callback that ignores updates still shows listenerCount == 1
        // while observed telemetry and counter remain untouched, proving listener count alone is insufficient.
        let ignoredState = FocusPulseState()
        let noOpSub = harness.capabilities.backing.onFocusChanged.connect { _ in
            // Intentionally drop the incoming payload.
        }
        #expect(harness.capabilities.backing.onFocusChanged.listenerCount == 1)
        harness.capabilities.simulateFocus(FocusStateSnapshot(isActive: true, name: "Dropped", symbolName: "nosign"))
        #expect(ignoredState.telemetry.focusUpdateCount == 0)
        #expect(ignoredState.telemetry.focusName != "Dropped")
        noOpSub.disconnect()
        #expect(harness.capabilities.backing.onFocusChanged.listenerCount == 0)

        await harness.tearDown()

    }

    // MARK: - Finding #7: Pill-Specific Interruption Verdict Negative Controls

    @Test("Pill interruption evaluator rejects unrelated layer retargets and stale model starts, accepts genuine pill retarget")
    func evaluatesPillInterruptionStrictly() {

        // Negative control 1: unrelated ring/meter retargets must NOT satisfy the cadence pill verdict.
        let unrelatedEvents = [
            FocusPulseAnimationEvent(
                layerName: "ring.progress",
                animationKey: FocusPulseAnimationKey.ringStrokeEnd,
                keyPath: "strokeEnd",
                animationClass: "CASpringAnimation",
                fromValue: 0.42,
                toValue: 0.78,
                retargetedFromPresentation: true,
                preferredMaxFPS: 120,
                reducedMotion: false
            ),
            FocusPulseAnimationEvent(
                layerName: "meter.fill",
                animationKey: FocusPulseAnimationKey.meterFillScaleX,
                keyPath: "transform.scale.x",
                animationClass: "CASpringAnimation",
                fromValue: 0.55,
                toValue: 0.80,
                retargetedFromPresentation: true,
                preferredMaxFPS: 120,
                reducedMotion: false
            )
        ]
        let unrelatedVerdict = FocusPulseMotionEvaluator.evaluatePillInterruption(
            newEvents: unrelatedEvents,
            preInterruptPresentationX: 182.0,
            oldModelTargetX: 300.0,
            requestedDestinationX: 60.0
        )
        #expect(!unrelatedVerdict.passed)

        // Negative control 2: replacement pill spring starting from old model position (300.0) must fail.
        let staleModelEvent = [
            FocusPulseAnimationEvent(
                layerName: "cadence.pill",
                animationKey: FocusPulseAnimationKey.cadencePillPositionX,
                keyPath: "position.x",
                animationClass: "CASpringAnimation",
                fromValue: 300.0,
                toValue: 60.0,
                retargetedFromPresentation: true,
                preferredMaxFPS: 120,
                reducedMotion: false
            )
        ]
        let staleModelVerdict = FocusPulseMotionEvaluator.evaluatePillInterruption(
            newEvents: staleModelEvent,
            preInterruptPresentationX: 182.0,
            oldModelTargetX: 300.0,
            requestedDestinationX: 60.0
        )
        #expect(!staleModelVerdict.passed)

        // Negative control 3: replacement pill spring targeting wrong destination must fail.
        let wrongDestEvent = [
            FocusPulseAnimationEvent(
                layerName: "cadence.pill",
                animationKey: FocusPulseAnimationKey.cadencePillPositionX,
                keyPath: "position.x",
                animationClass: "CASpringAnimation",
                fromValue: 186.0,
                toValue: 180.0,
                retargetedFromPresentation: true,
                preferredMaxFPS: 120,
                reducedMotion: false
            )
        ]
        let wrongDestVerdict = FocusPulseMotionEvaluator.evaluatePillInterruption(
            newEvents: wrongDestEvent,
            preInterruptPresentationX: 182.0,
            oldModelTargetX: 300.0,
            requestedDestinationX: 60.0
        )
        #expect(!wrongDestVerdict.passed)

        // Positive control: cadence.pill CASpringAnimation starting near live presentation toward destination passes
        // when both the event log and actual attached live CALayer CASpringAnimation match.
        let validEvent = [
            FocusPulseAnimationEvent(
                layerName: "cadence.pill",
                animationKey: FocusPulseAnimationKey.cadencePillPositionX,
                keyPath: "position.x",
                animationClass: "CASpringAnimation",
                fromValue: 186.0,
                toValue: 60.0,
                retargetedFromPresentation: true,
                preferredMaxFPS: 120,
                reducedMotion: false
            )
        ]
        let matchingAttached = FocusPulseLayerSnapshot(
            layerName: "cadence.pill",
            keyPath: "position.x",
            modelValue: 60.0,
            presentationValue: 186.0,
            activeAnimationKeys: [FocusPulseAnimationKey.cadencePillPositionX],
            activePreferredMaxFPS: 120,
            activeAnimationClass: "CASpringAnimation",
            activeAnimationFromValue: 186.0,
            activeAnimationToValue: 60.0
        )
        let validVerdict = FocusPulseMotionEvaluator.evaluatePillInterruption(
            newEvents: validEvent,
            preInterruptPresentationX: 182.0,
            oldModelTargetX: 300.0,
            requestedDestinationX: 60.0,
            attachedPillSnapshot: matchingAttached
        )
        #expect(validVerdict.passed)
        #expect(validVerdict.failureReason == nil)
        #expect(validVerdict.attachedAnimationClass == "CASpringAnimation")
        #expect(validVerdict.attachedFromX == 186.0)
        #expect(validVerdict.attachedToX == 60.0)

        // Negative control 4: late pre-interrupt presentation sample near old model / overshoot (e.g. 300.3) must fail.
        let lateSampleVerdict = FocusPulseMotionEvaluator.evaluatePillInterruption(
            newEvents: validEvent,
            preInterruptPresentationX: 300.3,
            oldModelTargetX: 300.0,
            requestedDestinationX: 60.0,
            attachedPillSnapshot: matchingAttached
        )
        #expect(!lateSampleVerdict.passed)

        // Negative control 5: actual attached animation starting from stale model must fail even if event log claims retarget.
        let staleAttached = FocusPulseLayerSnapshot(
            layerName: "cadence.pill",
            keyPath: "position.x",
            modelValue: 60.0,
            presentationValue: 299.0,
            activeAnimationKeys: [FocusPulseAnimationKey.cadencePillPositionX],
            activePreferredMaxFPS: 120,
            activeAnimationClass: "CASpringAnimation",
            activeAnimationFromValue: 300.0,
            activeAnimationToValue: 60.0
        )
        let staleAttachedVerdict = FocusPulseMotionEvaluator.evaluatePillInterruption(
            newEvents: validEvent,
            preInterruptPresentationX: 182.0,
            oldModelTargetX: 300.0,
            requestedDestinationX: 60.0,
            attachedPillSnapshot: staleAttached
        )
        #expect(!staleAttachedVerdict.passed)

    }

    @Test("Detects per-field restoration mismatches across all 10 runtime and settings fields including settingsCadence, autoPauseOnLowPower, and hapticsEnabled")
    func detectsPerFieldRestorationMismatches() {

        let baseline = FocusPulseRestorationSnapshot(
            pulseCount: 5,
            phase: FocusPulsePhase.pulsing.rawValue,
            cadence: FocusCadence.deep.rawValue,
            sessionLabel: "Sprint Block",
            targetMinutes: 35,
            cooldownMinutes: 5,
            settingsCadence: FocusCadence.steady.rawValue,
            autoPauseOnLowPower: true,
            hapticsEnabled: true,
            accentHex: "#34C759"
        )
        #expect(baseline.mismatchingFields(against: baseline).isEmpty)

        let cases: [(String, FocusPulseRestorationSnapshot)] = [
            ("pulseCount", FocusPulseRestorationSnapshot(pulseCount: 4, phase: baseline.phase, cadence: baseline.cadence, sessionLabel: baseline.sessionLabel, targetMinutes: baseline.targetMinutes, cooldownMinutes: baseline.cooldownMinutes, settingsCadence: baseline.settingsCadence, autoPauseOnLowPower: baseline.autoPauseOnLowPower, hapticsEnabled: baseline.hapticsEnabled, accentHex: baseline.accentHex)),
            ("phase", FocusPulseRestorationSnapshot(pulseCount: baseline.pulseCount, phase: FocusPulsePhase.paused.rawValue, cadence: baseline.cadence, sessionLabel: baseline.sessionLabel, targetMinutes: baseline.targetMinutes, cooldownMinutes: baseline.cooldownMinutes, settingsCadence: baseline.settingsCadence, autoPauseOnLowPower: baseline.autoPauseOnLowPower, hapticsEnabled: baseline.hapticsEnabled, accentHex: baseline.accentHex)),
            ("cadence", FocusPulseRestorationSnapshot(pulseCount: baseline.pulseCount, phase: baseline.phase, cadence: FocusCadence.calm.rawValue, sessionLabel: baseline.sessionLabel, targetMinutes: baseline.targetMinutes, cooldownMinutes: baseline.cooldownMinutes, settingsCadence: baseline.settingsCadence, autoPauseOnLowPower: baseline.autoPauseOnLowPower, hapticsEnabled: baseline.hapticsEnabled, accentHex: baseline.accentHex)),
            ("sessionLabel", FocusPulseRestorationSnapshot(pulseCount: baseline.pulseCount, phase: baseline.phase, cadence: baseline.cadence, sessionLabel: "Other", targetMinutes: baseline.targetMinutes, cooldownMinutes: baseline.cooldownMinutes, settingsCadence: baseline.settingsCadence, autoPauseOnLowPower: baseline.autoPauseOnLowPower, hapticsEnabled: baseline.hapticsEnabled, accentHex: baseline.accentHex)),
            ("targetMinutes", FocusPulseRestorationSnapshot(pulseCount: baseline.pulseCount, phase: baseline.phase, cadence: baseline.cadence, sessionLabel: baseline.sessionLabel, targetMinutes: 45, cooldownMinutes: baseline.cooldownMinutes, settingsCadence: baseline.settingsCadence, autoPauseOnLowPower: baseline.autoPauseOnLowPower, hapticsEnabled: baseline.hapticsEnabled, accentHex: baseline.accentHex)),
            ("cooldownMinutes", FocusPulseRestorationSnapshot(pulseCount: baseline.pulseCount, phase: baseline.phase, cadence: baseline.cadence, sessionLabel: baseline.sessionLabel, targetMinutes: baseline.targetMinutes, cooldownMinutes: 10, settingsCadence: baseline.settingsCadence, autoPauseOnLowPower: baseline.autoPauseOnLowPower, hapticsEnabled: baseline.hapticsEnabled, accentHex: baseline.accentHex)),
            ("settingsCadence", FocusPulseRestorationSnapshot(pulseCount: baseline.pulseCount, phase: baseline.phase, cadence: baseline.cadence, sessionLabel: baseline.sessionLabel, targetMinutes: baseline.targetMinutes, cooldownMinutes: baseline.cooldownMinutes, settingsCadence: FocusCadence.calm.rawValue, autoPauseOnLowPower: baseline.autoPauseOnLowPower, hapticsEnabled: baseline.hapticsEnabled, accentHex: baseline.accentHex)),
            ("autoPauseOnLowPower", FocusPulseRestorationSnapshot(pulseCount: baseline.pulseCount, phase: baseline.phase, cadence: baseline.cadence, sessionLabel: baseline.sessionLabel, targetMinutes: baseline.targetMinutes, cooldownMinutes: baseline.cooldownMinutes, settingsCadence: baseline.settingsCadence, autoPauseOnLowPower: false, hapticsEnabled: baseline.hapticsEnabled, accentHex: baseline.accentHex)),
            ("hapticsEnabled", FocusPulseRestorationSnapshot(pulseCount: baseline.pulseCount, phase: baseline.phase, cadence: baseline.cadence, sessionLabel: baseline.sessionLabel, targetMinutes: baseline.targetMinutes, cooldownMinutes: baseline.cooldownMinutes, settingsCadence: baseline.settingsCadence, autoPauseOnLowPower: baseline.autoPauseOnLowPower, hapticsEnabled: false, accentHex: baseline.accentHex)),
            ("accentHex", FocusPulseRestorationSnapshot(pulseCount: baseline.pulseCount, phase: baseline.phase, cadence: baseline.cadence, sessionLabel: baseline.sessionLabel, targetMinutes: baseline.targetMinutes, cooldownMinutes: baseline.cooldownMinutes, settingsCadence: baseline.settingsCadence, autoPauseOnLowPower: baseline.autoPauseOnLowPower, hapticsEnabled: baseline.hapticsEnabled, accentHex: "#0A84FF"))
        ]

        for (expectedField, mutated) in cases {

            #expect(mutated != baseline)
            #expect(mutated.mismatchingFields(against: baseline) == [expectedField])

        }

    }

    // MARK: - Finding #8: Mounted Plugin Deactivation vs. Direct-Reference Window Detach

    @Test("Clears active CA keys on plugin deactivation while views stay mounted, and on detach via direct strong host references")
    func clearsAnimationsOnMountedDeactivationAndDirectDetach() async throws {

        Self.ensureAppKitInitialized()

        let harness  = PluginTestHarness()
        let plugin   = FocusPulsePlugin()
        let manifest = try await harness.load(plugin)

        let pinnedExpandedView = try #require(
            harness.registry.activity(pluginID: manifest.id, id: FocusPulsePlugin.activityID)?.expanded?.makeView()
        )

        let size    = CGSize(width: 420, height: 214)
        let hosting = NSHostingView(
            rootView: pinnedExpandedView
                .frame(width: size.width, height: size.height)
                .environment(
                    \.macHooEnvironment,
                    HostEnvironmentInfo(
                        surfaceKind: .dynamicIsland,
                        cameraCutout: .standardPill,
                        prefersReducedMotion: false,
                        appearance: .dark,
                        isLowPowerMode: false
                    )
                )
        )
        hosting.frame      = NSRect(origin: .zero, size: size)
        hosting.wantsLayer = true

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView          = hosting
        window.layoutIfNeeded()
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(40))
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()

        // 1. Trigger animations and verify plugin deactivation clears them WHILE views stay mounted.
        try await harness.send(actionID: "setCadence", to: manifest.id, parameters: ["cadence": FocusCadence.deep.rawValue])
        try await harness.send(actionID: "pulse", to: manifest.id)
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(20))
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()

        let retainedHosts = plugin.state.motionInspector.mountedHosts()
        #expect(retainedHosts.count == 3)
        let activeBeforeDeactivate = retainedHosts
            .flatMap { $0.captureLayerSnapshots() }
            .reduce(0) { $0 + $1.activeAnimationKeys.count }
        #expect(activeBeforeDeactivate >= 3)

        try await harness.registry.disable(pluginID: manifest.id)
        CATransaction.flush()

        // Views must still be mounted in the window and registered, yet hold zero active CA keys.
        #expect(hosting.window === window)
        #expect(plugin.state.motionInspector.mountedHosts().count == 3)
        let activeAfterMountedDeactivate = retainedHosts
            .flatMap { $0.captureLayerSnapshots() }
            .reduce(0) { $0 + $1.activeAnimationKeys.count }
        #expect(activeAfterMountedDeactivate == 0)

        // 2. Re-enable, animate again, detach window, and inspect the retained strong references directly.
        try await harness.registry.enable(pluginID: manifest.id)
        try await harness.send(actionID: "setCadence", to: manifest.id, parameters: ["cadence": FocusCadence.calm.rawValue])
        try await harness.send(actionID: "pulse", to: manifest.id)
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(20))
        hosting.layoutSubtreeIfNeeded()
        CATransaction.flush()

        let activeBeforeDetach = retainedHosts
            .flatMap { $0.captureLayerSnapshots() }
            .reduce(0) { $0 + $1.activeAnimationKeys.count }
        #expect(activeBeforeDetach >= 3)

        window.contentView = nil
        window.close()
        CATransaction.flush()

        // Inspector registry is now empty because detach unregistered each host — query strong refs directly.
        #expect(plugin.state.motionInspector.mountedHosts().isEmpty)
        let activeAfterDetachDirect = retainedHosts
            .flatMap { $0.captureLayerSnapshots() }
            .reduce(0) { $0 + $1.activeAnimationKeys.count }
        #expect(activeAfterDetachDirect == 0)

        await harness.tearDown()

    }

}
