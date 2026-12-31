import Foundation
import MacHooUI

// MARK: - Validated Color Value

/// Represents a validated 6-digit RGB (`#RRGGBB`) or 8-digit RGBA (`#RRGGBBAA`) hexadecimal color
/// suitable for persistence in `PluginStorage` and rendering through `MacHooViewNode.colorPicker`.
///
/// The canonical string representation always starts with `"#"` followed by uppercase hexadecimal
/// digits. Note that current host color-picker controls emit opaque 6-digit `#RRGGBB` values; enable
/// alpha explicitly only when your schema accepts 8-digit `#RRGGBBAA` payloads.
public struct SettingsColor: Sendable, Hashable, CustomStringConvertible {

    // MARK: - Properties

    /// Canonical uppercase hex string (`"#RRGGBB"` or `"#RRGGBBAA"`).
    public let hexString: String

    /// Red channel component (`0...255`).
    public let red: UInt8

    /// Green channel component (`0...255`).
    public let green: UInt8

    /// Blue channel component (`0...255`).
    public let blue: UInt8

    /// Optional alpha channel component (`0...255`), or `nil` for opaque 6-digit colors.
    public let alpha: UInt8?

    /// Indicates whether this color carries an explicit alpha channel (`#RRGGBBAA`).
    public var hasAlpha: Bool { alpha != nil }

    /// Returns `hexString` for diagnostic output.
    public var description: String { hexString }

    // MARK: - Initialization

    /// Creates a validated color from explicit 8-bit channel components.
    ///
    /// - Parameters:
    ///   - red: Red channel byte (`0...255`).
    ///   - green: Green channel byte (`0...255`).
    ///   - blue: Blue channel byte (`0...255`).
    ///   - alpha: Optional alpha channel byte (`0...255`); defaults to `nil` (opaque `#RRGGBB`).
    public init(red: UInt8, green: UInt8, blue: UInt8, alpha: UInt8? = nil) {

        self.red   = red
        self.green = green
        self.blue  = blue
        self.alpha = alpha
        if let alpha {

            self.hexString = String(format: "#%02X%02X%02X%02X", red, green, blue, alpha)

        } else {

            self.hexString = String(format: "#%02X%02X%02X", red, green, blue)

        }

    }

    /// Parses and normalizes a 6-digit RGB or optional 8-digit RGBA hex string.
    ///
    /// Rejects whitespace, control characters, CSS 3-digit shorthand, and non-ASCII hex characters.
    ///
    /// - Parameters:
    ///   - hex: Candidate hex literal with or without a leading `"#"`.
    ///   - allowsAlpha: Pass `true` to accept 8-digit `#RRGGBBAA` literals in addition to 6-digit `#RRGGBB`.
    public init?(hex: String, allowsAlpha: Bool = false) {

        guard !hex.isEmpty,
              !hex.contains("\0"),
              !hex.contains("\n"),
              !hex.contains("\r")
        else {

            return nil

        }

        let stripped = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let expectedLengths = allowsAlpha ? [6, 8] : [6]
        guard expectedLengths.contains(stripped.count) else { return nil }

        // Check raw ASCII hex scalars directly so Unicode fullwidth digits or homoglyphs never slip through.
        guard stripped.unicodeScalars.allSatisfy({ scalar in
            let v = scalar.value
            return (v >= 48 && v <= 57) || (v >= 65 && v <= 70) || (v >= 97 && v <= 102)
        }) else {

            return nil

        }

        guard let raw = UInt64(stripped, radix: 16) else { return nil }

        if stripped.count == 6 {

            self.init(
                red: UInt8((raw >> 16) & 0xFF),
                green: UInt8((raw >> 8) & 0xFF),
                blue: UInt8(raw & 0xFF),
                alpha: nil
            )

        } else {

            self.init(
                red: UInt8((raw >> 24) & 0xFF),
                green: UInt8((raw >> 16) & 0xFF),
                blue: UInt8((raw >> 8) & 0xFF),
                alpha: UInt8(raw & 0xFF)
            )

        }

    }

}

extension SettingsColor: Codable {

