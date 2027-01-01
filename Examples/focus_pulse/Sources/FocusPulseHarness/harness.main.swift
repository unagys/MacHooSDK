import AppKit
import FocusPulseExtension
import Foundation
import MacHooSDK
import MacHooSDKTesting
import SwiftUI

// MARK: - CLI Options

private struct HarnessCLIOptions {

    enum Mode {

        case interactive
        case verify
        case printIdentity
        case help

    }

    var mode: Mode = .interactive
    var shotsDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
        .appendingPathComponent("focus-pulse-shots", isDirectory: true)
    var reportURL: URL?
    var stateFileURL: URL?
    var expectRestoredFromURL: URL?
    var runID: String = UUID().uuidString

    static func parse(arguments: [String]) -> HarnessCLIOptions {

        var options = HarnessCLIOptions()
        var index   = 1

        while index < arguments.count {

            let arg = arguments[index]
            switch arg {
            case "--verify":
                options.mode = .verify
            case "--interactive":
                options.mode = .interactive
            case "--print-identity":
                options.mode = .printIdentity
            case "--help", "-h":
                options.mode = .help
            case "--shots":
                if index + 1 < arguments.count {

                    index += 1
                    options.shotsDirectory = URL(fileURLWithPath: arguments[index], isDirectory: true)

                }
            case "--report":
                if index + 1 < arguments.count {

                    index += 1
                    options.reportURL = URL(fileURLWithPath: arguments[index], isDirectory: false)

                }
            case "--state-file":
                if index + 1 < arguments.count {

                    index += 1
                    options.stateFileURL = URL(fileURLWithPath: arguments[index], isDirectory: false)

                }
            case "--expect-restored-from":
                if index + 1 < arguments.count {

                    index += 1
                    options.expectRestoredFromURL = URL(fileURLWithPath: arguments[index], isDirectory: false)

                }
            case "--run-id":
                if index + 1 < arguments.count {

                    index += 1
                    let candidate = arguments[index].trimmingCharacters(in: .whitespacesAndNewlines)
                    if !candidate.isEmpty {

                        options.runID = candidate

                    }

                }
            default:
                break
            }

            index += 1

        }

        return options

    }

}

// MARK: - Application Entrypoint

@main
@MainActor
enum FocusPulseHarnessApp {

    static func main() {

        let options = HarnessCLIOptions.parse(arguments: CommandLine.arguments)

        switch options.mode {
        case .help:
            printUsage()
            exit(0)

        case .printIdentity:
            printIdentityJSON()
            exit(0)

        case .verify:
            runVerificationMode(options: options)

        case .interactive:
            runInteractiveMode(options: options)
        }

    }

    private static func printUsage() {

        print(
            """
            FocusPulseHarness — Standalone MacHooSDK Developer Harness (Simulated Host)

            Usage:
              FocusPulseHarness [--interactive] [--state-file <path>]
              FocusPulseHarness --verify [--shots <dir>] [--report <json>] [--state-file <path>] [--expect-restored-from <prior-report.json>] [--run-id <id>]
              FocusPulseHarness --print-identity
              FocusPulseHarness --help
            """
        )

    }

    private static func printIdentityJSON() {

        struct IdentityPayload: Codable {

            let buildIdentity: HarnessBuildIdentityReport
            let linkage: HarnessLinkageReport

        }

        let payload = IdentityPayload(
            buildIdentity: HarnessLinkageInspector.captureBuildIdentity(),
            linkage: HarnessLinkageInspector.inspect()
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        if let data = try? encoder.encode(payload), let text = String(data: data, encoding: .utf8) {

            print(text)

        }

    }

    // MARK: - Automated Verification Mode

    private static func runVerificationMode(options: HarnessCLIOptions) {

        let app = NSApplication.shared
        // Accessory policy allows ordering a small non-activating verification panel without
        // stealing focus or appearing as a permanent Dock app.
        app.setActivationPolicy(.accessory)

        let runner = HarnessVerificationCoordinator(options: options)
        app.delegate = runner
        app.run()

    }

    // MARK: - Interactive Preview Window Mode

    private static func runInteractiveMode(options: HarnessCLIOptions) {

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)

        let delegate = InteractiveHarnessDelegate(stateFileURL: options.stateFileURL)
        app.delegate = delegate
        app.activate(ignoringOtherApps: true)
        app.run()

    }

}

// MARK: - Automated Verification Coordinator

@MainActor
private final class HarnessVerificationCoordinator: NSObject, NSApplicationDelegate {

    private let options: HarnessCLIOptions

    init(options: HarnessCLIOptions) {

        self.options = options

    }

