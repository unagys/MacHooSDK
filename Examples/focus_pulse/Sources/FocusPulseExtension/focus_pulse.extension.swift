import Darwin
import Foundation
import MacHooSDK
import SwiftUI

// MARK: - Build & SDK Identity

/// Reports build-variant metadata and runtime `MacHooSDK` identity witnesses from inside `FocusPulseExtension`.
///
/// The harness compares `sdkTypeWitnesses()` against its own view of `MacHooSDK` to prove that only
/// a single copy of `MacHooSDK` type metadata and globals exists in the process.
public struct FocusPulseBuildIdentity: Sendable, Hashable, Codable {

    /// Extension library module name.
    public let moduleName: String

    /// Semantic version declared by `FocusPulsePlugin.manifest`.
    public let extensionVersion: String

    /// Human-readable control variant label that changes when editing the visible control.
    public let controlVariantLabel: String

    /// Default accent hex rendered by this revision.
    public let defaultAccentHex: String

    /// Incrementing sample revision tag for before/after rebuild verification.
    public let controlRevision: Int

    /// Active compiled build identity of `FocusPulseExtension`.
    public static let current = FocusPulseBuildIdentity(
        moduleName: "FocusPulseExtension",
        extensionVersion: "1.0.0",
        controlVariantLabel: "rev1 · ca-pulse-meter",
        defaultAccentHex: FocusPulseSettings.default.accentHex,
        controlRevision: 1
    )

    /// Captures runtime pointers and owning Mach-O image basenames for core `MacHooSDK` types
    /// observed from inside `FocusPulseExtension`.
    @MainActor
    public static func captureSDKIdentityWitness() -> FocusPulseSDKIdentityWitness {

        let noopPointer = Unmanaged.passUnretained(DefaultHostCapabilities.noop).toOpaque()
        let noopAddress = String(format: "0x%llx", UInt64(UInt(bitPattern: noopPointer)))

        var dlInfo = Dl_info()
        let symbolImageName: String
        if dladdr(unsafeBitCast(MacHooSDK.self as Any.Type, to: UnsafeRawPointer.self), &dlInfo) != 0,
           let cName = dlInfo.dli_fname
        {

            symbolImageName = URL(fileURLWithPath: String(cString: cName)).lastPathComponent

        } else {

            symbolImageName = "unknown"

        }

        return FocusPulseSDKIdentityWitness(
            sdkVersion: MacHooSDK.version,
            noopCapabilitiesAddress: noopAddress,
            registryTypeID: String(describing: ObjectIdentifier(MacHooRegistry.self)),
            environmentTypeID: String(describing: ObjectIdentifier(HostEnvironmentInfo.self)),
            errorTypeID: String(describing: ObjectIdentifier(MacHooError.self)),
            settingsPageTypeID: String(describing: ObjectIdentifier(SettingsPage.self)),
            sdkMetadataImageName: symbolImageName
        )

    }

}

/// Captures comparable runtime addresses and `ObjectIdentifier` strings for `MacHooSDK` symbols.
public struct FocusPulseSDKIdentityWitness: Sendable, Hashable, Codable {

    /// `MacHooSDK.version` observed by the caller's module.
    public let sdkVersion: String

    /// Hex pointer address of `DefaultHostCapabilities.noop`.
    public let noopCapabilitiesAddress: String

    /// Stringified `ObjectIdentifier` of `MacHooRegistry.self`.
    public let registryTypeID: String

    /// Stringified `ObjectIdentifier` of `HostEnvironmentInfo.self`.
    public let environmentTypeID: String

    /// Stringified `ObjectIdentifier` of `MacHooError.self`.
    public let errorTypeID: String

    /// Stringified `ObjectIdentifier` of `SettingsPage.self`.
    public let settingsPageTypeID: String

    /// Basename of the Mach-O image owning `MacHooSDK` metadata according to `dladdr`.
    public let sdkMetadataImageName: String

    /// Creates a witness snapshot.
    public init(
        sdkVersion: String,
        noopCapabilitiesAddress: String,
        registryTypeID: String,
        environmentTypeID: String,
        errorTypeID: String,
        settingsPageTypeID: String,
        sdkMetadataImageName: String
    ) {

        self.sdkVersion              = sdkVersion
        self.noopCapabilitiesAddress = noopCapabilitiesAddress
        self.registryTypeID          = registryTypeID
        self.environmentTypeID       = environmentTypeID
        self.errorTypeID             = errorTypeID
        self.settingsPageTypeID      = settingsPageTypeID
        self.sdkMetadataImageName    = sdkMetadataImageName

    }

}