    /// Decodes a canonical hex color string, failing closed on malformed literals.
    ///
    /// - Parameter decoder: Decoder containing a single hexadecimal color string.
    ///
    /// - Throws: `DecodingError.dataCorruptedError` when the string is not valid 6- or 8-digit hex.
    public init(from decoder: any Decoder) throws {

        let container = try decoder.singleValueContainer()
        let raw       = try container.decode(String.self)
        guard let parsed = SettingsColor(hex: raw, allowsAlpha: true) else {

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid hexadecimal color '\(raw)'."
            )

        }
        self = parsed

    }

    /// Encodes `hexString` as a single JSON string for direct compatibility with `PluginBackupSchema.stringKeys`.
    ///
    /// - Parameter encoder: Encoder receiving the canonical hex string.
    ///
    /// - Throws: Any encoding error raised by the single-value container.
    public func encode(to encoder: any Encoder) throws {

        var container = encoder.singleValueContainer()
        try container.encode(hexString)

    }

}

// MARK: - Enum Option Protocols & Presentations

/// Enables string-backed `CaseIterable` enums to supply display labels directly to `SettingsField.picker`.
public protocol SettingsEnumOption: CaseIterable, RawRepresentable, Hashable, Sendable where RawValue == String {

    /// Returns the human-readable option label displayed in native picker or segmented controls.
    var settingsLabel: String { get }

}

public extension SettingsEnumOption {

    /// Defaults to `rawValue` when the conforming enum does not override `settingsLabel`.
    var settingsLabel: String { rawValue }

}

/// Pairs a concrete enum value with its displayed label for explicit `SettingsField.picker` option lists.
public struct SettingsPickerChoice<Value: RawRepresentable & Hashable & Sendable>: Sendable, Hashable where Value.RawValue == String {

    // MARK: - Properties

    /// Underlying typed enum value bound to the form state.
    public let value: Value

    /// Human-readable label shown inside the host picker or segmented control (`1...128` characters).
    public let label: String

    // MARK: - Initialization

    /// Creates a typed picker option choice.
    ///
    /// - Parameters:
    ///   - value: Enum value represented by this choice.
    ///   - label: Display label shown to the user.
    public init(_ value: Value, label: String) {

        self.value = value
        self.label = label

    }

}

/// Selects how an enum picker field is rendered in the emitted `MacHooViewNode` tree.
public enum SettingsPickerPresentation: String, CaseIterable, Sendable, Hashable, Codable {

    /// Renders a native menu picker (`.picker`).
    case menu

    /// Renders a labeled inline segmented control (`.segmented`).
    case segmented

}

/// Selects single-line or multi-line text input presentation for string settings fields.
public enum SettingsTextPresentation: Sendable, Hashable {

    /// Renders a labeled single-line `.textField` control bounded by `MacHooUIValidationLimits.maxTextLength`.
    case singleLine

    /// Renders a labeled multi-line `.textArea` control bounded by `MacHooUIValidationLimits.maxMarkdownLength`.
    case multiLine(maxHeight: Double = 96)

}

/// Configures normalization and validation rules for string settings fields.
public struct SettingsStringValidation: Sendable {

    // MARK: - Properties

    /// Trims leading and trailing whitespace and newlines before validating and committing.
    public let trimWhitespace: Bool

    /// Permits empty strings (`""`) when `true`.
    public let allowEmpty: Bool

    /// Minimum permitted character count (evaluated after optional trimming).
    public let minLength: Int

    /// Optional maximum character count; capped automatically at the wire control limit when `nil`.
    public let maxLength: Int?

    /// Overrides whether newline characters (`\n`, `\r`) are permitted; defaults to `false` for single-line and `true` for multi-line.
    public let allowNewlines: Bool?

    /// Rejects NUL bytes and ASCII control characters (except `\n` and `\t` when multi-line is permitted).
    public let disallowControlCharacters: Bool

    /// Optional domain-specific validator returning a user-facing rejection reason or `nil` when valid.
    public let customValidator: (@Sendable (String) -> String?)?

    // MARK: - Presets

    /// Accepts any wire-bounded string with control-character hygiene enabled.
    public static let `default` = SettingsStringValidation()

    // MARK: - Initialization

