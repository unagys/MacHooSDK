import Foundation
import MacHooSDK
import Observation

// MARK: - Cadence

/// Defines the focus cadence presets exposed by the interactive `FocusPulse` control.
public enum FocusCadence: String, CaseIterable, Sendable, Hashable, Codable, Identifiable {

    /// Low-intensity steady breathing cadence suited for reading and review.
    case calm

    /// Balanced work cadence suited for ordinary coding and writing blocks.
    case steady

    /// High-focus sprint cadence with stronger visual emphasis.
    case deep

    // MARK: - Identifiable

    /// Returns the stable cadence identifier matching `rawValue`.
    public var id: String { rawValue }

    // MARK: - Presentation Metadata

    /// Returns the short user-facing title for segmented controls and Settings pickers.
    public var displayName: String {

        switch self {
        case .calm:   "Calm"
        case .steady: "Steady"
        case .deep:   "Deep"
        }

    }

    /// Returns the SF Symbol paired with this cadence preset.
    public var symbolName: String {

        switch self {
        case .calm:   "wind"
        case .steady: "waveform.path.ecg"
        case .deep:   "bolt.fill"
        }

    }

    /// Returns the normalized visual intensity in `0.0...1.0` used by the pulse meter control.
    public var normalizedIntensity: Double {

        switch self {
        case .calm:   0.36
        case .steady: 0.68
        case .deep:   1.00
        }

    }

    /// Returns the recommended target focus duration in minutes when applying preset guidance.
    public var suggestedMinutes: Int {

        switch self {
        case .calm:   20
        case .steady: 25
        case .deep:   45
        }

    }

}

// MARK: - Phase

/// Represents the finite session lifecycle phase rendered by `FocusPulse`.
public enum FocusPulsePhase: String, CaseIterable, Sendable, Hashable, Codable {

    /// Registered but not yet activated.
    case idle

    /// Activated with initial snapshot loaded and ready to begin pulsing.
    case ready

    /// Actively tracking a focus pulse session.
    case pulsing

    /// Temporarily paused by user input or Low Power Mode automation.
    case paused

    /// Blocked by a denied capability permission until the user or host grants access.
    case denied

    /// Encountered a recoverable capability or transport failure.
    case error

    /// Returns the concise status label shown in compact and expanded views.
    public var statusLabel: String {

        switch self {
        case .idle:    "Idle"
        case .ready:   "Ready"
        case .pulsing: "Pulsing"
        case .paused:  "Paused"
        case .denied:  "Denied"
        case .error:   "Error"
        }

    }

    /// Maps the extension phase to the corresponding `NotchActivityState`.
    public var notchActivityState: NotchActivityState {

        switch self {
        case .idle:            .dismissed
        case .ready, .paused:  .paused
        case .pulsing:         .active
        case .denied, .error:  .paused
        }

    }

}

// MARK: - Action Feedback

/// Classifies the outcome of a user or host-triggered extension action.
public enum FocusFeedbackOutcome: String, Sendable, Hashable, Codable {

    /// The action completed and state updated normally.
    case succeeded

    /// The action was blocked by missing or revoked capability permission.
    case denied

    /// The action failed validation or encountered a service error.
    case failed

    /// An informational system notice such as restoration or automatic pause.
    case info

}

/// Records the latest observable feedback from an extension interaction or capability call.
public struct FocusPulseFeedback: Sendable, Hashable, Codable {

    /// The identifier of the action or lifecycle step that produced this feedback.
    public let actionID: String

    /// The classification of the feedback result.
    public let outcome: FocusFeedbackOutcome

    /// The concise human-readable explanation surfaced in the control bar and diagnostics.
    public let message: String

    /// The haptic feedback style requested for this interaction, if any.
    public let hapticStyle: HapticFeedbackStyle?

    /// A monotonically increasing sequence counter used to drive deterministic feedback transitions.
    public let revision: UInt64

    /// Creates an action feedback record.
    ///
    /// - Parameters:
    ///   - actionID: Action or lifecycle step identifier.
    ///   - outcome: Outcome classification.
    ///   - message: Concise user-facing feedback message.
    ///   - hapticStyle: Optional haptic style played for the action.
    ///   - revision: Monotonic feedback sequence number.
    public init(
        actionID: String,
        outcome: FocusFeedbackOutcome,
        message: String,
        hapticStyle: HapticFeedbackStyle? = nil,
        revision: UInt64
    ) {

        self.actionID    = actionID
        self.outcome     = outcome
        self.message     = message
        self.hapticStyle = hapticStyle
        self.revision    = revision

    }

}

// MARK: - Service Telemetry Snapshot