// MARK: - FocusPulse Plugin

/// Standalone reference developer fixture built on public `MacHooSDK` APIs.
///
/// Demonstrates custom native SwiftUI controls with discrete motion and Reduced Motion adaptation,
/// validated native Settings persisted in `PluginStorage`, push-only `MacHooSignal` subscriptions,
/// permission/error handling, state restoration, and deterministic subscription cancellation on teardown.
@MainActor
public final class FocusPulsePlugin: MacHooPlugin {

    // MARK: - Constants

    /// Reverse-DNS identifier for the `FocusPulse` sample extension.
    public static let pluginID = "dev.machoo.example.focus-pulse"

    /// Activity identifier published for the primary notch and island surface.
    public static let activityID = "focus-pulse"

    // MARK: - Properties

    /// Static metadata and capability permissions declared by `FocusPulse`.
    public let manifest = PluginManifest(
        id: FocusPulsePlugin.pluginID,
        name: "FocusPulse",
        version: FocusPulseBuildIdentity.current.extensionVersion,
        summary: "Standalone developer fixture exercising custom SwiftUI motion, validated Settings, and cancellable typed services.",
        category: .productivity,
        symbolName: "waveform.path.ecg",
        requiredPermissions: [.focus, .activeApp, .systemEvents]
    )

    /// Build identity reported by this compiled `FocusPulseExtension` library.
    public let buildIdentity: FocusPulseBuildIdentity = .current

    /// Shared observable state consumed by SwiftUI surfaces, Settings, and tests.
    public let state = FocusPulseState()

    /// Typed push service client owning `MacHooSubscription` lifetimes.
    public let serviceClient = FocusPulseServiceClient()

    /// Weak reference to the active host context for interactive Settings and view callbacks.
    private weak var activeContext: (any MacHooHostContext)?

    /// Tracks whether the plugin is currently active (`activate` completed and `deactivate` has not started).
    private var isActive = false

    /// Monotonic generation bumped on every activation and deactivation to fence async actions.
    private var activationGeneration: UInt64 = 0

    // MARK: - Lifecycle

    /// Creates a new `FocusPulsePlugin` instance ready for registration in a host or test harness.
    public init() {}

    // MARK: - Commands, Shortcuts, Settings & Backup

    /// Keyboard shortcuts offered by `FocusPulse`.
    public var shortcuts: [ShortcutDescriptor] {

        [
            ShortcutDescriptor(
                id: "pulse",
                title: "Trigger Focus Pulse",
                key: "f",
                modifiers: [.control, .option]
            )
        ]

    }

    /// Command palette entries exposed by `FocusPulse`.
    public var commands: [PluginCommand] {

        [
            PluginCommand(
                id: "pulse",
                title: "Trigger Focus Pulse",
                subtitle: "Record a focus beat and refresh live surface feedback",
                symbolName: "waveform.path.ecg",
                defaultShortcut: shortcuts.first
            ),
            PluginCommand(
                id: "toggleSession",
                title: "Pause or Resume FocusPulse",
                symbolName: "playpause"
            ),
            PluginCommand(
                id: "toggleStayAwake",
                title: "Toggle Stay Awake Assertion",
                symbolName: "sun.max"
            )
        ]

    }

    /// Native SwiftUI Settings page with inline validation and `PluginStorage` persistence.
    public var settingsPage: SettingsPage? {

        SettingsPage(
            id: manifest.id,
            title: manifest.name,
            subtitle: "Cadence, duration validation, and simulated service preferences",
            symbolName: "waveform.path.ecg",
            category: .productivity
        ) { [weak self] in
            if let self {

                FocusPulseSettingsView(
                    state: self.state,
                    onApply: { draft in
                        self.applySettingsDraft(draft)
                    },
                    onReset: {
                        self.resetSettingsToDefault()
                    }
                )

            } else {

                Text("FocusPulse is inactive.")

            }
        }

    }