    /// Creates a string validation specification.
    ///
    /// - Parameters:
    ///   - trimWhitespace: Pass `true` to trim outer whitespace before validation and commit. Defaults to `false`.
    ///   - allowEmpty: Pass `false` to reject empty strings. Defaults to `true`.
    ///   - minLength: Minimum permitted character count (`>= 0`). Defaults to `0`.
    ///   - maxLength: Optional maximum character count bounded by the wire limit. Defaults to `nil`.
    ///   - allowNewlines: Optional explicit newline policy. Defaults to `nil` (single-line rejects, multi-line allows).
    ///   - disallowControlCharacters: Pass `true` to block NUL and control scalars. Defaults to `true`.
    ///   - customValidator: Optional domain validator returning an error message on rejection. Defaults to `nil`.
    public init(
        trimWhitespace: Bool = false,
        allowEmpty: Bool = true,
        minLength: Int = 0,
        maxLength: Int? = nil,
        allowNewlines: Bool? = nil,
        disallowControlCharacters: Bool = true,
        customValidator: (@Sendable (String) -> String?)? = nil
    ) {

        self.trimWhitespace            = trimWhitespace
        self.allowEmpty                = allowEmpty
        self.minLength                 = minLength
        self.maxLength                 = maxLength
        self.allowNewlines             = allowNewlines
        self.disallowControlCharacters = disallowControlCharacters
        self.customValidator           = customValidator

    }

    // MARK: - Convenience Factories

    /// Requires a non-empty string with optional length bounds, trimming, and custom validation.
    ///
    /// - Parameters:
    ///   - minLength: Minimum required length (`>= 1`). Defaults to `1`.
    ///   - maxLength: Optional maximum length. Defaults to `nil`.
    ///   - trimWhitespace: Pass `true` to trim surrounding whitespace before checking emptiness. Defaults to `true`.
    ///   - validator: Optional custom domain validator returning an error message on failure. Defaults to `nil`.
    ///
    /// - Returns: A configured `SettingsStringValidation`.
    public static func nonEmpty(
        minLength: Int = 1,
        maxLength: Int? = nil,
        trimWhitespace: Bool = true,
        validator: (@Sendable (String) -> String?)? = nil
    ) -> SettingsStringValidation {

        SettingsStringValidation(
            trimWhitespace: trimWhitespace,
            allowEmpty: false,
            minLength: max(1, minLength),
            maxLength: maxLength,
            customValidator: validator
        )

    }

    /// Bounds string length while permitting empty values unless `minLength > 0`.
    ///
    /// - Parameters:
    ///   - minLength: Minimum length (`>= 0`). Defaults to `0`.
    ///   - maxLength: Maximum length bounded by the wire limit.
    ///   - trimWhitespace: Pass `true` to trim surrounding whitespace. Defaults to `false`.
    ///   - allowNewlines: Optional explicit newline policy. Defaults to `nil`.
    ///   - validator: Optional custom domain validator returning an error message on failure. Defaults to `nil`.
    ///
    /// - Returns: A configured `SettingsStringValidation`.
    public static func bounded(
        minLength: Int = 0,
        maxLength: Int,
        trimWhitespace: Bool = false,
        allowNewlines: Bool? = nil,
        validator: (@Sendable (String) -> String?)? = nil
    ) -> SettingsStringValidation {

        SettingsStringValidation(
            trimWhitespace: trimWhitespace,
            allowEmpty: minLength == 0,
            minLength: minLength,
            maxLength: maxLength,
            allowNewlines: allowNewlines,
            customValidator: validator
        )

    }

}

// MARK: - Typed Change & Diagnostic Types

/// Captures a concrete, type-safe field value for change records and diagnostics.
public enum SettingsFieldValue: Sendable, Hashable {

    /// A boolean toggle value.
    case bool(Bool)

    /// A single-line or multi-line string value.
    case string(String)

    /// A bounded integer value.
    case int(Int)

    /// A bounded floating-point value.
    case double(Double)

    /// A string raw value identifying a selected enum case.
    case enumCase(String)

    /// A validated hexadecimal color value.
    case color(SettingsColor)

}

/// Records the before and after values of one field within a committed `SettingsFormChange`.
public struct SettingsFieldChange: Sendable, Hashable {

    // MARK: - Properties

    /// Schema key of the field that changed.
    public let key: String

    /// Committed value prior to this update.
    public let oldValue: SettingsFieldValue

    /// Committed value after this update.
    public let newValue: SettingsFieldValue

    // MARK: - Initialization