/// Summarizes the latest state pushed from host-mediated typed capabilities.
public struct FocusServiceTelemetry: Sendable, Hashable, Codable {

    /// Indicates whether an initial snapshot has been read on activation.
    public var hasInitialSnapshot: Bool

    /// Indicates whether macOS Focus or Do Not Disturb is active.
    public var focusActive: Bool

    /// Displays the active Focus mode name, or `"Off"` when inactive.
    public var focusName: String

    /// Displays the SF Symbol name for the active Focus mode.
    public var focusSymbolName: String

    /// Displays the frontmost application name reported by `ActiveAppCapability`.
    public var activeAppName: String

    /// Records the frontmost application bundle identifier, if available.
    public var activeAppBundleID: String?

    /// Stores the latest host battery percentage (`0...100`), if reported.
    public var batteryPercentage: Int?

    /// Indicates whether the host is connected to external power.
    public var isCharging: Bool

    /// Indicates whether macOS Low Power Mode is active.
    public var isLowPowerMode: Bool

    /// Indicates whether the host reports display sleep.
    public var isDisplayAsleep: Bool

    /// Indicates whether this extension currently holds a host-managed stay-awake assertion.
    public var stayAwakeActive: Bool

    /// Counts live push updates delivered after initial snapshot ingestion.
    public var receivedUpdateCount: Int

    /// Counts live Focus push deliveries observed by this subscriber.
    public var focusUpdateCount: Int

    /// Counts live Active App push deliveries observed by this subscriber.
    public var activeAppUpdateCount: Int

    /// Counts live Battery push deliveries observed by this subscriber.
    public var batteryUpdateCount: Int

    /// Counts live Display Sleep/Wake push deliveries observed by this subscriber.
    public var displaySleepUpdateCount: Int

    /// Creates a telemetry snapshot initialized to safe defaults.
    public init(
        hasInitialSnapshot: Bool = false,
        focusActive: Bool = false,
        focusName: String = "Off",
        focusSymbolName: String = "moon",
        activeAppName: String = "Unknown",
        activeAppBundleID: String? = nil,
        batteryPercentage: Int? = nil,
        isCharging: Bool = false,
        isLowPowerMode: Bool = false,
        isDisplayAsleep: Bool = false,
        stayAwakeActive: Bool = false,
        receivedUpdateCount: Int = 0,
        focusUpdateCount: Int = 0,
        activeAppUpdateCount: Int = 0,
        batteryUpdateCount: Int = 0,
        displaySleepUpdateCount: Int = 0
    ) {

        self.hasInitialSnapshot      = hasInitialSnapshot
        self.focusActive             = focusActive
        self.focusName               = focusName
        self.focusSymbolName         = focusSymbolName
        self.activeAppName           = activeAppName
        self.activeAppBundleID       = activeAppBundleID
        self.batteryPercentage       = batteryPercentage
        self.isCharging              = isCharging
        self.isLowPowerMode          = isLowPowerMode
        self.isDisplayAsleep         = isDisplayAsleep
        self.stayAwakeActive         = stayAwakeActive
        self.receivedUpdateCount     = receivedUpdateCount
        self.focusUpdateCount        = focusUpdateCount
        self.activeAppUpdateCount    = activeAppUpdateCount
        self.batteryUpdateCount      = batteryUpdateCount
        self.displaySleepUpdateCount = displaySleepUpdateCount

    }

}

// MARK: - Reload & Persistence Envelope

/// Encodes ephemeral runtime state preserved across reload swaps and harness restarts.
public struct FocusPulseReloadSnapshot: Sendable, Hashable, Codable {

    /// Schema version for forward-compatible decoding.
    public let schemaVersion: Int

    /// Current session phase at capture time.
    public let phase: FocusPulsePhase

    /// Selected cadence preset at capture time.
    public let cadence: FocusCadence

    /// Accumulated pulse trigger count.
    public let pulseCount: Int

    /// Whether a stay-awake assertion was requested before reload.
    public let stayAwakeRequested: Bool

    /// Creates a reload state snapshot.
    public init(
        schemaVersion: Int = 1,
        phase: FocusPulsePhase,
        cadence: FocusCadence,
        pulseCount: Int,
        stayAwakeRequested: Bool
    ) {

        self.schemaVersion      = schemaVersion
        self.phase              = phase
        self.cadence            = cadence
        self.pulseCount         = pulseCount
        self.stayAwakeRequested = stayAwakeRequested

    }

}

/// Captures every persisted runtime-session and settings field for strict restoration comparisons.
///
/// Tracks runtime `cadence` (`selectedCadence`) separately from persisted `settingsCadence`
/// (`settings.cadence`) along with `autoPauseOnLowPower` and `hapticsEnabled` so any single-field
/// drift across restarts is detected deterministically.
public struct FocusPulseRestorationSnapshot: Sendable, Hashable, Codable {

