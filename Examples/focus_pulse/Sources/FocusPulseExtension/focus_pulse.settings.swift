import Foundation
import MacHooSDK
import SwiftUI

// MARK: - Settings Model

/// Holds validated user preferences for `FocusPulse`.
public struct FocusPulseSettings: Sendable, Hashable, Codable {

    // MARK: - Bounds & Storage Keys

    /// Minimum allowed focus target duration in minutes.
    public static let minTargetMinutes = 5

    /// Maximum allowed focus target duration in minutes.
    public static let maxTargetMinutes = 90

    /// Minimum allowed cooldown duration in minutes.
    public static let minCooldownMinutes = 1

    /// Maximum allowed cooldown duration in minutes.
    public static let maxCooldownMinutes = 30

    /// Maximum allowed length for `sessionLabel`.
    public static let maxSessionLabelLength = 32

    /// Scoped `PluginStorage` key names owned by `FocusPulse`.
    public enum StorageKey {

        public static let sessionLabel        = "sessionLabel"
        public static let targetMinutes       = "targetMinutes"
        public static let cooldownMinutes     = "cooldownMinutes"
        public static let cadence             = "cadence"
        public static let autoPauseOnLowPower = "autoPauseOnLowPower"
        public static let hapticsEnabled      = "hapticsEnabled"
        public static let accentHex           = "accentHex"
        public static let runtimeSnapshot     = "runtimeSnapshot"

    }

    /// Portable backup schema matching every persisted setting key.
    public static let backupSchema = PluginBackupSchema(
        boolKeys: [StorageKey.autoPauseOnLowPower, StorageKey.hapticsEnabled],
        intKeys: [StorageKey.targetMinutes, StorageKey.cooldownMinutes],
        stringKeys: [StorageKey.sessionLabel, StorageKey.cadence, StorageKey.accentHex],
        blobKeys: [StorageKey.runtimeSnapshot]
    )

    /// Default valid configuration used on first launch or after reset.
    public static let `default` = FocusPulseSettings(
        sessionLabel: "Deep Work",
        targetMinutes: 25,
        cooldownMinutes: 5,
        cadence: .steady,
        autoPauseOnLowPower: true,
        hapticsEnabled: true,
        accentHex: "#34C759"
    )

    // MARK: - Properties

    /// Short display title for the active focus session.
    public var sessionLabel: String

    /// Target session duration in minutes (`5...90`).
    public var targetMinutes: Int

    /// Cooldown duration in minutes (`1...30`), strictly less than `targetMinutes`.
    public var cooldownMinutes: Int

    /// Default cadence preset selected when a session starts.
    public var cadence: FocusCadence

    /// Automatically pauses pulsing when the host reports Low Power Mode.
    public var autoPauseOnLowPower: Bool

    /// Enables host-mediated tactile feedback on control interactions.
    public var hapticsEnabled: Bool

    /// Six-digit RGB hex color tint used for active accents (for example `"#34C759"`).
    public var accentHex: String

    // MARK: - Lifecycle

    /// Creates a settings value without mutating or silently clamping fields so validation can inspect raw drafts.
    public init(
        sessionLabel: String,
        targetMinutes: Int,
        cooldownMinutes: Int,
        cadence: FocusCadence,
        autoPauseOnLowPower: Bool,
        hapticsEnabled: Bool,
        accentHex: String
    ) {

        self.sessionLabel        = sessionLabel
        self.targetMinutes       = targetMinutes
        self.cooldownMinutes     = cooldownMinutes
        self.cadence             = cadence
        self.autoPauseOnLowPower = autoPauseOnLowPower
        self.hapticsEnabled      = hapticsEnabled
        self.accentHex           = accentHex

    }

    // MARK: - Normalization

    /// Returns a normalized copy with trimmed whitespace and canonical uppercase hex prefix.
    public func normalized() -> FocusPulseSettings {

        let trimmedLabel = sessionLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawHex       = accentHex.trimmingCharacters(in: .whitespacesAndNewlines)
        let canonicalHex = rawHex.hasPrefix("#") ? rawHex.uppercased() : "#\(rawHex.uppercased())"

        return FocusPulseSettings(
            sessionLabel: trimmedLabel,
            targetMinutes: targetMinutes,
            cooldownMinutes: cooldownMinutes,
            cadence: cadence,
            autoPauseOnLowPower: autoPauseOnLowPower,
            hapticsEnabled: hapticsEnabled,
            accentHex: canonicalHex
        )

    }

}