    /// Creates a field-level change record.
    ///
    /// - Parameters:
    ///   - key: Field key declared in the schema.
    ///   - oldValue: Value before commit.
    ///   - newValue: Value after commit.
    public init(key: String, oldValue: SettingsFieldValue, newValue: SettingsFieldValue) {

        self.key      = key
        self.oldValue = oldValue
        self.newValue = newValue

    }

}

/// Identifies which portion of a settings form is reset back to schema defaults.
public enum SettingsResetScope: Sendable, Hashable {

    /// Resets every field declared in the schema and clears their stored overrides.
    case all

    /// Resets every field inside the specified section identifier.
    case section(id: String)

    /// Resets a single field identified by its schema key.
    case field(key: String)

}

/// Describes what triggered a committed settings change.
public enum SettingsChangeSource: Sendable, Hashable {

    /// Triggered by a validated host or simulator `PluginAction`.
    case userAction(actionID: String)

    /// Triggered by resetting one field, one section, or the entire form.
    case reset(scope: SettingsResetScope)

    /// Triggered by a programmatic `SettingsForm.commit(_:)` mutation.
    case programmatic

}

/// Represents a committed, type-safe state transition emitted only after persistence succeeds.
public struct SettingsFormChange<State: Sendable>: Sendable {

    // MARK: - Properties

    /// Committed form state prior to this transition.
    public let previous: State

    /// Newly committed form state after persistence succeeded.
    public let current: State

    /// Ordered per-field diffs describing every changed key.
    public let changes: [SettingsFieldChange]

    /// Origin of this committed change.
    public let source: SettingsChangeSource

    /// Monotonic form revision assigned upon commit.
    public let revision: UInt64

    /// Ordered schema keys that changed in this commit.
    public var changedKeys: [String] { changes.map(\.key) }

    // MARK: - Initialization

    /// Creates a committed settings form change notification.
    ///
    /// - Parameters:
    ///   - previous: State prior to commit.
    ///   - current: State after commit.
    ///   - changes: Ordered field-level changes.
    ///   - source: Origin of the change.
    ///   - revision: Monotonic form revision after commit.
    public init(
        previous: State,
        current: State,
        changes: [SettingsFieldChange],
        source: SettingsChangeSource,
        revision: UInt64
    ) {

        self.previous = previous
        self.current  = current
        self.changes  = changes
        self.source   = source
        self.revision = revision

    }

    // MARK: - Typed Inspection

    /// Checks whether the property at `keyPath` changed between `previous` and `current`.
    ///
    /// - Parameter keyPath: Property key path on `State` to compare.
    ///
    /// - Returns: `true` when `previous[keyPath: keyPath] != current[keyPath: keyPath]`.
    public func didChange<Value: Equatable>(_ keyPath: KeyPath<State, Value>) -> Bool {

        previous[keyPath: keyPath] != current[keyPath: keyPath]

    }

}

extension SettingsFormChange: Equatable where State: Equatable {}

/// Records a non-fatal recovery event when hydrating a `SettingsForm` from corrupt or out-of-range storage.
public struct SettingsFormLoadIssue: Sendable, Hashable {

    /// Classifies why a stored entry fell back to its schema default during hydration.
    public enum Kind: Sendable, Hashable {

        /// Stored raw bytes could not be JSON-decoded into the field's declared type.
        case decodingFailed(String)

        /// Decoded value violated the field's declared constraints.
        case validationFailed(String)

        /// Combined hydrated state violated the schema's cross-field validator, reverting the form to defaults.
        case crossFieldValidationFailed(String)

        /// No coherent snapshot was available. Existing in-memory values remain unchanged.
        case storageUnavailable(String)

    }

    /// Schema field key affected, or `nil` for a form-wide cross-field validation fallback.
    public let key: String?

    /// Specific reason the stored entry fell back to defaults.
    public let kind: Kind

    /// Creates a hydration diagnostic entry.
    ///
    /// - Parameters:
    ///   - key: Affected field key, or `nil` for form-wide issues.
    ///   - kind: Diagnostic classification.
    public init(key: String?, kind: Kind) {

        self.key  = key
        self.kind = kind

    }

}

/// Enumerates exact failure reasons when an incoming `PluginAction` is rejected by a `SettingsForm`.
public enum SettingsFormRejectionReason: Sendable, Hashable {

    /// Action targeted a different plugin namespace.
    case pluginMismatch(expected: String, actual: String)