    /// Accumulated pulse count in the session snapshot.
    public let pulseCount: Int

    /// Normalized session phase (`ready`, `pulsing`, `paused`, etc.).
    public let phase: String

    /// Active runtime cadence (`state.selectedCadence.rawValue`).
    public let cadence: String

    /// Persisted session label (`settings.sessionLabel`).
    public let sessionLabel: String

    /// Persisted target duration in minutes (`settings.targetMinutes`).
    public let targetMinutes: Int

    /// Persisted cooldown duration in minutes (`settings.cooldownMinutes`).
    public let cooldownMinutes: Int

    /// Persisted default cadence preference (`settings.cadence.rawValue`), separate from runtime `cadence`.
    public let settingsCadence: String

    /// Persisted Low Power Mode auto-pause preference (`settings.autoPauseOnLowPower`).
    public let autoPauseOnLowPower: Bool

    /// Persisted tactile feedback preference (`settings.hapticsEnabled`).
    public let hapticsEnabled: Bool

    /// Persisted 6-digit hex accent preference (`settings.accentHex`).
    public let accentHex: String

    /// Creates a complete restoration snapshot across runtime and settings state.
    public init(
        pulseCount: Int,
        phase: String,
        cadence: String,
        sessionLabel: String,
        targetMinutes: Int,
        cooldownMinutes: Int,
        settingsCadence: String,
        autoPauseOnLowPower: Bool,
        hapticsEnabled: Bool,
        accentHex: String
    ) {

        self.pulseCount          = pulseCount
        self.phase               = phase
        self.cadence             = cadence
        self.sessionLabel        = sessionLabel
        self.targetMinutes       = targetMinutes
        self.cooldownMinutes     = cooldownMinutes
        self.settingsCadence     = settingsCadence
        self.autoPauseOnLowPower = autoPauseOnLowPower
        self.hapticsEnabled      = hapticsEnabled
        self.accentHex           = accentHex

    }

    /// Captures all runtime and settings restoration fields from `state`.
    @MainActor
    public static func capture(from state: FocusPulseState) -> FocusPulseRestorationSnapshot {

        let reload = state.makeReloadSnapshot()
        return FocusPulseRestorationSnapshot(
            pulseCount: reload.pulseCount,
            phase: reload.phase.rawValue,
            cadence: reload.cadence.rawValue,
            sessionLabel: state.settings.sessionLabel,
            targetMinutes: state.settings.targetMinutes,
            cooldownMinutes: state.settings.cooldownMinutes,
            settingsCadence: state.settings.cadence.rawValue,
            autoPauseOnLowPower: state.settings.autoPauseOnLowPower,
            hapticsEnabled: state.settings.hapticsEnabled,
            accentHex: state.settings.accentHex
        )

    }

    /// Returns the sorted list of field names whose values differ from `expected`.
    public func mismatchingFields(against expected: FocusPulseRestorationSnapshot) -> [String] {

        var diffs: [String] = []
        if pulseCount != expected.pulseCount { diffs.append("pulseCount") }
        if phase != expected.phase { diffs.append("phase") }
        if cadence != expected.cadence { diffs.append("cadence") }
        if sessionLabel != expected.sessionLabel { diffs.append("sessionLabel") }
        if targetMinutes != expected.targetMinutes { diffs.append("targetMinutes") }
        if cooldownMinutes != expected.cooldownMinutes { diffs.append("cooldownMinutes") }
        if settingsCadence != expected.settingsCadence { diffs.append("settingsCadence") }
        if autoPauseOnLowPower != expected.autoPauseOnLowPower { diffs.append("autoPauseOnLowPower") }
        if hapticsEnabled != expected.hapticsEnabled { diffs.append("hapticsEnabled") }
        if accentHex != expected.accentHex { diffs.append("accentHex") }
        return diffs

    }

}

// MARK: - Shared Observable Extension State

/// Owns all reactive presentation, settings, telemetry, and feedback state for `FocusPulse`.
///
/// Keeping state in a single `@MainActor @Observable` model lets the notch/island views,
/// Settings page, and test assertions read coherent snapshots without duplicate caches.
@MainActor
@Observable
public final class FocusPulseState {

    // MARK: - Properties

    /// Current finite session phase.
    public var phase: FocusPulsePhase = .idle

    /// Active validated settings applied to the extension.
    public var settings: FocusPulseSettings = .default

    /// Currently selected cadence in the interactive control.
    public var selectedCadence: FocusCadence = FocusPulseSettings.default.cadence