    /// Declares every portable preference key owned by `FocusPulse`.
    public var backupSchema: PluginBackupSchema {

        FocusPulseSettings.backupSchema

    }

    // MARK: - MacHooPlugin Lifecycle

    /// Restores persisted settings and runtime state, ingests initial capability snapshots, connects
    /// push-only subscriptions, and publishes the initial `NotchActivity`.
    ///
    /// - Parameter context: Host context scoped to `manifest.id`.
    /// - Throws: Any validation or publishing error returned by `context.publish(_:)`.
    public func activate(in context: any MacHooHostContext) async throws {

        activationGeneration &+= 1
        let activeGen          = activationGeneration
        isActive               = true
        activeContext          = context
        state.isStorageBound   = true

        let loaded             = FocusPulseSettingsStore.load(from: context.storage)
        state.settings         = loaded.settings
        state.selectedCadence  = loaded.settings.cadence
        state.didRestoreSettings = loaded.restoredFromStorage

        if let storedSnapshot = try? context.storage.value(
            forKey: FocusPulseSettings.StorageKey.runtimeSnapshot,
            as: FocusPulseReloadSnapshot.self
        ) {

            state.applyReloadSnapshot(storedSnapshot)

        } else {

            state.phase                     = .ready
            state.pulseCount                = 0
            state.didRestoreSessionSnapshot = false
            state.didRestoreState           = loaded.restoredFromStorage

        }

        serviceClient.connect(in: context, state: state) { [weak self] in
            guard let self,
                  self.isActive,
                  self.activationGeneration == activeGen,
                  let context = self.activeContext
            else { return }
            try? self.publishActivity(in: context)
        }

        if let warning = loaded.warning {

            state.recordFeedback(actionID: "activate", outcome: .info, message: warning)

        } else if state.didRestoreSessionSnapshot {

            state.recordFeedback(
                actionID: "activate",
                outcome: .info,
                message: "Restored session (\(state.settings.sessionLabel), \(state.pulseCount) pulses)"
            )

        } else if state.didRestoreSettings {

            state.recordFeedback(
                actionID: "activate",
                outcome: .info,
                message: "Loaded saved settings (\(state.settings.sessionLabel))"
            )

        } else {

            state.recordFeedback(
                actionID: "activate",
                outcome: .succeeded,
                message: "Initial snapshot loaded (\(state.telemetrySummaryLine))"
            )

        }

        try publishActivity(in: context)

    }

    /// Persists the latest session snapshot, cancels every `MacHooSubscription`, releases any held
    /// stay-awake assertion, and detaches from the host context.
    public func deactivate() async {

        activationGeneration &+= 1
        let deactivationGen  = activationGeneration
        isActive             = false

        let snapshotContext  = activeContext
        activeContext        = nil
        state.isStorageBound = false

        if let snapshotContext {

            try? snapshotContext.storage.set(
                state.makeReloadSnapshot(),
                forKey: FocusPulseSettings.StorageKey.runtimeSnapshot
            )

        }

        await serviceClient.tearDown(state: state)

        guard !isActive, activationGeneration == deactivationGen else { return }
        state.phase = .idle
        state.recordFeedback(
            actionID: "deactivate",
            outcome: .info,
            message: "Subscriptions disconnected cleanly"
        )

    }

    // MARK: - Actions

    /// Schedules an interactive UI action fenced to the current active lifecycle generation.
    ///
    /// If deactivation or re-activation occurs before the queued task executes, the stale action is
    /// dropped without rebinding context or mutating state.
    public func enqueueUIAction(_ actionID: String, parameters: [String: String] = [:]) {

        guard isActive, let boundContext = activeContext else { return }
        let capturedGeneration = activationGeneration
        let payload = PluginAction(
            pluginID: FocusPulsePlugin.pluginID,
            actionID: actionID,
            activityID: FocusPulsePlugin.activityID,
            parameters: parameters
        )

        Task { @MainActor [weak self] in
            guard let self,
                  self.isActive,
                  self.activationGeneration == capturedGeneration,
                  let currentContext = self.activeContext,
                  currentContext === boundContext
            else { return }
            try? await self.handleAction(payload, in: currentContext)
        }

    }