// MARK: - Settings Validation

/// Identifies the specific field or cross-field rule that failed validation.
public enum FocusPulseValidationField: String, Sendable, Hashable, Codable {

    case sessionLabel
    case targetMinutes
    case cooldownMinutes
    case accentHex

}

/// Represents a structured, machine-readable validation failure for a candidate `FocusPulseSettings` value.
public struct FocusPulseValidationIssue: Sendable, Hashable, Codable, Identifiable {

    /// Stable identifier combining field and rule code.
    public var id: String { "\(field.rawValue).\(code)" }

    /// The setting field responsible for the failure.
    public let field: FocusPulseValidationField

    /// A short stable rule code suitable for tests and JSON diagnostics.
    public let code: String

    /// A concise human-readable message displayed in the native Settings pane.
    public let message: String

    /// Creates a validation issue descriptor.
    public init(field: FocusPulseValidationField, code: String, message: String) {

        self.field   = field
        self.code    = code
        self.message = message

    }

}

/// Error thrown when attempting to persist or apply an invalid `FocusPulseSettings` draft.
public struct FocusPulseSettingsValidationError: Error, Sendable, Hashable, LocalizedError {

    /// Every validation issue found on the rejected draft.
    public let issues: [FocusPulseValidationIssue]

    /// Creates a validation error wrapping one or more field issues.
    public init(issues: [FocusPulseValidationIssue]) {

        self.issues = issues

    }

    /// Returns a concise semicolon-joined summary of every validation failure.
    public var errorDescription: String? {

        issues.map(\.message).joined(separator: "; ")

    }

}

/// Validates and persists `FocusPulseSettings` against scoped `PluginStorage`.
public enum FocusPulseSettingsStore {

    // MARK: - Validation

    /// Evaluates every field and cross-field invariant on `candidate`.
    ///
    /// - Parameter candidate: Raw or draft settings to inspect.
    /// - Returns: An empty array when valid; otherwise every detected validation issue.
    public static func validate(_ candidate: FocusPulseSettings) -> [FocusPulseValidationIssue] {

        var issues: [FocusPulseValidationIssue] = []

        let trimmedLabel = candidate.sessionLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedLabel.isEmpty {

            issues.append(
                FocusPulseValidationIssue(
                    field: .sessionLabel,
                    code: "empty",
                    message: "Session label must not be empty."
                )
            )

        } else if trimmedLabel.count > FocusPulseSettings.maxSessionLabelLength {

            issues.append(
                FocusPulseValidationIssue(
                    field: .sessionLabel,
                    code: "tooLong",
                    message: "Session label must be at most \(FocusPulseSettings.maxSessionLabelLength) characters."
                )
            )

        } else if trimmedLabel.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {

            issues.append(
                FocusPulseValidationIssue(
                    field: .sessionLabel,
                    code: "controlCharacters",
                    message: "Session label must not contain control characters."
                )
            )

        }

        if !(FocusPulseSettings.minTargetMinutes...FocusPulseSettings.maxTargetMinutes).contains(candidate.targetMinutes) {

            issues.append(
                FocusPulseValidationIssue(
                    field: .targetMinutes,
                    code: "outOfRange",
                    message: "Target duration must be between \(FocusPulseSettings.minTargetMinutes) and \(FocusPulseSettings.maxTargetMinutes) minutes."
                )
            )

        }

        if !(FocusPulseSettings.minCooldownMinutes...FocusPulseSettings.maxCooldownMinutes).contains(candidate.cooldownMinutes) {

            issues.append(
                FocusPulseValidationIssue(
                    field: .cooldownMinutes,
                    code: "outOfRange",
                    message: "Cooldown duration must be between \(FocusPulseSettings.minCooldownMinutes) and \(FocusPulseSettings.maxCooldownMinutes) minutes."
                )
            )

        } else if candidate.cooldownMinutes >= candidate.targetMinutes {

            // Cross-field invariant prevents nonsensical sessions where rest equals or exceeds focus.
            issues.append(
                FocusPulseValidationIssue(
                    field: .cooldownMinutes,
                    code: "exceedsTarget",
                    message: "Cooldown duration must be shorter than target duration."
                )
            )

        }

        if !isValidSixDigitHex(candidate.accentHex) {

            issues.append(
                FocusPulseValidationIssue(
                    field: .accentHex,
                    code: "invalidHex",
                    message: "Accent color must be a 6-digit RGB hex value such as #34C759."
                )
            )

        }

        return issues

    }