    func applicationDidFinishLaunching(_ notification: Notification) {

        Task { @MainActor in
            do {

                let report = try await executeVerification()
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let json = try encoder.encode(report)

                if let reportURL = options.reportURL {

                    try FileManager.default.createDirectory(
                        at: reportURL.deletingLastPathComponent(),
                        withIntermediateDirectories: true
                    )
                    try json.write(to: reportURL, options: .atomic)

                } else if let text = String(data: json, encoding: .utf8) {

                    print(text)

                }

                print(
                    "FocusPulseHarness verification \(report.overallPassed ? "PASSED" : "FAILED"): "
                        + "variant=\(report.buildIdentity.controlVariantLabel), "
                        + "singleSDK=\(report.linkage.singleSDKIdentityVerified), "
                        + "caPassed=\(report.coreAnimationRuntime.allChecksPassed), "
                        + "captures=\(report.captures.count)"
                )
                exit(report.overallPassed ? 0 : 1)

            } catch {

                fputs("FocusPulseHarness verification error: \(error.localizedDescription)\n", stderr)
                exit(1)

            }
        }

    }

    private func executeVerification() async throws -> HarnessVerificationReport {

        let buildIdentity = HarnessLinkageInspector.captureBuildIdentity()
        let linkage       = HarnessLinkageInspector.inspect()

        let controller = HarnessHostController(
            surfaceKind: .dynamicIsland,
            stateFileURL: options.stateFileURL
        )

        // 1. Activate and capture pre-action restoration snapshot + initial capability snapshots
        //    before any action, settings mutation, recovery, or hot swap runs.
        try await controller.activateExtension()

        let preActionSnapshot = Self.captureSessionSnapshot(from: controller.plugin.state)
        let restoredSettings  = controller.plugin.state.didRestoreSettings
        let restoredSession   = controller.plugin.state.didRestoreSessionSnapshot
        let missingSnapshotWhileSettingsPresent = restoredSettings && !restoredSession

        let expectedRestorationChecked: Bool
        let sessionRestorationMatchesExpected: Bool
        let restorationMismatchFields: [String]
        if let priorURL = options.expectRestoredFromURL {

            let priorData   = try Data(contentsOf: priorURL)
            let priorReport = try JSONDecoder().decode(HarnessVerificationReport.self, from: priorData)
            let expected    = priorReport.settingsAndRestoration.savedSessionAtTeardown

            expectedRestorationChecked        = true
            restorationMismatchFields         = preActionSnapshot.mismatchingFields(against: expected)
            sessionRestorationMatchesExpected = restoredSession
                && expected.pulseCount > 0
                && restorationMismatchFields.isEmpty

        } else {

            expectedRestorationChecked        = false
            sessionRestorationMatchesExpected = false
            restorationMismatchFields         = []

        }

        let crossRestartRestored = expectedRestorationChecked
            ? (restoredSession && sessionRestorationMatchesExpected)
            : (restoredSession && preActionSnapshot.pulseCount > 0)

        let initTelemetry       = controller.plugin.state.telemetry
        let focusInitialOK      = initTelemetry.hasInitialSnapshot
            && initTelemetry.focusActive
            && initTelemetry.focusName == "Work"
        let activeAppInitialOK  = initTelemetry.hasInitialSnapshot
            && initTelemetry.activeAppName == "Xcode"
            && initTelemetry.activeAppBundleID == "com.apple.dt.Xcode"
        let batteryInitialOK    = initTelemetry.hasInitialSnapshot
            && initTelemetry.batteryPercentage == 86
            && initTelemetry.isCharging
            && !initTelemetry.isLowPowerMode
        let sleepInitialOK      = initTelemetry.hasInitialSnapshot
            && !initTelemetry.isDisplayAsleep
        let activeListeners     = controller.signalListenerSnapshot()

        // 2. Push simulated live typed service updates and verify each observed counter & payload
        //    immediately before any probe, recovery, or hot swap mutates or replaces state.
        let baseFocusCount     = controller.plugin.state.telemetry.focusUpdateCount
        controller.pushFocus(isActive: true, name: "Writing", symbolName: "pencil.line")
        let focusPushDelta     = controller.plugin.state.telemetry.focusUpdateCount - baseFocusCount
        let focusValueMatched  = controller.plugin.state.telemetry.focusActive
            && controller.plugin.state.telemetry.focusName == "Writing"
            && controller.plugin.state.telemetry.focusSymbolName == "pencil.line"
            && focusPushDelta == 1

        let baseAppCount       = controller.plugin.state.telemetry.activeAppUpdateCount
        controller.pushActiveApp(bundleID: "com.apple.Terminal", name: "Terminal")
        let appPushDelta       = controller.plugin.state.telemetry.activeAppUpdateCount - baseAppCount
        let appValueMatched    = controller.plugin.state.telemetry.activeAppBundleID == "com.apple.Terminal"
            && controller.plugin.state.telemetry.activeAppName == "Terminal"
            && appPushDelta == 1

        let baseBatteryCount   = controller.plugin.state.telemetry.batteryUpdateCount
        controller.pushBattery(percentage: 74, isCharging: false, isLowPowerMode: false)
        let batteryPushDelta   = controller.plugin.state.telemetry.batteryUpdateCount - baseBatteryCount
        let batteryValueMatched = controller.plugin.state.telemetry.batteryPercentage == 74
            && !controller.plugin.state.telemetry.isCharging
            && !controller.plugin.state.telemetry.isLowPowerMode
            && batteryPushDelta == 1

        let baseSleepCount     = controller.plugin.state.telemetry.displaySleepUpdateCount
        controller.pushDisplaySleep(true)
        let sleepOnObserved    = controller.plugin.state.telemetry.isDisplayAsleep
        controller.pushDisplaySleep(false)
        let sleepOffObserved   = !controller.plugin.state.telemetry.isDisplayAsleep
        let sleepPushDelta     = controller.plugin.state.telemetry.displaySleepUpdateCount - baseSleepCount
        let sleepValueMatched  = sleepOnObserved && sleepOffObserved && sleepPushDelta == 2

        // 3. Exercise validated Settings (invalid rejected without mutating storage, valid saved).
        let invalidDraft = FocusPulseSettings(
            sessionLabel: "   ",
            targetMinutes: 10,
            cooldownMinutes: 15,
            cadence: .steady,
            autoPauseOnLowPower: true,
            hapticsEnabled: true,
            accentHex: "not-hex"
        )
        let invalidResult = controller.plugin.applySettingsDraft(invalidDraft)
        let rejectedCodes: [String]
        let invalidRejected: Bool
        switch invalidResult {
        case .success:
            invalidRejected = false
            rejectedCodes   = []
        case .failure(let error):
            invalidRejected = true
            rejectedCodes   = error.issues.map(\.id).sorted()
        }

        let validDraft = FocusPulseSettings(
            sessionLabel: "Sprint Block",
            targetMinutes: 35,
            cooldownMinutes: 5,
            cadence: .steady,
            autoPauseOnLowPower: true,
            hapticsEnabled: true,
            accentHex: buildIdentity.defaultAccentHex
        )
        let validSaved: Bool
        if case .success = controller.plugin.applySettingsDraft(validDraft) {

            validSaved = true

        } else {

            validSaved = false

        }

        let storedKeys = controller.registry.storage(for: FocusPulsePlugin.pluginID)?.allKeys() ?? []
        let expectedSettingKeys = controller.plugin.backupSchema.allKeys
            .subtracting([FocusPulseSettings.StorageKey.runtimeSnapshot])
        let keysMatchSchema = expectedSettingKeys.isSubset(of: storedKeys)

        // 4. Exercise interactive actions, live Core Animation runtime probe, and live frames.
        let (caEvidence, runtimeCaptures) = try await HarnessNativeCapture.runLiveCoreAnimationProbe(
            controller: controller,
            shotsDirectory: options.shotsDirectory
        )

        // 5. Render settled offscreen native fixtures (Dynamic Island Banner + Expanded, Hardware Notch,
        //    Reduced Motion, Permission Denied, and native Settings pane).
        var allCaptures = runtimeCaptures

        // Ensure a clean active pulsing state for primary offscreen fixtures.
        controller.prefersReducedMotion  = false
        controller.simulatedLowPowerMode = false
        controller.simulatedDisplayAsleep = false
        try await controller.sendAction("setCadence", parameters: ["cadence": FocusCadence.deep.rawValue])
        try await controller.sendAction("pulse")

        // Dynamic Island Banner (keepout verified on clean render + guide overlay capture).
        if let bannerSlot = controller.activeActivity?.banner {

            let keepoutClear = try HarnessNativeCapture.verifyDynamicIslandKeepoutClear(
                bannerSlot.makeView(),
                tier: .banner
            )
            let bannerSize = HarnessShellChromeView<AnyView>.shellSize(surfaceKind: .dynamicIsland, tier: .banner)
            let bannerShot = try HarnessNativeCapture.renderOffscreenPNG(
                HarnessShellChromeView(
                    surfaceKind: .dynamicIsland,
                    tier: .banner,
                    showGeometryGuide: true,
                    prefersReducedMotion: false,
                    isLowPowerMode: false
                ) {
                    bannerSlot.makeView()
                },
                size: bannerSize,
                outputURL: options.shotsDirectory.appendingPathComponent("01_dynamic_island_banner.png")
            )
            allCaptures.append(
                HarnessCaptureArtifact(
                    fileName: "01_dynamic_island_banner.png",
                    category: "offscreen_fixture",
                    surfaceKind: NotchSurfaceKind.dynamicIsland.rawValue,
                    tier: NotchPresentationTier.banner.rawValue,
                    pixelWidth: bannerShot.cgImage.width,
                    pixelHeight: bannerShot.cgImage.height,
                    scale: 2.0,
                    sha256: bannerShot.sha256,
                    cameraKeepoutClear: keepoutClear,
                    isFixture: true
                )
            )

        }

        // Dynamic Island Expanded (keepout verified on clean render + guide overlay capture).
        if let expandedSlot = controller.activeActivity?.expanded {

            let keepoutClear = try HarnessNativeCapture.verifyDynamicIslandKeepoutClear(
                expandedSlot.makeView(),
                tier: .expanded
            )
            let expandedSize = HarnessShellChromeView<AnyView>.shellSize(surfaceKind: .dynamicIsland, tier: .expanded)
            let islandExpandedShot = try HarnessNativeCapture.renderOffscreenPNG(
                HarnessShellChromeView(
                    surfaceKind: .dynamicIsland,
                    tier: .expanded,
                    showGeometryGuide: true,
                    prefersReducedMotion: false,
                    isLowPowerMode: false
                ) {
                    expandedSlot.makeView()
                },
                size: expandedSize,
                outputURL: options.shotsDirectory.appendingPathComponent("02_dynamic_island_expanded.png")
            )
            allCaptures.append(
                HarnessCaptureArtifact(
                    fileName: "02_dynamic_island_expanded.png",
                    category: "offscreen_fixture",
                    surfaceKind: NotchSurfaceKind.dynamicIsland.rawValue,
                    tier: NotchPresentationTier.expanded.rawValue,
                    pixelWidth: islandExpandedShot.cgImage.width,
                    pixelHeight: islandExpandedShot.cgImage.height,
                    scale: 2.0,
                    sha256: islandExpandedShot.sha256,
                    cameraKeepoutClear: keepoutClear,
                    isFixture: true
                )
            )

            // Hardware Notch Expanded (fixed thin hardware-notch camera-housing outline guide).
            let notchSize = HarnessShellChromeView<AnyView>.shellSize(surfaceKind: .hardwareNotch, tier: .expanded)
            let notchShot = try HarnessNativeCapture.renderOffscreenPNG(
                HarnessShellChromeView(
                    surfaceKind: .hardwareNotch,
                    tier: .expanded,
                    showGeometryGuide: true,
                    prefersReducedMotion: false,
                    isLowPowerMode: false
                ) {
                    expandedSlot.makeView()
                },
                size: notchSize,
                outputURL: options.shotsDirectory.appendingPathComponent("03_hardware_notch_expanded.png")
            )
            allCaptures.append(
                HarnessCaptureArtifact(
                    fileName: "03_hardware_notch_expanded.png",
                    category: "offscreen_fixture",
                    surfaceKind: NotchSurfaceKind.hardwareNotch.rawValue,
                    tier: NotchPresentationTier.expanded.rawValue,
                    pixelWidth: notchShot.cgImage.width,
                    pixelHeight: notchShot.cgImage.height,
                    scale: 2.0,
                    sha256: notchShot.sha256,
                    cameraKeepoutClear: nil,
                    isFixture: true
                )
            )

            // Reduced Motion fixture.
            let reducedShot = try HarnessNativeCapture.renderOffscreenPNG(
                HarnessShellChromeView(
                    surfaceKind: .dynamicIsland,
                    tier: .expanded,
                    showGeometryGuide: true,
                    prefersReducedMotion: true,
                    isLowPowerMode: false
                ) {
                    expandedSlot.makeView()
                },
                size: expandedSize,
                outputURL: options.shotsDirectory.appendingPathComponent("04_reduced_motion.png")
            )
            allCaptures.append(
                HarnessCaptureArtifact(
                    fileName: "04_reduced_motion.png",
                    category: "offscreen_fixture",
                    surfaceKind: NotchSurfaceKind.dynamicIsland.rawValue,
                    tier: NotchPresentationTier.expanded.rawValue,
                    pixelWidth: reducedShot.cgImage.width,
                    pixelHeight: reducedShot.cgImage.height,
                    scale: 2.0,
                    sha256: reducedShot.sha256,
                    cameraKeepoutClear: keepoutClear,
                    isFixture: true
                )
            )

        }

        // 6. Permission denial, transient service error, capture, and recovery verification.
        controller.permissions.denyStayAwakePermission = true
        try await controller.sendAction("toggleStayAwake")
        let permissionDeniedHandled = controller.plugin.state.phase == .denied
            && controller.plugin.state.feedback.outcome == .denied

        if let deniedSlot = controller.activeActivity?.expanded {

            let size = HarnessShellChromeView<AnyView>.shellSize(surfaceKind: .dynamicIsland, tier: .expanded)
            let deniedShot = try HarnessNativeCapture.renderOffscreenPNG(
                HarnessShellChromeView(
                    surfaceKind: .dynamicIsland,
                    tier: .expanded,
                    showGeometryGuide: true,
                    prefersReducedMotion: false,
                    isLowPowerMode: false
                ) {
                    deniedSlot.makeView()
                },
                size: size,
                outputURL: options.shotsDirectory.appendingPathComponent("05_permission_denied.png")
            )
            allCaptures.append(
                HarnessCaptureArtifact(
                    fileName: "05_permission_denied.png",
                    category: "offscreen_fixture",
                    surfaceKind: NotchSurfaceKind.dynamicIsland.rawValue,
                    tier: NotchPresentationTier.expanded.rawValue,
                    pixelWidth: deniedShot.cgImage.width,
                    pixelHeight: deniedShot.cgImage.height,
                    scale: 2.0,
                    sha256: deniedShot.sha256,
                    cameraKeepoutClear: nil,
                    isFixture: true
                )
            )

        }

        controller.permissions.denyStayAwakePermission   = false
        controller.permissions.nextStayAwakeErrorMessage = "Simulated power broker timeout"
        try await controller.sendAction("toggleStayAwake")
        let transientErrorHandled = controller.plugin.state.phase == .error
            && controller.plugin.state.feedback.outcome == .failed

        // Snapshot cumulative measured per-signal update counts right before `recover` reconnects
        // `serviceClient` (which resets telemetry counters to a fresh initial snapshot).
        let measuredFocusUpdates        = controller.plugin.state.telemetry.focusUpdateCount
        let measuredActiveAppUpdates    = controller.plugin.state.telemetry.activeAppUpdateCount
        let measuredBatteryUpdates      = controller.plugin.state.telemetry.batteryUpdateCount
        let measuredDisplaySleepUpdates = controller.plugin.state.telemetry.displaySleepUpdateCount

        try await controller.sendAction("recover")
        try await controller.sendAction("toggleStayAwake")
        let recoveredOK = controller.plugin.state.phase == .pulsing
            && controller.plugin.state.telemetry.stayAwakeActive
            && controller.plugin.state.feedback.outcome == .succeeded

        // 7. Native Settings pane offscreen capture (rendered via plugin.settingsPage).
        if let settingsPage = controller.plugin.settingsPage {

            let settingsSize = CGSize(width: 520, height: 540)
            let settingsShot = try HarnessNativeCapture.renderOffscreenPNG(
                settingsPage.makeView()
                    .frame(width: settingsSize.width, height: settingsSize.height)
                    .background(Color(nsColor: .windowBackgroundColor)),
                size: settingsSize,
                appearanceName: .darkAqua,
                outputURL: options.shotsDirectory.appendingPathComponent("06_settings_pane.png")
            )
            allCaptures.append(
                HarnessCaptureArtifact(
                    fileName: "06_settings_pane.png",
                    category: "offscreen_fixture",
                    surfaceKind: "settingsWindow",
                    tier: "settings",
                    pixelWidth: settingsShot.cgImage.width,
                    pixelHeight: settingsShot.cgImage.height,
                    scale: 2.0,
                    sha256: settingsShot.sha256,
                    cameraKeepoutClear: nil,
                    isFixture: true
                )
            )

        }

        // 8. Verify hot-swap reload restoration inside MacHooRegistry.
        let preSwapPlugin                = controller.plugin
        let preSwapFocusCount            = preSwapPlugin.state.telemetry.focusUpdateCount
        let preSwapActiveAppCount        = preSwapPlugin.state.telemetry.activeAppUpdateCount
        let preSwapBatteryCount          = preSwapPlugin.state.telemetry.batteryUpdateCount
        let preSwapDisplaySleepCount     = preSwapPlugin.state.telemetry.displaySleepUpdateCount

        let pulsesBeforeSwap = preSwapPlugin.state.pulseCount
        let swapResult       = try await controller.hotSwapExtension()
        let hotSwapRestored  = swapResult.restoredState
            && controller.plugin.state.pulseCount == pulsesBeforeSwap
            && controller.plugin.state.settings.sessionLabel == "Sprint Block"

        let savedSessionAtTeardown = Self.captureSessionSnapshot(from: controller.plugin.state)

        let preTeardownFocusCount        = controller.plugin.state.telemetry.focusUpdateCount
        let preTeardownActiveAppCount    = controller.plugin.state.telemetry.activeAppUpdateCount
        let preTeardownBatteryCount      = controller.plugin.state.telemetry.batteryUpdateCount
        let preTeardownDisplaySleepCount = controller.plugin.state.telemetry.displaySleepUpdateCount

        // 9. Teardown & per-signal post-teardown silence proof (checks both post-swap and pre-swap instances).
        try await controller.deactivateExtension()
        let afterTeardownListeners = controller.signalListenerSnapshot()

        controller.pushFocus(isActive: false, name: nil)
        controller.pushActiveApp(bundleID: "com.apple.Safari", name: "Safari")
        controller.pushBattery(percentage: 42, isCharging: false, isLowPowerMode: true)
        controller.pushDisplaySleep(true)

        let postTeardownFocus = (controller.plugin.state.telemetry.focusUpdateCount - preTeardownFocusCount)
            + (preSwapPlugin.state.telemetry.focusUpdateCount - preSwapFocusCount)
        let postTeardownActiveApp = (controller.plugin.state.telemetry.activeAppUpdateCount - preTeardownActiveAppCount)
            + (preSwapPlugin.state.telemetry.activeAppUpdateCount - preSwapActiveAppCount)
        let postTeardownBattery = (controller.plugin.state.telemetry.batteryUpdateCount - preTeardownBatteryCount)
            + (preSwapPlugin.state.telemetry.batteryUpdateCount - preSwapBatteryCount)
        let postTeardownDisplaySleep = (controller.plugin.state.telemetry.displaySleepUpdateCount - preTeardownDisplaySleepCount)
            + (preSwapPlugin.state.telemetry.displaySleepUpdateCount - preSwapDisplaySleepCount)
        let stayAwakeReleased = controller.capabilities.backing.activeAssertion == nil
        await controller.tearDown()

        let capabilityReports: [SimulatedCapabilityReport] = [
            SimulatedCapabilityReport(
                capability: "focus",
                simulated: true,
                initialSnapshotDelivered: focusInitialOK,
                observedValueMatched: focusValueMatched,
                liveUpdateCount: measuredFocusUpdates,
                listenerCountWhileActive: activeListeners.focus,
                listenerCountAfterTeardown: afterTeardownListeners.focus,
                postTeardownDeliveryCount: postTeardownFocus,
                verified: focusInitialOK
                    && focusValueMatched
                    && measuredFocusUpdates >= 1
                    && activeListeners.focus == 1
                    && afterTeardownListeners.focus == 0
                    && postTeardownFocus == 0
            ),
            SimulatedCapabilityReport(
                capability: "activeApp",
                simulated: true,
                initialSnapshotDelivered: activeAppInitialOK,
                observedValueMatched: appValueMatched,
                liveUpdateCount: measuredActiveAppUpdates,
                listenerCountWhileActive: activeListeners.activeApp,
                listenerCountAfterTeardown: afterTeardownListeners.activeApp,
                postTeardownDeliveryCount: postTeardownActiveApp,
                verified: activeAppInitialOK
                    && appValueMatched
                    && measuredActiveAppUpdates >= 1
                    && activeListeners.activeApp == 1
                    && afterTeardownListeners.activeApp == 0
                    && postTeardownActiveApp == 0
            ),
            SimulatedCapabilityReport(
                capability: "system.battery",
                simulated: true,
                initialSnapshotDelivered: batteryInitialOK,
                observedValueMatched: batteryValueMatched,
                liveUpdateCount: measuredBatteryUpdates,
                listenerCountWhileActive: activeListeners.systemBattery,
                listenerCountAfterTeardown: afterTeardownListeners.systemBattery,
                postTeardownDeliveryCount: postTeardownBattery,
                verified: batteryInitialOK
                    && batteryValueMatched
                    && measuredBatteryUpdates >= 1
                    && activeListeners.systemBattery == 1
                    && afterTeardownListeners.systemBattery == 0
                    && postTeardownBattery == 0
            ),
            SimulatedCapabilityReport(
                capability: "system.displaySleep",
                simulated: true,
                initialSnapshotDelivered: sleepInitialOK,
                observedValueMatched: sleepValueMatched,
                liveUpdateCount: measuredDisplaySleepUpdates,
                listenerCountWhileActive: activeListeners.displaySleep,
                listenerCountAfterTeardown: afterTeardownListeners.displaySleep,
                postTeardownDeliveryCount: postTeardownDisplaySleep,
                verified: sleepInitialOK
                    && sleepValueMatched
                    && measuredDisplaySleepUpdates >= 2
                    && activeListeners.displaySleep == 1
                    && afterTeardownListeners.displaySleep == 0
                    && postTeardownDisplaySleep == 0
            ),
            SimulatedCapabilityReport(
                capability: "sleepAssertion",
                simulated: true,
                initialSnapshotDelivered: true,
                observedValueMatched: recoveredOK && stayAwakeReleased,
                liveUpdateCount: controller.capabilities.acquiredSleepAssertions.count,
                listenerCountWhileActive: 0,
                listenerCountAfterTeardown: 0,
                postTeardownDeliveryCount: 0,
                verified: recoveredOK && stayAwakeReleased && !controller.capabilities.acquiredSleepAssertions.isEmpty
            ),
            SimulatedCapabilityReport(
                capability: "haptics",
                simulated: true,
                initialSnapshotDelivered: true,
                observedValueMatched: !controller.capabilities.playedHaptics.isEmpty,
                liveUpdateCount: controller.capabilities.playedHaptics.count,
                listenerCountWhileActive: 0,
                listenerCountAfterTeardown: 0,
                postTeardownDeliveryCount: 0,
                verified: !controller.capabilities.playedHaptics.isEmpty
            )
        ]

        let settingsReport = SettingsRestorationReport(
            invalidDraftRejected: invalidRejected,
            rejectedIssueCodes: rejectedCodes,
            validDraftSaved: validSaved,
            persistedKeysMatchBackupSchema: keysMatchSchema,
            hotSwapStateRestored: hotSwapRestored,
            restoredSettingsFromStorage: restoredSettings,
            restoredSessionSnapshot: restoredSession,
            missingSessionSnapshotDetected: missingSnapshotWhileSettingsPresent,
            expectedRestorationChecked: expectedRestorationChecked,
            sessionRestorationMatchesExpected: sessionRestorationMatchesExpected,
            restorationMismatchFields: restorationMismatchFields,
            crossRestartStateRestored: crossRestartRestored,
            preActionSnapshot: preActionSnapshot,
            savedSessionAtTeardown: savedSessionAtTeardown,
            persistedPulseCountAfterRestore: preActionSnapshot.pulseCount
        )

        let permissionReport = PermissionsAndErrorsReport(
            stayAwakePermissionDeniedHandled: permissionDeniedHandled,
            transientServiceErrorHandled: transientErrorHandled,
            recoveredAfterPermissionGrant: recoveredOK,
            finalPhaseAfterRecovery: FocusPulsePhase.pulsing.rawValue
        )

        let keepoutsAllClear = allCaptures.compactMap(\.cameraKeepoutClear).allSatisfy { $0 }
        let restorationGatePassed = !settingsReport.missingSessionSnapshotDetected
            && (!settingsReport.expectedRestorationChecked
                || (settingsReport.sessionRestorationMatchesExpected && settingsReport.crossRestartStateRestored))

        let overallPassed = linkage.singleSDKIdentityVerified
            && capabilityReports.allSatisfy(\.verified)
            && settingsReport.invalidDraftRejected
            && settingsReport.validDraftSaved
            && settingsReport.persistedKeysMatchBackupSchema
            && settingsReport.hotSwapStateRestored
            && restorationGatePassed
            && permissionReport.stayAwakePermissionDeniedHandled
            && permissionReport.transientServiceErrorHandled
            && permissionReport.recoveredAfterPermissionGrant
            && caEvidence.allChecksPassed
            && keepoutsAllClear
            && !allCaptures.isEmpty

        return HarnessVerificationReport(
            schemaVersion: 4,
            runID: options.runID,
            executionMode: "simulated_standalone_harness",
            generatedAt: ISO8601DateFormatter().string(from: Date()),
            buildIdentity: buildIdentity,
            linkage: linkage,
            simulatedCapabilities: capabilityReports,
            settingsAndRestoration: settingsReport,
            permissionsAndErrors: permissionReport,
            coreAnimationRuntime: caEvidence,
            captures: allCaptures,
            verificationScopeNotes: [
                "All capability snapshots, permission denials, and fault injections are simulated via MacHooSDKTesting.",
                "Offscreen fixtures (category: offscreen_fixture) rasterize FocusPulseExtension views inside HarnessShellChromeView via AppKit NSHostingView at 2x.",
                "Live Core Animation evidence (category: live_window_runtime) samples real CALayer/CAShapeLayer presentation() state inside a visible non-activating NSPanel.",
                "Private host integration, Playground, dev bundle loading, and production runtime verification are out of scope for Phase 02."
            ],
            overallPassed: overallPassed
        )

    }