    /// Action targeted a different surface identifier.
    case surfaceMismatch(expected: String, actual: String)

    /// Action repeated an already-applied `(actionID, parameters)` delivery.
    case duplicateAction(actionID: String)

    /// Action referenced a superseded or future form revision.
    case staleAction(expectedRevision: UInt64, receivedRevision: UInt64)

    /// Action targeted a field that is currently hidden under committed state.
    case hiddenField(key: String)

    /// Action targeted a section that is currently hidden or contains no visible fields.
    case hiddenSection(id: String)

    /// Action payload had invalid syntax, missing/mismatched parameters, or an unparseable wire value.
    case malformedAction(reason: String)

    /// Parsed value failed field-level or cross-field validation rules.
    case validationFailed(key: String?, reason: String)

    /// Backing `PluginStorage` threw while persisting the change; live state remained untouched.
    case persistenceFailed(key: String?, reason: String)

}

/// Describes the structured outcome of routing a `PluginAction` through `SettingsForm.apply(_:)`.
public enum SettingsFormActionResult<State: Sendable>: Sendable {

    /// A field update validated, persisted to storage, and committed to `values`.
    case applied(SettingsFormChange<State>)

    /// A reset button action validated, updated storage, and committed to `values`.
    case reset(SettingsFormChange<State>)

    /// Action was valid for the current revision, but produced no state or storage change.
    case unchanged

    /// Action did not belong to this settings form and may be handled by other plugin routes.
    case ignored

    /// Action belonged to this form or violated namespace ownership and was rejected without mutating state.
    case rejected(SettingsFormRejectionReason)

}

extension SettingsFormActionResult: Equatable where State: Equatable {}

// MARK: - Settings Form Errors

/// Represents errors thrown during schema construction, form initialization, programmatic commits, or AST rendering.
public enum SettingsFormError: Error, Sendable, Hashable, LocalizedError {

    /// Schema metadata, section declaration, or field configuration violated structural or wire invariants.
    case invalidSchema(reason: String)

    /// Two sections within the same schema declared the same identifier.
    case duplicateSectionID(String)

    /// Two fields within the same schema declared the same key.
    case duplicateFieldKey(String)

    /// The `defaults` state supplied to `SettingsFormSchema` violated field or cross-field validation rules.
    case invalidDefaultValue(key: String?, reason: String)

    /// The provided `PluginStorage.pluginID` did not match the form's `pluginID`.
    case pluginIDMismatch(expected: String, actual: String)

    /// Programmatic operation referenced a field key not declared in the schema.
    case unknownField(String)

    /// Programmatic operation referenced a section identifier not declared in the schema.
    case unknownSection(String)

    /// A programmatic commit or reset violated field-level or cross-field validation rules.
    case validationFailed(key: String?, reason: String)

    /// The storage backend refused a write or a competing editor changed this form.
    case persistenceFailed(key: String?, reason: String)

    /// Generated `MacHooViewNode` or `SurfaceUpsertPayload` exceeded wire validation limits.
    case astValidationFailed(reason: String)

    /// Returns a human-readable diagnostic description of the failure.
    public var errorDescription: String? {

        switch self {
        case .invalidSchema(let reason):
            return "Invalid settings form schema: \(reason)"
        case .duplicateSectionID(let id):
            return "Duplicate settings section identifier '\(id)'."
        case .duplicateFieldKey(let key):
            return "Duplicate settings field key '\(key)'."
        case .invalidDefaultValue(let key, let reason):
            if let key { return "Invalid default value for field '\(key)': \(reason)" }
            return "Invalid default form state: \(reason)"
        case .pluginIDMismatch(let expected, let actual):
            return "Settings storage plugin ID '\(actual)' does not match form plugin ID '\(expected)'."
        case .unknownField(let key):
            return "Unknown settings field key '\(key)'."
        case .unknownSection(let id):
            return "Unknown settings section identifier '\(id)'."
        case .validationFailed(let key, let reason):
            if let key { return "Validation failed for field '\(key)': \(reason)" }
            return "Settings validation failed: \(reason)"
        case .persistenceFailed(let key, let reason):
            if let key { return "Failed to persist setting '\(key)': \(reason)" }
            return "Failed to persist settings: \(reason)"
        case .astValidationFailed(let reason):
            return "Generated settings form AST failed wire validation: \(reason)"
        }

    }

}