    /// Validates `candidate` and returns a normalized copy, throwing if any invariant fails.
    ///
    /// - Parameter candidate: Candidate settings draft to validate.
    /// - Returns: A normalized, valid `FocusPulseSettings` value.
    /// - Throws: `FocusPulseSettingsValidationError` when one or more rules fail.
    public static func validated(_ candidate: FocusPulseSettings) throws(FocusPulseSettingsValidationError) -> FocusPulseSettings {

        let issues = validate(candidate)
        if !issues.isEmpty {

            throw FocusPulseSettingsValidationError(issues: issues)

        }

        return candidate.normalized()

    }

    // MARK: - Persistence

    /// Loads persisted settings from `storage`, falling back safely to defaults when keys are absent or invalid.
    ///
    /// - Parameter storage: Scoped `PluginStorage` belonging to the extension.
    /// - Returns: A tuple of the restored settings, whether persisted keys were found, and any recovery warning.
    public static func load(
        from storage: any PluginStorage
    ) -> (settings: FocusPulseSettings, restoredFromStorage: Bool, warning: String?) {

        let defaults = FocusPulseSettings.default
        let knownKeys = FocusPulseSettings.backupSchema.allKeys
        let hasPersistedSettings = !storage.allKeys().intersection(
            knownKeys.subtracting([FocusPulseSettings.StorageKey.runtimeSnapshot])
        ).isEmpty

        guard hasPersistedSettings else {

            return (defaults, false, nil)

        }

        do {

            let label       = try storage.value(forKey: FocusPulseSettings.StorageKey.sessionLabel, default: defaults.sessionLabel)
            let target      = try storage.value(forKey: FocusPulseSettings.StorageKey.targetMinutes, default: defaults.targetMinutes)
            let cooldown    = try storage.value(forKey: FocusPulseSettings.StorageKey.cooldownMinutes, default: defaults.cooldownMinutes)
            let cadenceRaw  = try storage.value(forKey: FocusPulseSettings.StorageKey.cadence, default: defaults.cadence.rawValue)
            let autoPause   = try storage.value(forKey: FocusPulseSettings.StorageKey.autoPauseOnLowPower, default: defaults.autoPauseOnLowPower)
            let haptics     = try storage.value(forKey: FocusPulseSettings.StorageKey.hapticsEnabled, default: defaults.hapticsEnabled)
            let accentHex   = try storage.value(forKey: FocusPulseSettings.StorageKey.accentHex, default: defaults.accentHex)

            guard let cadence = FocusCadence(rawValue: cadenceRaw) else {

                return (defaults, false, "Stored cadence '\(cadenceRaw)' was unrecognized; restored defaults.")

            }

            let candidate = FocusPulseSettings(
                sessionLabel: label,
                targetMinutes: target,
                cooldownMinutes: cooldown,
                cadence: cadence,
                autoPauseOnLowPower: autoPause,
                hapticsEnabled: haptics,
                accentHex: accentHex
            )

            let verified = try validated(candidate)
            return (verified, true, nil)

        } catch {

            // Never crash activation on corrupt or out-of-range storage; fall back cleanly and report it.
            return (defaults, false, "Recovered default settings after storage error: \(error.localizedDescription)")

        }

    }