    private static func captureSessionSnapshot(from state: FocusPulseState) -> HarnessSessionSnapshot {

        FocusPulseRestorationSnapshot.capture(from: state)

    }

}

// MARK: - Interactive Harness Window Delegate & View

@MainActor
private final class InteractiveHarnessDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {

    private let stateFileURL: URL?
    private var window: NSWindow?
    private var controller: HarnessHostController?

    init(stateFileURL: URL?) {

        self.stateFileURL = stateFileURL

    }

    func applicationDidFinishLaunching(_ notification: Notification) {

        let controller = HarnessHostController(surfaceKind: .dynamicIsland, stateFileURL: stateFileURL)
        self.controller = controller

        let view    = InteractiveHarnessRootView(controller: controller)
        let hosting = NSHostingView(rootView: view)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title       = "FocusPulse Harness — Standalone MacHooSDK Preview"
        window.delegate    = self
        window.contentView = hosting
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window

        Task { @MainActor in
            try? await controller.activateExtension()
        }

    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {

        true

    }

    func windowWillClose(_ notification: Notification) {

        guard let controller else { return }
        Task { @MainActor in
            await controller.tearDown()
        }

    }

}

/// Interactive standalone preview window hosting `FocusPulsePlugin`'s own surfaces and `SettingsPage`.
private struct InteractiveHarnessRootView: View {

