import FocusPulseExtension
import Foundation
import MacHooSDK
import MacHooSDKTesting
import SwiftUI
import Testing

/// Verifies `FocusPulsePlugin` lifecycle, initial snapshot ingestion, push updates, action feedback,
/// camera-cutout compliance, and deterministic subscription cancellation on teardown.
@Suite("FocusPulse Extension")
@MainActor
struct FocusPulseTests {

    @Test("Activates with initial snapshot, receives live pushes, and cancels every subscription on teardown")
    func lifecycleSnapshotAndCancellation() async throws {

        let capabilities = MockHostCapabilities()
        capabilities.simulateFocus(FocusStateSnapshot(isActive: true, name: "Work", symbolName: "laptopcomputer"))
        capabilities.simulateActiveApp(ActiveAppSnapshot(bundleID: "com.apple.dt.Xcode", localizedName: "Xcode"))
        capabilities.simulateBattery(SystemBatterySnapshot(percentage: 88, isCharging: true, isLowPowerMode: false))

        let harness = PluginTestHarness(
            environment: HostEnvironmentInfo(
                surfaceKind: .dynamicIsland,
                cameraCutout: .standardPill
            ),
            capabilities: capabilities
        )
        let plugin = FocusPulsePlugin()

        let manifest = try await harness.load(plugin)
        #expect(manifest.id == FocusPulsePlugin.pluginID)
        #expect(plugin.state.telemetry.hasInitialSnapshot)
        #expect(plugin.state.telemetry.focusActive)
        #expect(plugin.state.telemetry.focusName == "Work")
        #expect(plugin.state.telemetry.activeAppName == "Xcode")
        #expect(plugin.state.telemetry.batteryPercentage == 88)
        #expect(plugin.state.activeSubscriptionCount == 4)

        #expect(capabilities.backing.onFocusChanged.listenerCount == 1)
        #expect(capabilities.backing.onActiveAppChanged.listenerCount == 1)
        #expect(capabilities.backing.onBatteryChanged.listenerCount == 1)
        #expect(capabilities.backing.onDisplaySleepChanged.listenerCount == 1)

        // Live push updates arrive immediately via MacHooSignal with zero polling timers.
        capabilities.simulateFocus(FocusStateSnapshot(isActive: true, name: "Writing", symbolName: "pencil"))
        capabilities.simulateActiveApp(ActiveAppSnapshot(bundleID: "com.apple.Terminal", localizedName: "Terminal"))
        #expect(plugin.state.telemetry.focusName == "Writing")
        #expect(plugin.state.telemetry.activeAppName == "Terminal")
        #expect(plugin.state.telemetry.receivedUpdateCount == 2)

        // Interactive actions update shared state, record feedback, dispatch outbound events, and play haptics.
        try await harness.send(actionID: "setCadence", to: manifest.id, parameters: ["cadence": FocusCadence.deep.rawValue])
        #expect(plugin.state.selectedCadence == .deep)
        #expect(plugin.state.feedback.outcome == .succeeded)

        try await harness.send(actionID: "pulse", to: manifest.id)
        #expect(plugin.state.pulseCount == 1)
        #expect(plugin.state.pulseBeatRevision == 1)
        #expect(plugin.state.phase == .pulsing)
        #expect(harness.receivedOutboundActions.last?.actionID == "pulseCommitted")
        #expect(capabilities.playedHaptics.contains(.success))

        // Low Power Mode battery push automatically pauses pulsing when enabled in settings.
        capabilities.simulateBattery(SystemBatterySnapshot(percentage: 19, isCharging: false, isLowPowerMode: true))
        #expect(plugin.state.phase == .paused)
        #expect(plugin.state.telemetry.isLowPowerMode)
        #expect(plugin.state.feedback.actionID == "lowPowerAutoPause")

        // Acquire stay-awake assertion and verify teardown releases both the assertion and all subscriptions.
        try await harness.send(actionID: "toggleStayAwake", to: manifest.id)
        #expect(plugin.state.telemetry.stayAwakeActive)
        #expect(capabilities.acquiredSleepAssertions.count == 1)

        let updatesBeforeTeardown = plugin.state.telemetry.receivedUpdateCount
        await harness.tearDown()

        #expect(plugin.state.phase == .idle)
        #expect(plugin.state.activeSubscriptionCount == 0)
        #expect(plugin.state.didCancelSubscriptionsOnTeardown)
        #expect(capabilities.backing.onFocusChanged.listenerCount == 0)
        #expect(capabilities.backing.onActiveAppChanged.listenerCount == 0)
        #expect(capabilities.backing.onBatteryChanged.listenerCount == 0)
        #expect(capabilities.backing.onDisplaySleepChanged.listenerCount == 0)
        #expect(capabilities.releasedSleepAssertionIDs.contains(FocusPulseServiceClient.stayAwakeAssertionID))
        #expect(capabilities.backing.activeAssertion == nil)

        // Post-teardown signal emissions must produce zero zombie deliveries.
        capabilities.simulateFocus(FocusStateSnapshot(isActive: false))
        capabilities.simulateActiveApp(ActiveAppSnapshot(bundleID: "com.apple.Safari", localizedName: "Safari"))
        capabilities.simulateBattery(SystemBatterySnapshot(percentage: 12, isCharging: false, isLowPowerMode: true))
        capabilities.simulateDisplaySleep(true)
        #expect(plugin.state.telemetry.receivedUpdateCount == updatesBeforeTeardown)

    }

    @Test("Compact Dynamic Island slots respect the top-center camera pill keepout zone")
    func compactSlotsKeepCameraCutoutClear() async throws {

        let harness = PluginTestHarness(
            environment: HostEnvironmentInfo(
                surfaceKind: .dynamicIsland,
                cameraCutout: .standardPill
            )
        )
        let plugin   = FocusPulsePlugin()
        let manifest = try await harness.load(plugin)
        try await harness.send(actionID: "pulse", to: manifest.id)

        let activity = try #require(harness.registry.activity(pluginID: manifest.id, id: FocusPulsePlugin.activityID))
        #expect(activity.cameraCutoutLayout == .flankCamera)

        let compactRow = HStack {
            if let leading = activity.compactLeading { leading.makeView() }
            Spacer()
            if let trailing = activity.compactTrailing { trailing.makeView() }
        }
        .padding(.horizontal, 16)
        .frame(width: 240, height: 38)

        let artifact = try MacHooSnapshotRenderer.render(
            compactRow,
            size: CGSize(width: 240, height: 38),
            environment: HostEnvironmentInfo(surfaceKind: .dynamicIsland, cameraCutout: .standardPill)
        )
        try MacHooSnapshotRenderer.assertCameraKeepoutClearance(
            in: artifact,
            surfaceWidth: 240,
            cutout: .standardPill
        )

        await harness.tearDown()

    }

}