    /// Number of pulses committed during the current session.
    public var pulseCount: Int = 0

    /// Monotonic revision incremented on explicit pulse commits to trigger a finite Core Animation beat.
    public var pulseBeatRevision: UInt64 = 0

    /// Latest typed capability telemetry pushed from the host.
    public var telemetry: FocusServiceTelemetry = FocusServiceTelemetry()

    /// Latest user-facing action or error feedback.
    public var feedback: FocusPulseFeedback = FocusPulseFeedback(
        actionID: "init",
        outcome: .info,
        message: "Waiting for host activation",
        revision: 0
    )

    /// Most recent validation issues raised by a rejected settings update, if any.
    public var lastValidationIssues: [FocusPulseValidationIssue] = []

    /// Indicates whether an active host storage context is currently bound for durable writes.
    public var isStorageBound: Bool = false

    /// Indicates whether persisted preferences were restored from `PluginStorage` on activation.
    public var didRestoreSettings: Bool = false

    /// Indicates whether an explicit `FocusPulseReloadSnapshot` was restored on activation or reload.
    public var didRestoreSessionSnapshot: Bool = false

    /// Indicates whether the current session restored persisted settings or a session snapshot.
    public var didRestoreState: Bool = false

    /// Number of currently active `MacHooSubscription` connections owned by the service client.
    public var activeSubscriptionCount: Int = 0

    /// Records whether `deactivate()` cleanly cancelled all subscriptions.
    public var didCancelSubscriptionsOnTeardown: Bool = false

    /// Weakly tracks mounted native Core Animation layer hosts for inspection and teardown cleanup.
    @ObservationIgnored
    public let motionInspector = FocusPulseMotionInspector()

    /// Monotonic counter incremented on each feedback update.
    @ObservationIgnored
    private var nextFeedbackRevision: UInt64 = 0

    // MARK: - Lifecycle

    /// Creates a fresh observable state instance.
    public init() {}

    // MARK: - Derived Values

    /// Returns a normalized progress fraction in `0.0...1.0` reflecting cadence intensity and pulses.
    public var visualProgress: Double {

        let base = selectedCadence.normalizedIntensity * 0.45
        let step = min(Double(pulseCount), 8.0) / 8.0 * 0.55

        return max(0.08, min(1.0, base + step))

    }

    /// Returns a concise one-line status subtitle summarizing live typed service telemetry.
    public var telemetrySummaryLine: String {

        var segments: [String] = []
        segments.append(telemetry.focusActive ? telemetry.focusName : "No Focus")
        segments.append(telemetry.activeAppName)

        if let battery = telemetry.batteryPercentage {

            let suffix = telemetry.isLowPowerMode ? " LPM" : (telemetry.isCharging ? " CHG" : "")
            segments.append("\(battery)%\(suffix)")

        }

        return segments.joined(separator: " · ")

    }

    // MARK: - Mutations

    /// Records a structured feedback update and increments `feedback.revision`.
    ///
    /// - Parameters:
    ///   - actionID: Action or lifecycle step identifier.
    ///   - outcome: Outcome classification.
    ///   - message: Concise human-readable status line.
    ///   - hapticStyle: Optional haptic style performed for the event.
    public func recordFeedback(
        actionID: String,
        outcome: FocusFeedbackOutcome,
        message: String,
        hapticStyle: HapticFeedbackStyle? = nil
    ) {

        nextFeedbackRevision &+= 1
        feedback = FocusPulseFeedback(
            actionID: actionID,
            outcome: outcome,
            message: message,
            hapticStyle: hapticStyle,
            revision: nextFeedbackRevision
        )

    }

    /// Captures the current ephemeral runtime state into a codable snapshot.
    ///
    /// - Returns: A `FocusPulseReloadSnapshot` suitable for `captureReloadState()` or persistence.
    public func makeReloadSnapshot() -> FocusPulseReloadSnapshot {

        FocusPulseReloadSnapshot(
            phase: phase == .idle ? .ready : phase,
            cadence: selectedCadence,
            pulseCount: pulseCount,
            stayAwakeRequested: telemetry.stayAwakeActive
        )

    }

    /// Applies a previously captured reload snapshot back onto the live observable model.
    ///
    /// - Parameter snapshot: Validated reload snapshot captured from a prior session.
    public func applyReloadSnapshot(_ snapshot: FocusPulseReloadSnapshot) {

        phase                     = snapshot.phase
        selectedCadence           = snapshot.cadence
        pulseCount                = max(0, snapshot.pulseCount)
        didRestoreSessionSnapshot = true
        didRestoreState           = true

    }

}