    @Bindable var controller: HarnessHostController

    var body: some View {

        HSplitView {

            VStack(spacing: 16) {

                Text("Extension Preview (Simulated Host)")
                    .font(.headline)

                ZStack {

                    Color(white: 0.14)
                        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                    HarnessShellChromeView(
                        surfaceKind: controller.surfaceKind,
                        tier: controller.tier,
                        showGeometryGuide: controller.showGeometryGuide,
                        prefersReducedMotion: controller.prefersReducedMotion,
                        isLowPowerMode: controller.simulatedLowPowerMode
                    ) {
                        activeTierView
                    }
                    .padding(24)

                }
                .frame(minHeight: 270)

                GroupBox("Surface & Accessibility") {

                    VStack(alignment: .leading, spacing: 10) {

                        Picker("Surface", selection: $controller.surfaceKind) {
                            Text("Dynamic Island").tag(NotchSurfaceKind.dynamicIsland)
                            Text("Hardware Notch").tag(NotchSurfaceKind.hardwareNotch)
                        }
                        .pickerStyle(.segmented)

                        Picker("Tier", selection: $controller.tier) {
                            Text("Compact").tag(NotchPresentationTier.compact)
                            Text("Banner").tag(NotchPresentationTier.banner)
                            Text("Expanded").tag(NotchPresentationTier.expanded)
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 16) {

                            Toggle("Geometry Guide", isOn: $controller.showGeometryGuide)
                            Toggle("Reduce Motion", isOn: $controller.prefersReducedMotion)
                            Toggle("Low Power", isOn: $controller.simulatedLowPowerMode)
                            Toggle("Display Asleep", isOn: $controller.simulatedDisplayAsleep)

                        }

                    }
                    .padding(6)

                }

                GroupBox("Simulated Typed Services & Lifecycle") {

                    VStack(alignment: .leading, spacing: 10) {

                        HStack(spacing: 8) {

                            Button("Focus: Work") {
                                controller.pushFocus(isActive: true, name: "Work", symbolName: "laptopcomputer")
                            }
                            Button("Focus: Off") {
                                controller.pushFocus(isActive: false)
                            }
                            Button("App: Terminal") {
                                controller.pushActiveApp(bundleID: "com.apple.Terminal", name: "Terminal")
                            }
                            Button("Battery 20% LPM") {
                                controller.simulatedLowPowerMode = true
                                controller.pushBattery(percentage: 20, isCharging: false, isLowPowerMode: true)
                            }

                        }

                        HStack(spacing: 8) {

                            Toggle("Deny Stay-Awake", isOn: $controller.simulatedDenyPermissions)

                            Button("Inject Fault") {
                                controller.permissions.nextStayAwakeErrorMessage = "Simulated timeout"
                                Task { try? await controller.sendAction("toggleStayAwake") }
                            }

                            Button("Hot-Swap Reload") {
                                Task { _ = try? await controller.hotSwapExtension() }
                            }

                            Button(controller.isExtensionActive ? "Deactivate" : "Activate") {
                                Task {
                                    if controller.isExtensionActive {

                                        try? await controller.deactivateExtension()

                                    } else {

                                        try? await controller.activateExtension()

                                    }
                                }
                            }

                        }

                        let listeners = controller.signalListenerSnapshot()
                        Text(
                            "Signals connected: \(listeners.total) · "
                                + "CA events: \(controller.plugin.state.motionInspector.recordedEvents.count) · "
                                + "Variant: \(controller.plugin.buildIdentity.controlVariantLabel)"
                        )
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)

                    }
                    .padding(6)

                }

                Spacer()

            }
            .padding(16)
            .frame(minWidth: 480)

            VStack(alignment: .leading, spacing: 8) {

                Text("Extension SettingsPage")
                    .font(.headline)
                    .padding(.horizontal, 16)
                    .padding(.top, 16)

                if let settingsPage = controller.plugin.settingsPage {

                    settingsPage.makeView()

                } else {

                    Text("No SettingsPage registered.")
                        .foregroundStyle(.secondary)
                        .padding(16)

                }

            }
            .frame(minWidth: 380)

        }

    }

    @ViewBuilder
    private var activeTierView: some View {

        if let activity = controller.activeActivity {

            switch controller.tier {
            case .compact:
                HStack {
                    if let leading = activity.compactLeading { leading.makeView() }
                    Spacer()
                    if let trailing = activity.compactTrailing { trailing.makeView() }
                }
                .padding(.horizontal, 16)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            case .banner:
                if let banner = activity.banner {

                    banner.makeView()

                }

            case .expanded:
                if let expanded = activity.expanded {

                    expanded.makeView()

                }
            }

        } else {

            Text("Extension inactive (subscriptions disconnected)")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.top, 40)

        }

    }

}
