import Darwin
import FocusPulseExtension
import Foundation
import MacHooSDK
import MacHooSDKTesting
import SwiftUI
import Testing

/// Verifies permission denial simulation, transient service failure recovery, single-`MacHooSDK`
/// runtime identity, and reload envelope round-tripping.
@Suite("FocusPulse Harness Contracts")
@MainActor
struct FocusPulseHarnessContractTests {

    @MainActor
    private final class SimulatedFaultState {

        var denyPermission = true
        var failOnce       = false

    }

    @Test("Handles permission denial, transient capability errors, and clean recovery")
    func permissionDenialAndErrorRecovery() async throws {

        let capabilities = MockHostCapabilities()
        let faultState   = SimulatedFaultState()

        let originalAcquire = capabilities.backing.onAcquireSleepAssertion
        capabilities.backing.onAcquireSleepAssertion = { state in
            if faultState.denyPermission {

                throw FocusPulseServiceError.permissionDenied(
                    permission: .systemEvents,
                    reason: "Stay-awake access denied by simulated policy."
                )

            }

            if faultState.failOnce {

                faultState.failOnce = false
                throw FocusPulseServiceError.capabilityUnavailable(
                    capability: "SleepAssertion",
                    reason: "Simulated transient broker timeout."
                )

            }

            try await originalAcquire?(state)
        }

        let harness  = PluginTestHarness(capabilities: capabilities)
        let plugin   = FocusPulsePlugin()
        let manifest = try await harness.load(plugin)

        // 1. Permission denied transitions cleanly to `.denied` without mutating stayAwakeActive.
        try await harness.send(actionID: "toggleStayAwake", to: manifest.id)
        #expect(plugin.state.phase == .denied)
        #expect(plugin.state.feedback.outcome == .denied)
        #expect(!plugin.state.telemetry.stayAwakeActive)
        #expect(capabilities.playedHaptics.last == .warning)

        // 2. Transient capability failure transitions cleanly to `.error`.
        faultState.denyPermission = false
        faultState.failOnce       = true
        try await harness.send(actionID: "toggleStayAwake", to: manifest.id)
        #expect(plugin.state.phase == .error)
        #expect(plugin.state.feedback.outcome == .failed)
        #expect(capabilities.playedHaptics.last == .error)

        // 3. Recovery restores normal service state and permits stay-awake acquisition.
        try await harness.send(actionID: "recover", to: manifest.id)
        #expect(plugin.state.phase == .ready)
        #expect(plugin.state.feedback.outcome == .succeeded)

        try await harness.send(actionID: "toggleStayAwake", to: manifest.id)
        #expect(plugin.state.telemetry.stayAwakeActive)
        #expect(plugin.state.feedback.outcome == .succeeded)

        await harness.tearDown()

    }

    @Test("Shares a single MacHooSDK runtime identity across extension and consumer boundaries")
    func singleSDKIdentityAcrossBoundary() {

        let extWitness = FocusPulseBuildIdentity.captureSDKIdentityWitness()

        let noopPointer = Unmanaged.passUnretained(DefaultHostCapabilities.noop).toOpaque()
        let noopAddress = String(format: "0x%llx", UInt64(UInt(bitPattern: noopPointer)))

        var dlInfo = Dl_info()
        let consumerImageName: String
        if dladdr(unsafeBitCast(MacHooSDK.self as Any.Type, to: UnsafeRawPointer.self), &dlInfo) != 0,
           let cName = dlInfo.dli_fname
        {

            consumerImageName = URL(fileURLWithPath: String(cString: cName)).lastPathComponent

        } else {

            consumerImageName = "unknown"

        }

        #expect(extWitness.sdkVersion == MacHooSDK.version)
        #expect(extWitness.noopCapabilitiesAddress == noopAddress)
        #expect(extWitness.registryTypeID == String(describing: ObjectIdentifier(MacHooRegistry.self)))
        #expect(extWitness.environmentTypeID == String(describing: ObjectIdentifier(HostEnvironmentInfo.self)))
        #expect(extWitness.errorTypeID == String(describing: ObjectIdentifier(MacHooError.self)))
        #expect(extWitness.settingsPageTypeID == String(describing: ObjectIdentifier(SettingsPage.self)))
        #expect(extWitness.sdkMetadataImageName == consumerImageName)

        var env = EnvironmentValues()
        let expected = HostEnvironmentInfo(
            surfaceKind: .dynamicIsland,
            cameraCutout: .standardPill,
            prefersReducedMotion: true,
            appearance: .dark,
            isLowPowerMode: true
        )
        env.macHooEnvironment = expected
        #expect(env.macHooEnvironment == expected)

    }

}