    /// Validates `candidate` before writing every portable setting key to `storage`.
    ///
    /// Invalid candidates throw without mutating any existing persisted key.
    ///
    /// - Parameters:
    ///   - candidate: Draft settings to validate and persist.
    ///   - storage: Scoped `PluginStorage` belonging to the extension.
    /// - Returns: The validated and normalized `FocusPulseSettings` value written to storage.
    @discardableResult
    public static func save(
        _ candidate: FocusPulseSettings,
        to storage: any PluginStorage
    ) throws -> FocusPulseSettings {

        let valid = try validated(candidate)

        let keys = [
            FocusPulseSettings.StorageKey.sessionLabel,
            FocusPulseSettings.StorageKey.targetMinutes,
            FocusPulseSettings.StorageKey.cooldownMinutes,
            FocusPulseSettings.StorageKey.cadence,
            FocusPulseSettings.StorageKey.autoPauseOnLowPower,
            FocusPulseSettings.StorageKey.hapticsEnabled,
            FocusPulseSettings.StorageKey.accentHex
        ]
        let previousEntries = Dictionary(uniqueKeysWithValues: keys.map { ($0, storage.data(forKey: $0)) })

        do {

            try storage.set(valid.sessionLabel, forKey: FocusPulseSettings.StorageKey.sessionLabel)
            try storage.set(valid.targetMinutes, forKey: FocusPulseSettings.StorageKey.targetMinutes)
            try storage.set(valid.cooldownMinutes, forKey: FocusPulseSettings.StorageKey.cooldownMinutes)
            try storage.set(valid.cadence.rawValue, forKey: FocusPulseSettings.StorageKey.cadence)
            try storage.set(valid.autoPauseOnLowPower, forKey: FocusPulseSettings.StorageKey.autoPauseOnLowPower)
            try storage.set(valid.hapticsEnabled, forKey: FocusPulseSettings.StorageKey.hapticsEnabled)
            try storage.set(valid.accentHex, forKey: FocusPulseSettings.StorageKey.accentHex)

        } catch {

            // Best-effort rollback so a mid-batch storage failure never leaves half-written settings.
            for key in keys {

                try? storage.setData(previousEntries[key] ?? nil, forKey: key)

            }
            throw error

        }

        return valid

    }

    // MARK: - Private Helpers

    private static func isValidSixDigitHex(_ raw: String) -> Bool {

        let trimmed  = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let stripped = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard stripped.count == 6 else { return false }

        return stripped.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 48 && scalar.value <= 57)
                || (scalar.value >= 65 && scalar.value <= 70)
                || (scalar.value >= 97 && scalar.value <= 102)
        }

    }

}

// MARK: - Native SwiftUI Settings View

// HACK: Aliasing SwiftUI.State avoids SwiftUIMacros.StateMacro resolution failures on
// CommandLineTools-only Swift 6.4 toolchains that omit the SwiftUIMacros plugin binary.
private typealias LocalState<Value> = SwiftUI.State<Value>

/// Presents the native macOS Settings pane for `FocusPulse` with inline validation and persistence controls.
public struct FocusPulseSettingsView: View {

    // MARK: - Properties

    @Bindable private var state: FocusPulseState
    private let onApply: @MainActor (FocusPulseSettings) -> Result<FocusPulseSettings, FocusPulseSettingsValidationError>
    private let onReset: @MainActor () -> Result<FocusPulseSettings, FocusPulseSettingsValidationError>

    @LocalState private var draft: FocusPulseSettings
    @LocalState private var statusMessage: String?

    private static let presetAccents: [(name: String, hex: String)] = [
        ("Green", "#34C759"),
        ("Blue", "#0A84FF"),
        ("Amber", "#FF9F0A"),
        ("Coral", "#FF5E57")
    ]

    // MARK: - Lifecycle

    /// Creates a native SwiftUI Settings pane bound to `state` and persistence callbacks.
    ///
    /// - Parameters:
    ///   - state: Shared observable state owning the currently applied settings.
    ///   - initialDraft: Optional draft override used by deterministic visual QA and previews.
    ///   - onApply: Callback validating and persisting a candidate draft.
    ///   - onReset: Callback resetting persisted settings to defaults.
    public init(
        state: FocusPulseState,
        initialDraft: FocusPulseSettings? = nil,
        onApply: @escaping @MainActor (FocusPulseSettings) -> Result<FocusPulseSettings, FocusPulseSettingsValidationError>,
        onReset: @escaping @MainActor () -> Result<FocusPulseSettings, FocusPulseSettingsValidationError>
    ) {

        self.state   = state
        self.onApply = onApply
        self.onReset = onReset
        self._draft  = State(initialValue: initialDraft ?? state.settings)

    }