    /// Routes interactive control, command palette, and harness actions.
    ///
    /// Actions arriving while inactive or during a suspended `deactivate()` are ignored without
    /// rebinding `activeContext` or reconnecting subscriptions.
    ///
    /// - Parameters:
    ///   - action: Incoming `PluginAction` identifying the requested operation and parameters.
    ///   - context: Host context used for storage, capability calls, outbound dispatch, and publishing.
    /// - Throws: Rethrows critical publishing failures while translating capability denials and
    ///   validation rejections into structured observable state and feedback.
    public func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        // Never rebind `activeContext` from an action; reject actions arriving after deactivation starts.
        guard isActive, let boundContext = activeContext, boundContext === context else {
            return
        }
        let expectedGeneration = activationGeneration

        switch action.actionID {
        case "pulse":
            try await handlePulseAction(in: boundContext, expectedGeneration: expectedGeneration)

        case "toggleSession":
            handleToggleSession(in: boundContext)

        case "setCadence":
            handleSelectCadence(rawValue: action.parameters["cadence"], in: boundContext)

        case "toggleStayAwake":
            await handleToggleStayAwake(in: boundContext, expectedGeneration: expectedGeneration)

        case "applySettings":
            handleApplySettingsAction(parameters: action.parameters)

        case "resetSettings":
            _ = resetSettingsToDefault()

        case "recover":
            handleRecovery(in: boundContext, expectedGeneration: expectedGeneration)

        default:
            state.recordFeedback(
                actionID: action.actionID,
                outcome: .failed,
                message: "Unsupported action '\(action.actionID)'."
            )
        }