    // MARK: - Derived Validation

    private var liveIssues: [FocusPulseValidationIssue] {

        FocusPulseSettingsStore.validate(draft)

    }

    private var hasUnsavedChanges: Bool {

        draft.normalized() != state.settings

    }

    // MARK: - View Body

    /// Renders the grouped macOS Settings form with live validation diagnostics.
    public var body: some View {

        Form {

            Section("Focus Session") {

                TextField("Session Label", text: $draft.sessionLabel)
                    .textFieldStyle(.roundedBorder)

                Stepper(
                    value: $draft.targetMinutes,
                    in: FocusPulseSettings.minTargetMinutes...FocusPulseSettings.maxTargetMinutes,
                    step: 5
                ) {
                    LabeledContent("Target Duration") {
                        Text("\(draft.targetMinutes) min")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                Stepper(
                    value: $draft.cooldownMinutes,
                    in: FocusPulseSettings.minCooldownMinutes...FocusPulseSettings.maxCooldownMinutes,
                    step: 1
                ) {
                    LabeledContent("Cooldown") {
                        Text("\(draft.cooldownMinutes) min")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

            }

            Section("Control & Appearance") {

                Picker("Default Cadence", selection: $draft.cadence) {
                    ForEach(FocusCadence.allCases) { cadence in
                        Label(cadence.displayName, systemImage: cadence.symbolName)
                            .tag(cadence)
                    }
                }

                LabeledContent("Accent Hex") {
                    HStack(spacing: 10) {

                        TextField("", text: $draft.accentHex)
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.body, design: .monospaced))
                            .frame(maxWidth: 160)

                        Circle()
                            .fill(FocusPulsePalette.color(fromHex: draft.accentHex))
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(0.18), lineWidth: 0.75))

                    }
                }

                HStack(spacing: 8) {

                    ForEach(Self.presetAccents, id: \.hex) { preset in

                        Button(preset.name) {
                            draft.accentHex = preset.hex
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                    }

                }

            }

            Section("Service Automation") {

                Toggle("Auto-pause on Low Power Mode", isOn: $draft.autoPauseOnLowPower)
                Toggle("Tactile feedback on interactions", isOn: $draft.hapticsEnabled)

            }

            if !state.isStorageBound {

                Section("Extension Inactive") {

                    Label(
                        "FocusPulse is disabled. Enable the extension to save or reset settings; your draft stays intact.",
                        systemImage: "pause.circle"
                    )
                    .foregroundStyle(.orange)
                    .font(.callout)

                }

            }

            if !liveIssues.isEmpty {

                Section("Validation") {

                    ForEach(liveIssues) { issue in

                        Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                            .font(.callout)

                    }

                }

            }

            Section {

                HStack {

                    Button("Reset Defaults") {
                        switch onReset() {
                        case .success(let restored):
                            draft         = restored
                            statusMessage = "Restored default settings."
                        case .failure(let error):
                            statusMessage = error.localizedDescription
                        }
                    }
                    .disabled(!state.isStorageBound)

                    Button("Revert") {
                        draft         = state.settings
                        statusMessage = "Reverted unsaved changes."
                    }
                    .disabled(!hasUnsavedChanges)

                    Spacer()

                    if let statusMessage {

                        Text(statusMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)

                    } else if state.didRestoreSessionSnapshot {

                        Text("Restored session from storage")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                    } else if state.didRestoreSettings {

                        Text("Loaded saved settings")
                            .font(.caption)
                            .foregroundStyle(.secondary)

                    }

                    Button("Apply Settings") {
                        switch onApply(draft) {
                        case .success(let saved):
                            draft         = saved
                            statusMessage = "Saved to plugin storage."
                        case .failure(let error):
                            statusMessage = error.localizedDescription
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!liveIssues.isEmpty || !state.isStorageBound)

                }

            }

        }
        .formStyle(.grouped)
        .onChange(of: state.settings) { oldValue, updated in
            if draft.normalized() == oldValue {

                draft = updated

            }
        }

    }

}