        // Fence against deactivation or hot-swap that occurred while an async action suspended.
        guard isActive, activationGeneration == expectedGeneration, activeContext === boundContext else { return }
        try publishActivity(in: boundContext)

    }

    // MARK: - Hot Reload

    /// Captures ephemeral session state before a reload swap.
    public func captureReloadState() -> Data? {

        try? JSONEncoder().encode(state.makeReloadSnapshot())

    }

    /// Restores ephemeral session state from a prior instance and republishes the updated activity.
    public func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

        guard isActive, let boundContext = activeContext, boundContext === context else { return }
        guard let snapshot = try? JSONDecoder().decode(FocusPulseReloadSnapshot.self, from: data) else {

            return

        }

        state.applyReloadSnapshot(snapshot)
        state.recordFeedback(
            actionID: "restoreReloadState",
            outcome: .succeeded,
            message: "Restored \(snapshot.pulseCount) pulses (\(snapshot.cadence.displayName))"
        )
        try? boundContext.storage.set(snapshot, forKey: FocusPulseSettings.StorageKey.runtimeSnapshot)
        try? publishActivity(in: boundContext)

    }

    // MARK: - Direct Settings API

    /// Validates and persists a draft `FocusPulseSettings`, updating live state only when bound
    /// to an active host context and durable persistence succeeds.
    ///
    /// - Parameter draft: Candidate settings edited in the native Settings pane.
    /// - Returns: `.success` with the normalized saved settings, or `.failure` with structured issues.
    @discardableResult
    public func applySettingsDraft(
        _ draft: FocusPulseSettings
    ) -> Result<FocusPulseSettings, FocusPulseSettingsValidationError> {

        guard let context = activeContext else {

            let issue = FocusPulseValidationIssue(
                field: .sessionLabel,
                code: "pluginInactive",
                message: "FocusPulse is inactive; enable the extension before saving settings."
            )
            state.lastValidationIssues = [issue]
            state.recordFeedback(
                actionID: "applySettings",
                outcome: .failed,
                message: issue.message
            )
            return .failure(FocusPulseSettingsValidationError(issues: [issue]))

        }

        do {

            let validated = try FocusPulseSettingsStore.save(draft, to: context.storage)

            state.settings             = validated
            state.selectedCadence      = validated.cadence
            state.lastValidationIssues = []

            let haptic = serviceClient.playHapticIfEnabled(.subtle, in: context, state: state)
            state.recordFeedback(
                actionID: "applySettings",
                outcome: .succeeded,
                message: "Saved '\(validated.sessionLabel)' (\(validated.targetMinutes)m / \(validated.cooldownMinutes)m)",
                hapticStyle: haptic
            )

            try? publishActivity(in: context)
            return .success(validated)

        } catch let validationError as FocusPulseSettingsValidationError {

            state.lastValidationIssues = validationError.issues
            let haptic = serviceClient.playHapticIfEnabled(.error, in: context, state: state)
            state.recordFeedback(
                actionID: "applySettings",
                outcome: .failed,
                message: validationError.localizedDescription,
                hapticStyle: haptic
            )
            return .failure(validationError)

        } catch {

            let issue = FocusPulseValidationIssue(
                field: .sessionLabel,
                code: "storageError",
                message: error.localizedDescription
            )
            state.lastValidationIssues = [issue]
            let haptic = serviceClient.playHapticIfEnabled(.error, in: context, state: state)
            state.recordFeedback(
                actionID: "applySettings",
                outcome: .failed,
                message: error.localizedDescription,
                hapticStyle: haptic
            )
            return .failure(FocusPulseSettingsValidationError(issues: [issue]))

        }

    }

    /// Restores `FocusPulseSettings.default` and persists it before updating observable state.
    ///
    /// - Returns: `.success` with default settings once persisted, or `.failure` if inactive or storage fails.
    @discardableResult
    public func resetSettingsToDefault() -> Result<FocusPulseSettings, FocusPulseSettingsValidationError> {

        guard let context = activeContext else {

            let issue = FocusPulseValidationIssue(
                field: .sessionLabel,
                code: "pluginInactive",
                message: "FocusPulse is inactive; enable the extension before resetting settings."
            )
            state.lastValidationIssues = [issue]
            state.recordFeedback(
                actionID: "resetSettings",
                outcome: .failed,
                message: issue.message
            )
            return .failure(FocusPulseSettingsValidationError(issues: [issue]))

        }

        let defaults = FocusPulseSettings.default

        do {

            let persisted = try FocusPulseSettingsStore.save(defaults, to: context.storage)
            state.settings             = persisted
            state.selectedCadence      = persisted.cadence
            state.lastValidationIssues = []
            state.recordFeedback(
                actionID: "resetSettings",
                outcome: .info,
                message: "Settings reset to defaults"
            )
            try? publishActivity(in: context)
            return .success(persisted)

        } catch {

            let issue = FocusPulseValidationIssue(
                field: .sessionLabel,
                code: "storageError",
                message: "Failed to persist default settings: \(error.localizedDescription)"
            )
            state.lastValidationIssues = [issue]
            let haptic = serviceClient.playHapticIfEnabled(.error, in: context, state: state)
            state.recordFeedback(
                actionID: "resetSettings",
                outcome: .failed,
                message: issue.message,
                hapticStyle: haptic
            )
            return .failure(FocusPulseSettingsValidationError(issues: [issue]))

        }

    }

    // MARK: - Private Action Handlers

    private func handlePulseAction(
        in context: any MacHooHostContext,
        expectedGeneration: UInt64
    ) async throws {

        state.phase              = .pulsing
        state.pulseCount        += 1
        state.pulseBeatRevision &+= 1

        let haptic = serviceClient.playHapticIfEnabled(.success, in: context, state: state)

        do {

            try await context.dispatch(
                PluginAction(
                    pluginID: manifest.id,
                    actionID: "pulseCommitted",
                    activityID: Self.activityID,
                    parameters: [
                        "pulseCount": String(state.pulseCount),
                        "cadence": state.selectedCadence.rawValue
                    ]
                )
            )
            guard activationGeneration == expectedGeneration, activeContext === context else { return }
            try? context.storage.set(
                state.makeReloadSnapshot(),
                forKey: FocusPulseSettings.StorageKey.runtimeSnapshot
            )
            state.recordFeedback(
                actionID: "pulse",
                outcome: .succeeded,
                message: "Pulse #\(state.pulseCount) recorded (\(state.selectedCadence.displayName))",
                hapticStyle: haptic
            )

        } catch let serviceError as FocusPulseServiceError {

            guard activationGeneration == expectedGeneration, activeContext === context else { return }
            handleServiceError(serviceError, actionID: "pulse", in: context)

        } catch {

            guard activationGeneration == expectedGeneration, activeContext === context else { return }
            state.phase = .error
            let errHaptic = serviceClient.playHapticIfEnabled(.error, in: context, state: state)
            state.recordFeedback(
                actionID: "pulse",
                outcome: .failed,
                message: "Dispatch failed: \(error.localizedDescription)",
                hapticStyle: errHaptic
            )

        }

    }

    private func handleToggleSession(in context: any MacHooHostContext) {

        state.phase = state.phase == .pulsing ? .paused : .pulsing
        let haptic = serviceClient.playHapticIfEnabled(.subtle, in: context, state: state)
        try? context.storage.set(
            state.makeReloadSnapshot(),
            forKey: FocusPulseSettings.StorageKey.runtimeSnapshot
        )
        state.recordFeedback(
            actionID: "toggleSession",
            outcome: .succeeded,
            message: state.phase == .pulsing ? "FocusPulse resumed" : "FocusPulse paused",
            hapticStyle: haptic
        )

    }

    private func handleSelectCadence(rawValue: String?, in context: any MacHooHostContext) {

        guard let rawValue, let cadence = FocusCadence(rawValue: rawValue) else {

            let haptic = serviceClient.playHapticIfEnabled(.warning, in: context, state: state)
            state.recordFeedback(
                actionID: "setCadence",
                outcome: .failed,
                message: "Unknown cadence '\(rawValue ?? "")'.",
                hapticStyle: haptic
            )
            return

        }

        state.selectedCadence = cadence
        let haptic = serviceClient.playHapticIfEnabled(.subtle, in: context, state: state)
        try? context.storage.set(
            state.makeReloadSnapshot(),
            forKey: FocusPulseSettings.StorageKey.runtimeSnapshot
        )
        state.recordFeedback(
            actionID: "setCadence",
            outcome: .succeeded,
            message: "Cadence set to \(cadence.displayName)",
            hapticStyle: haptic
        )

    }

    private func handleToggleStayAwake(
        in context: any MacHooHostContext,
        expectedGeneration: UInt64
    ) async {

        let reason = "\(state.settings.sessionLabel) (\(state.selectedCadence.displayName))"

        do {

            let outcome = try await serviceClient.toggleStayAwake(
                reason: reason,
                in: context,
                state: state
            )
            // Ignore late completion if the extension was deactivated or hot-swapped mid-await.
            guard outcome != .ignored,
                  isActive,
                  activationGeneration == expectedGeneration,
                  activeContext === context
            else {
                return
            }

            let haptic = serviceClient.playHapticIfEnabled(.success, in: context, state: state)
            try? context.storage.set(
                state.makeReloadSnapshot(),
                forKey: FocusPulseSettings.StorageKey.runtimeSnapshot
            )
            state.recordFeedback(
                actionID: "toggleStayAwake",
                outcome: .succeeded,
                message: outcome == .acquired ? "Stay-awake assertion active" : "Stay-awake assertion released",
                hapticStyle: haptic
            )

        } catch let serviceError as FocusPulseServiceError {

            guard isActive, activationGeneration == expectedGeneration, activeContext === context else { return }
            handleServiceError(serviceError, actionID: "toggleStayAwake", in: context)

        } catch {

            guard isActive, activationGeneration == expectedGeneration, activeContext === context else { return }
            state.phase = .error
            let haptic = serviceClient.playHapticIfEnabled(.error, in: context, state: state)
            state.recordFeedback(
                actionID: "toggleStayAwake",
                outcome: .failed,
                message: "Stay-awake failed: \(error.localizedDescription)",
                hapticStyle: haptic
            )

        }

    }

    private func handleApplySettingsAction(parameters: [String: String]) {

        var candidate = state.settings

        if let label = parameters["sessionLabel"] { candidate.sessionLabel = label }
        if let target = parameters["targetMinutes"].flatMap(Int.init) { candidate.targetMinutes = target }
        if let cooldown = parameters["cooldownMinutes"].flatMap(Int.init) { candidate.cooldownMinutes = cooldown }
        if let cadenceRaw = parameters["cadence"], let cadence = FocusCadence(rawValue: cadenceRaw) {
            candidate.cadence = cadence
        }
        if let autoPause = parameters["autoPauseOnLowPower"].flatMap(Bool.init) {
            candidate.autoPauseOnLowPower = autoPause
        }
        if let haptics = parameters["hapticsEnabled"].flatMap(Bool.init) {
            candidate.hapticsEnabled = haptics
        }
        if let hex = parameters["accentHex"] { candidate.accentHex = hex }

        _ = applySettingsDraft(candidate)

    }

    private func handleRecovery(
        in context: any MacHooHostContext,
        expectedGeneration: UInt64
    ) {

        guard isActive, activationGeneration == expectedGeneration, activeContext === context else { return }

        state.phase = state.pulseCount > 0 ? .pulsing : .ready
        // Confirmed grants for the same provider stay owned across recovery so teardown releases them;
        // unconfirmed/denied assertions remain rejected by `FocusPulseStayAwakeCoordinator`.
        serviceClient.connect(in: context, state: state, adoptHostAssertion: true) { [weak self] in
            guard let self,
                  self.isActive,
                  self.activationGeneration == expectedGeneration,
                  let context = self.activeContext
            else { return }
            try? self.publishActivity(in: context)
        }
        let haptic = serviceClient.playHapticIfEnabled(.subtle, in: context, state: state)
        state.recordFeedback(
            actionID: "recover",
            outcome: .succeeded,
            message: "Recovered service connection",
            hapticStyle: haptic
        )

    }

    private func handleServiceError(
        _ error: FocusPulseServiceError,
        actionID: String,
        in context: any MacHooHostContext
    ) {

        switch error {
        case .permissionDenied(_, let reason):
            state.phase = .denied
            let haptic = serviceClient.playHapticIfEnabled(.warning, in: context, state: state)
            state.recordFeedback(
                actionID: actionID,
                outcome: .denied,
                message: "Permission denied: \(reason)",
                hapticStyle: haptic
            )
        case .capabilityUnavailable(_, let reason):
            state.phase = .error
            let haptic = serviceClient.playHapticIfEnabled(.error, in: context, state: state)
            state.recordFeedback(
                actionID: actionID,
                outcome: .failed,
                message: "Service error: \(reason)",
                hapticStyle: haptic
            )
        }

    }

    // MARK: - Activity Publishing

    private func publishActivity(in context: any MacHooHostContext) throws {

        let badge = switch state.phase {
        case .denied: "DENY"
        case .error:  "ERR"
        default:      "P\(state.pulseCount)"
        }

        let content = NotchContent(
            title: state.settings.sessionLabel,
            subtitle: state.phase == .denied || state.phase == .error
                ? state.feedback.message
                : state.telemetrySummaryLine,
            symbolName: state.selectedCadence.symbolName,
            badgeText: badge,
            progress: state.visualProgress,
            accentHex: state.settings.accentHex,
            actions: [
                NotchContentAction(id: "pulse", title: "Pulse", symbolName: "waveform.path.ecg", role: .primary),
                NotchContentAction(
                    id: "toggleSession",
                    title: state.phase == .pulsing ? "Pause" : "Resume",
                    role: .standard
                )
            ]
        )

        let pluginRef           = self
        let stateRef            = state
        let variant             = buildIdentity.controlVariantLabel
        let publishedGeneration = activationGeneration
        let route: @MainActor (String, [String: String]) -> Void = { [weak pluginRef] actionID, params in
            guard let pluginRef,
                  pluginRef.isActive,
                  pluginRef.activationGeneration == publishedGeneration
            else { return }
            pluginRef.enqueueUIAction(actionID, parameters: params)
        }

        let activity = NotchActivity(
            id: Self.activityID,
            pluginID: manifest.id,
            priority: state.phase == .pulsing ? .high : .normal,
            style: state.phase == .denied || state.phase == .error ? .alert : .accent,
            state: state.phase.notchActivityState,
            cameraCutoutLayout: .flankCamera,
            content: content,
            metadata: [
                "cadence": state.selectedCadence.rawValue,
                "variant": variant,
                "pulseCount": String(state.pulseCount)
            ]
        )
        .compactLeading { FocusPulseCompactLeadingView(state: stateRef) }
        .compactTrailing { FocusPulseCompactTrailingView(state: stateRef) }
        .banner {
            FocusPulseBannerView(state: stateRef) { actionID in
                route(actionID, [:])
            }
        }
        .expanded {
            FocusPulseCardView(state: stateRef, variantLabel: variant) { actionID, params in
                route(actionID, params)
            }
        }

        try context.publish(activity)

    }

}
