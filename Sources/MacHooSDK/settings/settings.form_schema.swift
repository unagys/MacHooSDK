import Foundation
import MacHooUI

// MARK: - Internal Storage Category & Parse Outcome

enum SettingsBackupCategory: Sendable, Hashable {

    case bool
    case int
    case double
    case string

}

enum SettingsWireParseResult<Value: Sendable>: Sendable {

    case valid(Value)
    case malformed(String)
    case invalid(String)

}

// MARK: - Settings Field

/// Declares a single type-safe, validated settings control bound to a property on `State`.
///
/// Construct fields using the typed static factories (`.toggle`, `.text`, `.picker`, `.slider`,
/// `.stepper`, `.color`) so every wire control matches the underlying Swift property type at compile time.
public struct SettingsField<State: Sendable>: Sendable {

    // MARK: - Public Metadata

    /// Stable field key used for storage persistence, wire bindings, and change events.
    public let key: String

    /// Human-readable control label displayed in the host Preferences UI.
    public let title: String

    /// Optional short explanatory caption rendered beneath the control.
    public let helpText: String?

    /// Indicates whether `SettingsFormSchema.backupSchema` includes this key for portable backup/restore.
    public let includeInBackup: Bool

    // MARK: - Internal Operations

    let backupCategory: SettingsBackupCategory
    let visibilityPredicate: @Sendable (State) -> Bool
    let validateConfig: @Sendable () -> SettingsFormError?
    let readValue: @Sendable (State) -> SettingsFieldValue
    let valuesEqual: @Sendable (State, State) -> Bool
    let copyValue: @Sendable (_ from: State, _ to: inout State) -> Void
    let validateInState: @Sendable (State) -> String?
    let encodeFromState: @Sendable (State) throws -> Data
    let decodeIntoState: @Sendable (Data, inout State) -> SettingsFormLoadIssue.Kind?
    let applyWireValue: @Sendable (String, inout State) -> SettingsWireParseResult<Void>
    let renderControl: @Sendable (State, String) -> MacHooViewNode

    // MARK: - Visibility

    /// Restricts this field so it is rendered and accepts actions only when `predicate` returns `true`.
    ///
    /// Chaining multiple `.visibleWhen(...)` calls combines predicates with logical AND.
    ///
    /// - Parameter predicate: Pure visibility predicate evaluated against committed `State`.
    ///
    /// - Returns: A copy of this field with the additional visibility condition applied.
    public func visibleWhen(_ predicate: @escaping @Sendable (State) -> Bool) -> SettingsField<State> {

        let existing = visibilityPredicate
        return SettingsField(
            key: key,
            title: title,
            helpText: helpText,
            includeInBackup: includeInBackup,
            backupCategory: backupCategory,
            visibilityPredicate: { state in existing(state) && predicate(state) },
            validateConfig: validateConfig,
            readValue: readValue,
            valuesEqual: valuesEqual,
            copyValue: copyValue,
            validateInState: validateInState,
            encodeFromState: encodeFromState,
            decodeIntoState: decodeIntoState,
            applyWireValue: applyWireValue,
            renderControl: renderControl
        )

    }

    /// Restricts this field so it is rendered and accepts actions only when the Boolean property at `keyPath` is `true`.
    ///
    /// - Parameter keyPath: Sendable Boolean key path on `State`.
    ///
    /// - Returns: A copy of this field visible only while `state[keyPath: keyPath]` is `true`.
    public func visibleWhen(_ keyPath: KeyPath<State, Bool> & Sendable) -> SettingsField<State> {

        visibleWhen { $0[keyPath: keyPath] }

    }

    /// Evaluates this field's own visibility predicate against `state`.
    ///
    /// - Parameter state: Form state to evaluate.
    ///
    /// - Returns: `true` when this field's predicate succeeds.
    public func isVisible(in state: State) -> Bool {

        visibilityPredicate(state)

    }

    // MARK: - Bool Toggle Factory

    /// Declares a native switch toggle bound to a `Bool` property on `State`.
    ///
    /// - Parameters:
    ///   - key: Unique field key within the schema.
    ///   - title: Switch label (`1...128` characters).
    ///   - helpText: Optional helper caption rendered below the toggle (`<= 256` characters).
    ///   - binding: Writable `Bool` key path on `State`.
    ///   - includeInBackup: Pass `true` to export this key in `PluginBackupSchema.boolKeys`. Defaults to `true`.
    ///   - validate: Optional custom validator returning an error message when a value is disallowed.
    ///
    /// - Returns: A typed `SettingsField` backed by `MacHooViewNode.toggle`.
    public static func toggle(
        key: String,
        title: String,
        helpText: String? = nil,
        binding: WritableKeyPath<State, Bool> & Sendable,
        includeInBackup: Bool = true,
        validate: (@Sendable (Bool) -> String?)? = nil
    ) -> SettingsField<State> {

        SettingsField(
            key: key,
            title: title,
            helpText: helpText,
            includeInBackup: includeInBackup,
            backupCategory: .bool,
            visibilityPredicate: { _ in true },
            validateConfig: { nil },
            readValue: { .bool($0[keyPath: binding]) },
            valuesEqual: { $0[keyPath: binding] == $1[keyPath: binding] },
            copyValue: { from, to in to[keyPath: binding] = from[keyPath: binding] },
            validateInState: { state in validate?(state[keyPath: binding]) },
            encodeFromState: { state in try JSONEncoder().encode(state[keyPath: binding]) },
            decodeIntoState: { data, state in
                guard let decoded = try? JSONDecoder().decode(Bool.self, from: data) else {

                    return .decodingFailed("Expected JSON boolean.")

                }
                if let err = validate?(decoded) { return .validationFailed(err) }
                state[keyPath: binding] = decoded
                return nil
            },
            applyWireValue: { raw, state in
                let parsed: Bool
                switch raw {
                case "true":  parsed = true
                case "false": parsed = false
                default:
                    return .malformed("Toggle '\(key)' requires literal \"true\" or \"false\".")
                }
                if let err = validate?(parsed) { return .invalid(err) }
                state[keyPath: binding] = parsed
                return .valid(())
            },
            renderControl: { state, actionID in
                let control = MacHooToggle(
                    key: key,
                    title: title,
                    isOn: state[keyPath: binding],
                    actionID: actionID
                )
                return SettingsField.wrapWithHelpText(control, helpText: helpText)
            }
        )

    }

    // MARK: - String Field Factory

    /// Declares a native single-line or multi-line string input bound to a `String` property on `State`.
    ///
    /// - Parameters:
    ///   - key: Unique field key within the schema.
    ///   - title: Field label displayed above the text control (`1...128` characters).
    ///   - placeholder: Placeholder hint shown when the field is empty (`<= 128` characters). Defaults to `""`.
    ///   - helpText: Optional helper caption rendered below the text control (`<= 256` characters).
    ///   - binding: Writable `String` key path on `State`.
    ///   - presentation: Single-line `.textField` or multi-line `.textArea`. Defaults to `.singleLine`.
    ///   - validation: Length, trimming, newline, and custom validation rules. Defaults to `.default`.
    ///   - includeInBackup: Pass `true` to export this key in `PluginBackupSchema.stringKeys`. Defaults to `true`.
    ///
    /// - Returns: A typed `SettingsField` backed by `.textField` or `.textArea`.
    public static func text(
        key: String,
        title: String,
        placeholder: String = "",
        helpText: String? = nil,
        binding: WritableKeyPath<State, String> & Sendable,
        presentation: SettingsTextPresentation = .singleLine,
        validation: SettingsStringValidation = .default,
        includeInBackup: Bool = true
    ) -> SettingsField<State> {

        let wireMaxLength: Int
        let defaultAllowNewlines: Bool
        switch presentation {
        case .singleLine:
            wireMaxLength        = MacHooUIValidationLimits.maxTextLength
            defaultAllowNewlines = false
        case .multiLine:
            wireMaxLength        = MacHooUIValidationLimits.maxMarkdownLength
            defaultAllowNewlines = true
        }
        let effectiveMaxLength    = validation.maxLength ?? wireMaxLength
        let effectiveAllowNewline = validation.allowNewlines ?? defaultAllowNewlines

        let normalizeAndValidate: @Sendable (String) -> Result<String, SettingsValidationMessage> = { input in
            let normalized = validation.trimWhitespace
                ? input.trimmingCharacters(in: .whitespacesAndNewlines)
                : input

            if validation.disallowControlCharacters {

                for scalar in normalized.unicodeScalars {

                    let v = scalar.value
                    if v == 0 {

                        return .failure(SettingsValidationMessage("Value must not contain NUL bytes."))

                    }
                    if v < 0x20 || v == 0x7F {

                        if effectiveAllowNewline && (v == 0x0A || v == 0x0D || v == 0x09) {

                            continue

                        }
                        return .failure(SettingsValidationMessage("Value contains disallowed control characters."))

                    }

                }

            }

            if !effectiveAllowNewline && (normalized.contains("\n") || normalized.contains("\r")) {

                return .failure(SettingsValidationMessage("Single-line text must not contain newlines."))

            }
            if !validation.allowEmpty && normalized.isEmpty {

                return .failure(SettingsValidationMessage("Value must not be empty."))

            }
            if normalized.count < validation.minLength {

                return .failure(SettingsValidationMessage("Value must be at least \(validation.minLength) characters."))

            }
            if normalized.count > effectiveMaxLength {

                return .failure(SettingsValidationMessage("Value must be at most \(effectiveMaxLength) characters."))

            }
            if let custom = validation.customValidator?(normalized) {

                return .failure(SettingsValidationMessage(custom))

            }
            return .success(normalized)
        }

        return SettingsField(
            key: key,
            title: title,
            helpText: helpText,
            includeInBackup: includeInBackup,
            backupCategory: .string,
            visibilityPredicate: { _ in true },
            validateConfig: {
                guard placeholder.count <= 128,
                      !placeholder.contains("\0"),
                      !placeholder.contains("\n"),
                      !placeholder.contains("\r")
                else {

                    return .invalidSchema(reason: "Text field '\(key)' placeholder must be single-line and <= 128 characters.")

                }
                guard validation.minLength >= 0 else {

                    return .invalidSchema(reason: "Text field '\(key)' minLength must be >= 0.")

                }
                guard effectiveMaxLength >= validation.minLength, effectiveMaxLength <= wireMaxLength else {

                    return .invalidSchema(
                        reason: "Text field '\(key)' maxLength must be within \(validation.minLength)...\(wireMaxLength)."
                    )

                }
                if case .multiLine(let maxHeight) = presentation {

                    guard maxHeight.isFinite, (40.0...360.0).contains(maxHeight) else {

                        return .invalidSchema(reason: "Text area '\(key)' maxHeight must be finite within 40...360.")

                    }

                }
                return nil
            },
            readValue: { .string($0[keyPath: binding]) },
            valuesEqual: { $0[keyPath: binding] == $1[keyPath: binding] },
            copyValue: { from, to in to[keyPath: binding] = from[keyPath: binding] },
            validateInState: { state in
                switch normalizeAndValidate(state[keyPath: binding]) {
                case .success(let normalized):
                    if validation.trimWhitespace && normalized != state[keyPath: binding] {

                        return "Value contains untrimmed leading or trailing whitespace."

                    }
                    return nil
                case .failure(let message):
                    return message.text
                }
            },
            encodeFromState: { state in try JSONEncoder().encode(state[keyPath: binding]) },
            decodeIntoState: { data, state in
                guard let decoded = try? JSONDecoder().decode(String.self, from: data) else {

                    return .decodingFailed("Expected JSON string.")

                }
                switch normalizeAndValidate(decoded) {
                case .success(let normalized):
                    state[keyPath: binding] = normalized
                    return nil
                case .failure(let message):
                    return .validationFailed(message.text)
                }
            },
            applyWireValue: { raw, state in
                switch normalizeAndValidate(raw) {
                case .success(let normalized):
                    state[keyPath: binding] = normalized
                    return .valid(())
                case .failure(let message):
                    return .invalid(message.text)
                }
            },
            renderControl: { state, actionID in
                let control: MacHooViewNode
                switch presentation {
                case .singleLine:
                    control = MacHooTextField(
                        key: key,
                        placeholder: placeholder,
                        value: state[keyPath: binding],
                        submitActionID: actionID
                    )
                case .multiLine(let maxHeight):
                    control = MacHooTextArea(
                        key: key,
                        placeholder: placeholder,
                        value: state[keyPath: binding],
                        maxHeight: maxHeight,
                        submitActionID: actionID
                    )
                }
                return SettingsField.wrapLabeledControl(title: title, control: control, helpText: helpText)
            }
        )

    }

    // MARK: - Enum Picker Factories

    /// Declares a native menu or segmented picker bound to a `SettingsEnumOption` enum property.
    ///
    /// - Parameters:
    ///   - key: Unique field key within the schema.
    ///   - title: Control label (`1...128` characters).
    ///   - helpText: Optional helper caption (`<= 256` characters).
    ///   - binding: Writable enum key path on `State`.
    ///   - presentation: `.menu` (`.picker`) or `.segmented` (`.segmented`). Defaults to `.menu`.
    ///   - includeInBackup: Pass `true` to export this key in `PluginBackupSchema.stringKeys`. Defaults to `true`.
    ///   - validate: Optional custom validator returning an error message on rejection.
    ///
    /// - Returns: A typed `SettingsField` backed by `.picker` or `.segmented`.
    public static func picker<Option: SettingsEnumOption>(
        key: String,
        title: String,
        helpText: String? = nil,
        binding: WritableKeyPath<State, Option> & Sendable,
        presentation: SettingsPickerPresentation = .menu,
        includeInBackup: Bool = true,
        validate: (@Sendable (Option) -> String?)? = nil
    ) -> SettingsField<State> {

        let choices = Array(Option.allCases).map { SettingsPickerChoice($0, label: $0.settingsLabel) }
        return picker(
            key: key,
            title: title,
            helpText: helpText,
            binding: binding,
            choices: choices,
            presentation: presentation,
            includeInBackup: includeInBackup,
            validate: validate
        )

    }

    /// Declares a native menu or segmented picker bound to any `CaseIterable` string-backed enum with a label closure.
    ///
    /// - Parameters:
    ///   - key: Unique field key within the schema.
    ///   - title: Control label (`1...128` characters).
    ///   - helpText: Optional helper caption (`<= 256` characters).
    ///   - binding: Writable enum key path on `State`.
    ///   - presentation: `.menu` (`.picker`) or `.segmented` (`.segmented`). Defaults to `.menu`.
    ///   - includeInBackup: Pass `true` to export this key in `PluginBackupSchema.stringKeys`. Defaults to `true`.
    ///   - validate: Optional custom validator returning an error message on rejection.
    ///   - label: Closure mapping each case to its human-readable option label.
    ///
    /// - Returns: A typed `SettingsField` backed by `.picker` or `.segmented`.
    public static func picker<Option: CaseIterable & RawRepresentable & Hashable & Sendable>(
        key: String,
        title: String,
        helpText: String? = nil,
        binding: WritableKeyPath<State, Option> & Sendable,
        presentation: SettingsPickerPresentation = .menu,
        includeInBackup: Bool = true,
        validate: (@Sendable (Option) -> String?)? = nil,
        label: (Option) -> String
    ) -> SettingsField<State> where Option.RawValue == String {

        let choices = Array(Option.allCases).map { SettingsPickerChoice($0, label: label($0)) }
        return picker(
            key: key,
            title: title,
            helpText: helpText,
            binding: binding,
            choices: choices,
            presentation: presentation,
            includeInBackup: includeInBackup,
            validate: validate
        )

    }

    /// Declares a native menu or segmented picker from an explicit ordered list of choices.
    ///
    /// - Parameters:
    ///   - key: Unique field key within the schema.
    ///   - title: Control label (`1...128` characters).
    ///   - helpText: Optional helper caption (`<= 256` characters).
    ///   - binding: Writable enum key path on `State`.
    ///   - choices: Non-empty choice list capped at `MacHooUIValidationLimits.maxPickerOptions` (`32`).
    ///   - presentation: `.menu` (`.picker`) or `.segmented` (`.segmented`). Defaults to `.menu`.
    ///   - includeInBackup: Pass `true` to export this key in `PluginBackupSchema.stringKeys`. Defaults to `true`.
    ///   - validate: Optional custom validator returning an error message on rejection.
    ///
    /// - Returns: A typed `SettingsField` backed by `.picker` or `.segmented`.
    public static func picker<Option: RawRepresentable & Hashable & Sendable>(
        key: String,
        title: String,
        helpText: String? = nil,
        binding: WritableKeyPath<State, Option> & Sendable,
        choices: [SettingsPickerChoice<Option>],
        presentation: SettingsPickerPresentation = .menu,
        includeInBackup: Bool = true,
        validate: (@Sendable (Option) -> String?)? = nil
    ) -> SettingsField<State> where Option.RawValue == String {

        let wireOptions = choices.map { MacHooPickerOption(id: $0.value.rawValue, label: $0.label) }
        var choiceMap: [String: Option] = [:]
        choiceMap.reserveCapacity(choices.count)
        for choice in choices where choiceMap[choice.value.rawValue] == nil {

            choiceMap[choice.value.rawValue] = choice.value

        }
        let allowedByRaw = choiceMap

        return SettingsField(
            key: key,
            title: title,
            helpText: helpText,
            includeInBackup: includeInBackup,
            backupCategory: .string,
            visibilityPredicate: { _ in true },
            validateConfig: {
                guard !choices.isEmpty, choices.count <= MacHooUIValidationLimits.maxPickerOptions else {

                    return .invalidSchema(
                        reason: "Picker '\(key)' requires 1...\(MacHooUIValidationLimits.maxPickerOptions) choices."
                    )

                }
                var seenIDs = Set<String>()
                for choice in choices {

                    let id = choice.value.rawValue
                    do {

                        try SettingsFormSchemaValidator.validateIdentifier(id, field: "picker '\(key)' option id")

                    } catch let error as SettingsFormError {

                        return error

                    } catch {

                        return .invalidSchema(reason: error.localizedDescription)

                    }
                    guard !choice.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                          choice.label.count <= 128
                    else {

                        return .invalidSchema(reason: "Picker '\(key)' option label must be 1...128 characters.")

                    }
                    guard seenIDs.insert(id).inserted else {

                        return .invalidSchema(reason: "Duplicate picker option id '\(id)' in field '\(key)'.")

                    }

                }
                return nil
            },
            readValue: { .enumCase($0[keyPath: binding].rawValue) },
            valuesEqual: { $0[keyPath: binding] == $1[keyPath: binding] },
            copyValue: { from, to in to[keyPath: binding] = from[keyPath: binding] },
            validateInState: { state in
                let current = state[keyPath: binding]
                guard allowedByRaw[current.rawValue] == current else {

                    return "Option '\(current.rawValue)' is not declared in picker '\(key)'."

                }
                return validate?(current)
            },
            encodeFromState: { state in try JSONEncoder().encode(state[keyPath: binding].rawValue) },
            decodeIntoState: { data, state in
                guard let raw = try? JSONDecoder().decode(String.self, from: data) else {

                    return .decodingFailed("Expected JSON string for enum option.")

                }
                guard let matched = allowedByRaw[raw] else {

                    return .validationFailed("Unknown option '\(raw)' for picker '\(key)'.")

                }
                if let err = validate?(matched) { return .validationFailed(err) }
                state[keyPath: binding] = matched
                return nil
            },
            applyWireValue: { raw, state in
                guard let matched = allowedByRaw[raw] else {

                    return .invalid("Unknown option '\(raw)' for picker '\(key)'.")

                }
                if let err = validate?(matched) { return .invalid(err) }
                state[keyPath: binding] = matched
                return .valid(())
            },
            renderControl: { state, actionID in
                let selectedID = state[keyPath: binding].rawValue
                switch presentation {
                case .menu:
                    let control = MacHooPicker(
                        key: key,
                        title: title,
                        options: wireOptions,
                        selectedID: selectedID,
                        actionID: actionID
                    )
                    return SettingsField.wrapWithHelpText(control, helpText: helpText)
                case .segmented:
                    let control = MacHooSegmented(
                        key: key,
                        options: wireOptions,
                        selectedID: selectedID,
                        actionID: actionID
                    )
                    return SettingsField.wrapLabeledControl(title: title, control: control, helpText: helpText)
                }
            }
        )

    }

    // MARK: - Numeric Range Slider & Stepper Factories

    /// Declares a native continuous or stepped slider bound to a `Double` property on `State`.
    ///
    /// - Parameters:
    ///   - key: Unique field key within the schema.
    ///   - title: Slider label (`1...128` characters).
    ///   - helpText: Optional helper caption (`<= 256` characters).
    ///   - binding: Writable `Double` key path on `State`.
    ///   - range: Closed finite bounds within `MacHooUIValidationLimits.minNumericValue...maxNumericValue`.
    ///   - step: Optional finite positive step increment (`<= range span`). Defaults to `nil` (continuous).
    ///   - includeInBackup: Pass `true` to export this key in `PluginBackupSchema.doubleKeys`. Defaults to `true`.
    ///   - validate: Optional custom validator returning an error message on rejection.
    ///
    /// - Returns: A typed `SettingsField` backed by `MacHooViewNode.slider`.
    public static func slider(
        key: String,
        title: String,
        helpText: String? = nil,
        binding: WritableKeyPath<State, Double> & Sendable,
        in range: ClosedRange<Double>,
        step: Double? = nil,
        includeInBackup: Bool = true,
        validate: (@Sendable (Double) -> String?)? = nil
    ) -> SettingsField<State> {

        doubleRangeField(
            key: key,
            title: title,
            helpText: helpText,
            binding: binding,
            range: range,
            step: step,
            isStepper: false,
            unit: nil,
            includeInBackup: includeInBackup,
            validate: validate
        )

    }

    /// Declares a native stepped slider bound to an `Int` property on `State`.
    ///
    /// - Parameters:
    ///   - key: Unique field key within the schema.
    ///   - title: Slider label (`1...128` characters).
    ///   - helpText: Optional helper caption (`<= 256` characters).
    ///   - binding: Writable `Int` key path on `State`.
    ///   - range: Closed integer bounds (`upperBound > lowerBound`).
    ///   - step: Positive integer step increment (`>= 1`). Defaults to `1`.
    ///   - includeInBackup: Pass `true` to export this key in `PluginBackupSchema.intKeys`. Defaults to `true`.
    ///   - validate: Optional custom validator returning an error message on rejection.
    ///
    /// - Returns: A typed `SettingsField` backed by `MacHooViewNode.slider`.
    public static func slider(
        key: String,
        title: String,
        helpText: String? = nil,
        binding: WritableKeyPath<State, Int> & Sendable,
        in range: ClosedRange<Int>,
        step: Int = 1,
        includeInBackup: Bool = true,
        validate: (@Sendable (Int) -> String?)? = nil
    ) -> SettingsField<State> {

        intRangeField(
            key: key,
            title: title,
            helpText: helpText,
            binding: binding,
            range: range,
            step: step,
            isStepper: false,
            unit: nil,
            includeInBackup: includeInBackup,
            validate: validate
        )

    }

    /// Declares a native numeric stepper bound to an `Int` property on `State`.
    ///
    /// - Parameters:
    ///   - key: Unique field key within the schema.
    ///   - title: Stepper label (`1...128` characters).
    ///   - helpText: Optional helper caption (`<= 256` characters).
    ///   - binding: Writable `Int` key path on `State`.
    ///   - range: Closed integer bounds (`upperBound > lowerBound`).
    ///   - step: Positive integer step increment (`>= 1`). Defaults to `1`.
    ///   - unit: Optional short display unit suffix (`<= 24` characters, e.g. `" min"`).
    ///   - includeInBackup: Pass `true` to export this key in `PluginBackupSchema.intKeys`. Defaults to `true`.
    ///   - validate: Optional custom validator returning an error message on rejection.
    ///
    /// - Returns: A typed `SettingsField` backed by `MacHooViewNode.stepper`.
    public static func stepper(
        key: String,
        title: String,
        helpText: String? = nil,
        binding: WritableKeyPath<State, Int> & Sendable,
        in range: ClosedRange<Int>,
        step: Int = 1,
        unit: String? = nil,
        includeInBackup: Bool = true,
        validate: (@Sendable (Int) -> String?)? = nil
    ) -> SettingsField<State> {

        intRangeField(
            key: key,
            title: title,
            helpText: helpText,
            binding: binding,
            range: range,
            step: step,
            isStepper: true,
            unit: unit,
            includeInBackup: includeInBackup,
            validate: validate
        )

    }

    /// Declares a native numeric stepper bound to a `Double` property on `State`.
    ///
    /// - Parameters:
    ///   - key: Unique field key within the schema.
    ///   - title: Stepper label (`1...128` characters).
    ///   - helpText: Optional helper caption (`<= 256` characters).
    ///   - binding: Writable `Double` key path on `State`.
    ///   - range: Closed finite bounds (`upperBound > lowerBound`).
    ///   - step: Positive finite increment (`>= 1e-6` and `<= range span`). Defaults to `1`.
    ///   - unit: Optional short display unit suffix (`<= 24` characters).
    ///   - includeInBackup: Pass `true` to export this key in `PluginBackupSchema.doubleKeys`. Defaults to `true`.
    ///   - validate: Optional custom validator returning an error message on rejection.
    ///
    /// - Returns: A typed `SettingsField` backed by `MacHooViewNode.stepper`.
    public static func stepper(
        key: String,
        title: String,
        helpText: String? = nil,
        binding: WritableKeyPath<State, Double> & Sendable,
        in range: ClosedRange<Double>,
        step: Double = 1,
        unit: String? = nil,
        includeInBackup: Bool = true,
        validate: (@Sendable (Double) -> String?)? = nil
    ) -> SettingsField<State> {

        doubleRangeField(
            key: key,
            title: title,
            helpText: helpText,
            binding: binding,
            range: range,
            step: step,
            isStepper: true,
            unit: unit,
            includeInBackup: includeInBackup,
            validate: validate
        )

    }

    // MARK: - Color Picker Factory

    /// Declares a native color picker bound to a `SettingsColor` property on `State`.
    ///
    /// - Parameters:
    ///   - key: Unique field key within the schema.
    ///   - title: Color picker label (`1...128` characters).
    ///   - helpText: Optional helper caption (`<= 256` characters).
    ///   - binding: Writable `SettingsColor` key path on `State`.
    ///   - allowsAlpha: Pass `true` to permit 8-digit `#RRGGBBAA` hex values in addition to `#RRGGBB`. Defaults to `false`.
    ///   - includeInBackup: Pass `true` to export this key in `PluginBackupSchema.stringKeys`. Defaults to `true`.
    ///   - validate: Optional custom validator returning an error message on rejection.
    ///
    /// - Returns: A typed `SettingsField` backed by `MacHooViewNode.colorPicker`.
    public static func color(
        key: String,
        title: String,
        helpText: String? = nil,
        binding: WritableKeyPath<State, SettingsColor> & Sendable,
        allowsAlpha: Bool = false,
        includeInBackup: Bool = true,
        validate: (@Sendable (SettingsColor) -> String?)? = nil
    ) -> SettingsField<State> {

        SettingsField(
            key: key,
            title: title,
            helpText: helpText,
            includeInBackup: includeInBackup,
            backupCategory: .string,
            visibilityPredicate: { _ in true },
            validateConfig: { nil },
            readValue: { .color($0[keyPath: binding]) },
            valuesEqual: { $0[keyPath: binding] == $1[keyPath: binding] },
            copyValue: { from, to in to[keyPath: binding] = from[keyPath: binding] },
            validateInState: { state in
                let value = state[keyPath: binding]
                if !allowsAlpha && value.hasAlpha {

                    return "Color field '\(key)' requires an opaque #RRGGBB color."

                }
                return validate?(value)
            },
            encodeFromState: { state in try JSONEncoder().encode(state[keyPath: binding]) },
            decodeIntoState: { data, state in
                guard let decoded = try? JSONDecoder().decode(SettingsColor.self, from: data) else {

                    return .decodingFailed("Expected canonical hexadecimal color string.")

                }
                if !allowsAlpha && decoded.hasAlpha {

                    return .validationFailed("Color field '\(key)' does not accept alpha channel values.")

                }
                if let err = validate?(decoded) { return .validationFailed(err) }
                state[keyPath: binding] = decoded
                return nil
            },
            applyWireValue: { raw, state in
                guard let parsed = SettingsColor(hex: raw, allowsAlpha: allowsAlpha) else {

                    let expected = allowsAlpha ? "#RRGGBB or #RRGGBBAA" : "#RRGGBB"
                    return .invalid("Color '\(key)' requires a valid \(expected) hex literal.")

                }
                if let err = validate?(parsed) { return .invalid(err) }
                state[keyPath: binding] = parsed
                return .valid(())
            },
            renderControl: { state, actionID in
                let control = MacHooColorPicker(
                    key: key,
                    title: title,
                    hexValue: state[keyPath: binding].hexString,
                    actionID: actionID
                )
                return SettingsField.wrapWithHelpText(control, helpText: helpText)
            }
        )

    }

    // MARK: - Private Numeric Helpers

    private static func intRangeField(
        key: String,
        title: String,
        helpText: String?,
        binding: WritableKeyPath<State, Int> & Sendable,
        range: ClosedRange<Int>,
        step: Int,
        isStepper: Bool,
        unit: String?,
        includeInBackup: Bool,
        validate: (@Sendable (Int) -> String?)?
    ) -> SettingsField<State> {

        let minDouble = Double(range.lowerBound)
        let maxDouble = Double(range.upperBound)
        let stepDouble = Double(step)

        let checkInt: @Sendable (Int) -> String? = { value in
            guard range.contains(value) else {

                return "Value \(value) must be within \(range.lowerBound)...\(range.upperBound)."

            }
            if step > 1 && value != range.upperBound && ((value - range.lowerBound) % step) != 0 {

                return "Value \(value) must align with step \(step) starting from \(range.lowerBound)."

            }
            return validate?(value)
        }

        return SettingsField(
            key: key,
            title: title,
            helpText: helpText,
            includeInBackup: includeInBackup,
            backupCategory: .int,
            visibilityPredicate: { _ in true },
            validateConfig: {
                let span = maxDouble - minDouble
                guard range.upperBound > range.lowerBound,
                      minDouble >= MacHooUIValidationLimits.minNumericValue,
                      maxDouble <= MacHooUIValidationLimits.maxNumericValue,
                      span.isFinite,
                      span >= MacHooUIValidationLimits.minNumericSpan
                else {

                    return .invalidSchema(reason: "Integer range '\(key)' requires valid bounds with upperBound > lowerBound.")

                }
                guard step >= 1, stepDouble <= span else {

                    return .invalidSchema(reason: "Integer field '\(key)' step must be >= 1 and <= range span.")

                }
                if let unit {

                    guard unit.count <= 24, !unit.contains("\0"), !unit.contains("\n"), !unit.contains("\r") else {

                        return .invalidSchema(reason: "Stepper '\(key)' unit must be single-line and <= 24 characters.")

                    }

                }
                return nil
            },
            readValue: { .int($0[keyPath: binding]) },
            valuesEqual: { $0[keyPath: binding] == $1[keyPath: binding] },
            copyValue: { from, to in to[keyPath: binding] = from[keyPath: binding] },
            validateInState: { state in checkInt(state[keyPath: binding]) },
            encodeFromState: { state in try JSONEncoder().encode(state[keyPath: binding]) },
            decodeIntoState: { data, state in
                guard let decoded = try? JSONDecoder().decode(Int.self, from: data) else {

                    return .decodingFailed("Expected JSON integer.")

                }
                if let err = checkInt(decoded) { return .validationFailed(err) }
                state[keyPath: binding] = decoded
                return nil
            },
            applyWireValue: { raw, state in
                // Host SwiftUI Slider/Stepper leaves serialize Double values ("45.0") even when
                // backed by an integer preference; accept exact whole numbers and reject fractions.
                guard let parsed = SettingsFormSchemaValidator.parseStrictFiniteDouble(raw) else {

                    return .malformed("Integer field '\(key)' requires a finite numeric wire value.")

                }
                let rounded = parsed.rounded()
                guard abs(parsed - rounded) <= 1e-6 else {

                    return .malformed("Integer field '\(key)' requires a whole number, received '\(raw)'.")

                }
                guard rounded >= Double(Int.min), rounded < Double(Int.max) else {

                    return .invalid("Value '\(raw)' is outside valid integer bounds.")

                }
                let intValue = Int(rounded)
                if let err = checkInt(intValue) { return .invalid(err) }
                state[keyPath: binding] = intValue
                return .valid(())
            },
            renderControl: { state, actionID in
                let control: MacHooViewNode
                if isStepper {

                    control = MacHooStepper(
                        key: key,
                        title: title,
                        value: Double(state[keyPath: binding]),
                        min: minDouble,
                        max: maxDouble,
                        step: stepDouble,
                        unit: unit,
                        actionID: actionID
                    )

                } else {

                    control = MacHooSlider(
                        key: key,
                        title: title,
                        value: Double(state[keyPath: binding]),
                        in: minDouble...maxDouble,
                        step: stepDouble,
                        actionID: actionID
                    )

                }
                return SettingsField.wrapWithHelpText(control, helpText: helpText)
            }
        )

    }

    private static func doubleRangeField(
        key: String,
        title: String,
        helpText: String?,
        binding: WritableKeyPath<State, Double> & Sendable,
        range: ClosedRange<Double>,
        step: Double?,
        isStepper: Bool,
        unit: String?,
        includeInBackup: Bool,
        validate: (@Sendable (Double) -> String?)?
    ) -> SettingsField<State> {

        let normalizeAndCheck: @Sendable (Double) -> Result<Double, SettingsValidationMessage> = { rawValue in
            guard rawValue.isFinite else {

                return .failure(SettingsValidationMessage("Value must be finite."))

            }
            let normalizedZero = rawValue == 0 ? 0.0 : rawValue
            guard range.contains(normalizedZero) else {

                return .failure(
                    SettingsValidationMessage("Value \(normalizedZero) must be within \(range.lowerBound)...\(range.upperBound).")
                )

            }
            var canonical = normalizedZero
            if let step {

                // Allow tiny IEEE-754 drift (e.g. 3 * 0.05 = 0.15000000000000002) while rejecting genuinely off-step values.
                let steps = (normalizedZero - range.lowerBound) / step
                let nearestStep = steps.rounded()
                let upperBoundTolerance = min(1e-6, step * 1e-4)
                let isAtUpperBound = abs(normalizedZero - range.upperBound) <= upperBoundTolerance
                if abs(steps - nearestStep) <= 1e-4 {

                    let snapped = range.lowerBound + nearestStep * step
                    canonical = min(max(snapped == 0 ? 0.0 : snapped, range.lowerBound), range.upperBound)

                } else if isAtUpperBound {

                    canonical = range.upperBound == 0 ? 0.0 : range.upperBound

                } else {

                    return .failure(
                        SettingsValidationMessage("Value \(normalizedZero) must align with step \(step).")
                    )

                }

            }
            if let err = validate?(canonical) {

                return .failure(SettingsValidationMessage(err))

            }
            return .success(canonical)
        }

        return SettingsField(
            key: key,
            title: title,
            helpText: helpText,
            includeInBackup: includeInBackup,
            backupCategory: .double,
            visibilityPredicate: { _ in true },
            validateConfig: {
                let span = range.upperBound - range.lowerBound
                guard range.lowerBound.isFinite,
                      range.upperBound.isFinite,
                      range.lowerBound >= MacHooUIValidationLimits.minNumericValue,
                      range.upperBound <= MacHooUIValidationLimits.maxNumericValue,
                      range.upperBound > range.lowerBound,
                      span.isFinite,
                      span >= MacHooUIValidationLimits.minNumericSpan
                else {

                    return .invalidSchema(reason: "Double range '\(key)' requires finite bounds with upperBound > lowerBound.")

                }
                if let step {

                    guard step.isFinite, step >= MacHooUIValidationLimits.minNumericSpan, step <= span else {

                        return .invalidSchema(reason: "Numeric field '\(key)' step must be finite, positive, and <= range span.")

                    }

                } else if isStepper {

                    return .invalidSchema(reason: "Stepper '\(key)' requires an explicit positive step.")

                }
                if let unit {

                    guard unit.count <= 24, !unit.contains("\0"), !unit.contains("\n"), !unit.contains("\r") else {

                        return .invalidSchema(reason: "Stepper '\(key)' unit must be single-line and <= 24 characters.")

                    }

                }
                return nil
            },
            readValue: { .double($0[keyPath: binding]) },
            valuesEqual: { $0[keyPath: binding] == $1[keyPath: binding] },
            copyValue: { from, to in to[keyPath: binding] = from[keyPath: binding] },
            validateInState: { state in
                switch normalizeAndCheck(state[keyPath: binding]) {
                case .success: return nil
                case .failure(let message): return message.text
                }
            },
            encodeFromState: { state in
                let value = state[keyPath: binding]
                return try JSONEncoder().encode(value == 0 ? 0.0 : value)
            },
            decodeIntoState: { data, state in
                guard let decoded = try? JSONDecoder().decode(Double.self, from: data) else {

                    return .decodingFailed("Expected JSON number.")

                }
                switch normalizeAndCheck(decoded) {
                case .success(let canonical):
                    state[keyPath: binding] = canonical
                    return nil
                case .failure(let message):
                    return .validationFailed(message.text)
                }
            },
            applyWireValue: { raw, state in
                guard let parsed = SettingsFormSchemaValidator.parseStrictFiniteDouble(raw) else {

                    return .malformed("Numeric field '\(key)' requires a finite decimal value.")

                }
                switch normalizeAndCheck(parsed) {
                case .success(let canonical):
                    state[keyPath: binding] = canonical
                    return .valid(())
                case .failure(let message):
                    return .invalid(message.text)
                }
            },
            renderControl: { state, actionID in
                let control: MacHooViewNode
                if isStepper, let step {

                    control = MacHooStepper(
                        key: key,
                        title: title,
                        value: state[keyPath: binding],
                        min: range.lowerBound,
                        max: range.upperBound,
                        step: step,
                        unit: unit,
                        actionID: actionID
                    )

                } else {

                    control = MacHooSlider(
                        key: key,
                        title: title,
                        value: state[keyPath: binding],
                        in: range,
                        step: step,
                        actionID: actionID
                    )

                }
                return SettingsField.wrapWithHelpText(control, helpText: helpText)
            }
        )

    }

    // MARK: - Private AST Wrapping Helpers

    private static func wrapWithHelpText(_ control: MacHooViewNode, helpText: String?) -> MacHooViewNode {

        guard let helpText, !helpText.isEmpty else { return control }
        return MacHooVStack(spacing: 3, alignment: .leading) {
            control
            MacHooText(helpText, style: .caption, weight: .regular)
        }

    }

    private static func wrapLabeledControl(
        title: String,
        control: MacHooViewNode,
        helpText: String?
    ) -> MacHooViewNode {

        MacHooVStack(spacing: 4, alignment: .leading) {
            MacHooText(title, style: .caption, weight: .medium, lineLimit: 1)
            control
            if let helpText, !helpText.isEmpty {

                MacHooText(helpText, style: .caption, weight: .regular)

            }
        }

    }

}

private struct SettingsValidationMessage: Error, Sendable {

    let text: String

    init(_ text: String) { self.text = text }

}

// MARK: - Result Builders

/// Composes `[SettingsField<State>]` lists using Swift result-builder syntax.
@resultBuilder
public enum SettingsFieldBuilder<State: Sendable> {

    /// Combines sequential field expressions into a flat ordered list.
    public static func buildBlock(_ components: [SettingsField<State>]...) -> [SettingsField<State>] {

        components.flatMap { $0 }

    }

    /// Lifts a single `SettingsField` into a one-element list.
    public static func buildExpression(_ expression: SettingsField<State>) -> [SettingsField<State>] {

        [expression]

    }

    /// Passes an existing array of fields straight through the builder.
    public static func buildExpression(_ expression: [SettingsField<State>]) -> [SettingsField<State>] {

        expression

    }

    /// Resolves an optional `if` branch to its fields or an empty list.
    public static func buildOptional(_ component: [SettingsField<State>]?) -> [SettingsField<State>] {

        component ?? []

    }

    /// Resolves the first branch of an `if`/`else` statement.
    public static func buildEither(first component: [SettingsField<State>]) -> [SettingsField<State>] {

        component

    }

    /// Resolves the second branch of an `if`/`else` statement.
    public static func buildEither(second component: [SettingsField<State>]) -> [SettingsField<State>] {

        component

    }

    /// Flattens fields emitted by a `for` loop.
    public static func buildArray(_ components: [[SettingsField<State>]]) -> [SettingsField<State>] {

        components.flatMap { $0 }

    }

}

/// Composes `[SettingsSection<State>]` lists using Swift result-builder syntax.
@resultBuilder
public enum SettingsSectionBuilder<State: Sendable> {

    /// Combines sequential section expressions into a flat ordered list.
    public static func buildBlock(_ components: [SettingsSection<State>]...) -> [SettingsSection<State>] {

        components.flatMap { $0 }

    }

    /// Lifts a single `SettingsSection` into a one-element list.
    public static func buildExpression(_ expression: SettingsSection<State>) -> [SettingsSection<State>] {

        [expression]

    }

    /// Passes an existing array of sections straight through the builder.
    public static func buildExpression(_ expression: [SettingsSection<State>]) -> [SettingsSection<State>] {

        expression

    }

    /// Resolves an optional `if` branch to its sections or an empty list.
    public static func buildOptional(_ component: [SettingsSection<State>]?) -> [SettingsSection<State>] {

        component ?? []

    }

    /// Resolves the first branch of an `if`/`else` statement.
    public static func buildEither(first component: [SettingsSection<State>]) -> [SettingsSection<State>] {

        component

    }

    /// Resolves the second branch of an `if`/`else` statement.
    public static func buildEither(second component: [SettingsSection<State>]) -> [SettingsSection<State>] {

        component

    }

    /// Flattens sections emitted by a `for` loop.
    public static func buildArray(_ components: [[SettingsSection<State>]]) -> [SettingsSection<State>] {

        components.flatMap { $0 }

    }

}

// MARK: - Settings Section

/// Groups related `SettingsField` declarations into a visual Preferences card or collapsible disclosure.
public struct SettingsSection<State: Sendable>: Sendable {

    // MARK: - Properties

    /// Stable section identifier unique within the owning `SettingsFormSchema`.
    public let id: String

    /// Section heading rendered at the top of the card or disclosure (`1...128` characters).
    public let title: String

    /// Optional subtitle shown beneath `title` (`<= 256` characters).
    public let subtitle: String?

    /// Optional explanatory footer caption shown beneath the section's fields (`<= 512` characters).
    public let footer: String?

    /// Optional SF Symbol icon rendered beside `title`.
    public let symbolName: String?

    /// Renders this section inside a collapsible `.disclosure` container when `true`.
    public let isCollapsible: Bool

    /// Initial expansion state when `isCollapsible` is `true`.
    public let initiallyExpanded: Bool

    /// Emits a section-scoped reset button when `true`.
    public let showsResetButton: Bool

    /// Label for the section reset button when `showsResetButton` is `true`.
    public let resetButtonTitle: String

    /// Ordered fields contained inside this section.
    public let fields: [SettingsField<State>]

    let visibilityPredicate: @Sendable (State) -> Bool

    // MARK: - Initialization

    /// Creates a settings section grouping related fields.
    ///
    /// - Parameters:
    ///   - id: Unique section identifier (`1...96` characters).
    ///   - title: Section heading (`1...128` characters).
    ///   - subtitle: Optional secondary subtitle (`<= 256` characters).
    ///   - footer: Optional footer caption (`<= 512` characters).
    ///   - symbolName: Optional SF Symbol name displayed beside `title`.
    ///   - isCollapsible: Pass `true` to render as a collapsible `.disclosure`. Defaults to `false`.
    ///   - initiallyExpanded: Initial expansion state when collapsible. Defaults to `false`.
    ///   - showsResetButton: Pass `true` to emit a section-scoped reset button. Defaults to `false`.
    ///   - resetButtonTitle: Label for the section reset button. Defaults to `"Reset Section"`.
    ///   - fields: Result-builder closure declaring the section's fields.
    public init(
        id: String,
        title: String,
        subtitle: String? = nil,
        footer: String? = nil,
        symbolName: String? = nil,
        isCollapsible: Bool = false,
        initiallyExpanded: Bool = false,
        showsResetButton: Bool = false,
        resetButtonTitle: String = "Reset Section",
        @SettingsFieldBuilder<State> fields: () -> [SettingsField<State>]
    ) {

        self.id                  = id
        self.title               = title
        self.subtitle            = subtitle
        self.footer              = footer
        self.symbolName          = symbolName
        self.isCollapsible       = isCollapsible
        self.initiallyExpanded   = initiallyExpanded
        self.showsResetButton    = showsResetButton
        self.resetButtonTitle    = resetButtonTitle
        self.fields              = fields()
        self.visibilityPredicate = { _ in true }

    }

    private init(
        id: String,
        title: String,
        subtitle: String?,
        footer: String?,
        symbolName: String?,
        isCollapsible: Bool,
        initiallyExpanded: Bool,
        showsResetButton: Bool,
        resetButtonTitle: String,
        fields: [SettingsField<State>],
        visibilityPredicate: @escaping @Sendable (State) -> Bool
    ) {

        self.id                  = id
        self.title               = title
        self.subtitle            = subtitle
        self.footer              = footer
        self.symbolName          = symbolName
        self.isCollapsible       = isCollapsible
        self.initiallyExpanded   = initiallyExpanded
        self.showsResetButton    = showsResetButton
        self.resetButtonTitle    = resetButtonTitle
        self.fields              = fields
        self.visibilityPredicate = visibilityPredicate

    }

    // MARK: - Visibility

    /// Restricts this section (and every field inside it) so it is visible only when `predicate` returns `true`.
    ///
    /// - Parameter predicate: Pure visibility predicate evaluated against committed `State`.
    ///
    /// - Returns: A copy of this section with the additional visibility predicate combined via logical AND.
    public func visibleWhen(_ predicate: @escaping @Sendable (State) -> Bool) -> SettingsSection<State> {

        let existing = visibilityPredicate
        return SettingsSection(
            id: id,
            title: title,
            subtitle: subtitle,
            footer: footer,
            symbolName: symbolName,
            isCollapsible: isCollapsible,
            initiallyExpanded: initiallyExpanded,
            showsResetButton: showsResetButton,
            resetButtonTitle: resetButtonTitle,
            fields: fields,
            visibilityPredicate: { state in existing(state) && predicate(state) }
        )

    }

    /// Restricts this section so it is visible only while the Boolean property at `keyPath` is `true`.
    ///
    /// - Parameter keyPath: Sendable Boolean key path on `State`.
    ///
    /// - Returns: A copy of this section visible only when `state[keyPath: keyPath]` is `true`.
    public func visibleWhen(_ keyPath: KeyPath<State, Bool> & Sendable) -> SettingsSection<State> {

        visibleWhen { $0[keyPath: keyPath] }

    }

    /// Evaluates this section's own visibility predicate against `state`.
    ///
    /// - Parameter state: Form state to evaluate.
    ///
    /// - Returns: `true` when the section predicate succeeds.
    public func isVisible(in state: State) -> Bool {

        visibilityPredicate(state)

    }

}

// MARK: - Settings Form Schema

/// Represents a validated, immutable declaration of a plugin's native settings form, defaults,
/// conditional visibility rules, validation constraints, and portable `PluginBackupSchema`.
public struct SettingsFormSchema<State: Sendable>: Sendable {

    // MARK: - Internal Entry

    struct IndexedField: Sendable {

        let fieldIndex: Int
        let sectionIndex: Int
        let field: SettingsField<State>

    }

    // MARK: - Properties

    /// Stable `MacHooSurfaceKind.settingsForm` surface identifier scoped to the owning plugin.
    public let surfaceID: String

    /// Display title rendered in the host Preferences section header (`1...128` characters).
    public let title: String

    /// Optional subtitle accompanying the surface registration.
    public let subtitle: String?

    /// Optional SF Symbol name associated with the settings surface.
    public let symbolName: String?

    /// Optional key prefix prepended to every field key when reading/writing `PluginStorage`.
    public let storagePrefix: String

    /// Emits a form-level reset button restoring every declared field back to `defaults` when `true`.
    public let showsResetButton: Bool

    /// Label displayed on the form-level reset button when `showsResetButton` is `true`.
    public let resetButtonTitle: String

    /// Semantic button role applied to reset buttons.
    public let resetButtonRole: MacHooActionRole

    /// Validated default values used for unset storage keys and reset actions.
    public let defaults: State

    /// Ordered sections declared in this schema.
    public let sections: [SettingsSection<State>]

    let validateState: (@Sendable (State) -> String?)?
    let indexedFields: [IndexedField]
    let fieldIndexByKey: [String: Int]
    let sectionIndexByID: [String: Int]

    // MARK: - Initialization

    /// Creates and eagerly validates a declarative settings form schema.
    ///
    /// Rejects empty schemas, duplicate section IDs or field keys, invalid identifiers or wire bounds,
    /// and any default value that fails field-level or cross-field validation.
    ///
    /// - Parameters:
    ///   - surfaceID: Stable surface identifier for `MacHooSurfaceKind.settingsForm`.
    ///   - title: Preferences section title (`1...128` characters).
    ///   - subtitle: Optional secondary subtitle (`<= 256` characters).
    ///   - symbolName: Optional SF Symbol name for the surface.
    ///   - storagePrefix: Optional storage key prefix isolating sibling forms inside one plugin. Defaults to `""`.
    ///   - showsResetButton: Pass `true` to include a form-wide reset button. Defaults to `true`.
    ///   - resetButtonTitle: Title for the form-wide reset button. Defaults to `"Reset to Defaults"`.
    ///   - resetButtonRole: Visual role for reset buttons. Defaults to `.standard`.
    ///   - defaults: Default `State` instance; every declared field's default is validated immediately.
    ///   - validateState: Optional cross-field validator returning an error message on invalid combinations.
    ///   - sections: Result-builder closure producing the form's sections.
    ///
    /// - Throws: `SettingsFormError` when any schema invariant or default value validation fails.
    public init(
        surfaceID: String,
        title: String,
        subtitle: String? = nil,
        symbolName: String? = nil,
        storagePrefix: String = "",
        showsResetButton: Bool = true,
        resetButtonTitle: String = "Reset to Defaults",
        resetButtonRole: MacHooActionRole = .standard,
        defaults: State,
        validateState: (@Sendable (State) -> String?)? = nil,
        @SettingsSectionBuilder<State> sections: () -> [SettingsSection<State>]
    ) throws(SettingsFormError) {

        try SettingsFormSchemaValidator.validateIdentifier(surfaceID, field: "surfaceID")
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, title.count <= 128 else {

            throw .invalidSchema(reason: "Form title must be 1...128 characters.")

        }
        if let subtitle, (subtitle.count > 256 || subtitle.contains("\0")) {

            throw .invalidSchema(reason: "Form subtitle must be <= 256 characters without NUL bytes.")

        }
        if let symbolName {

            try SettingsFormSchemaValidator.validateIdentifier(symbolName, field: "form symbolName")

        }
        if !storagePrefix.isEmpty {

            guard storagePrefix.count <= 64,
                  storagePrefix.trimmingCharacters(in: .whitespacesAndNewlines) == storagePrefix,
                  !storagePrefix.contains("\0"),
                  !storagePrefix.contains("\n"),
                  !storagePrefix.contains("\r")
            else {

                throw .invalidSchema(reason: "storagePrefix must be <= 64 single-line characters without outer whitespace.")

            }

        }
        guard !resetButtonTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              resetButtonTitle.count <= 128
        else {

            throw .invalidSchema(reason: "resetButtonTitle must be 1...128 characters.")

        }

        let builtSections = sections()
        guard !builtSections.isEmpty else {

            throw .invalidSchema(reason: "SettingsFormSchema requires at least one section.")

        }

        var sectionMap: [String: Int] = [:]
        var fieldMap: [String: Int]   = [:]
        var flattened: [IndexedField] = []

        for (sectionIdx, section) in builtSections.enumerated() {

            try SettingsFormSchemaValidator.validateScopedIdentifier(
                section.id,
                field: "section id",
                maxLength: 96
            )
            guard sectionMap[section.id] == nil else {

                throw .duplicateSectionID(section.id)

            }
            sectionMap[section.id] = sectionIdx

            guard !section.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  section.title.count <= 128
            else {

                throw .invalidSchema(reason: "Section '\(section.id)' title must be 1...128 characters.")

            }
            if let sub = section.subtitle, (sub.count > 256 || sub.contains("\0")) {

                throw .invalidSchema(reason: "Section '\(section.id)' subtitle must be <= 256 characters.")

            }
            if let footer = section.footer, (footer.count > 512 || footer.contains("\0")) {

                throw .invalidSchema(reason: "Section '\(section.id)' footer must be <= 512 characters.")

            }
            if let symbol = section.symbolName {

                try SettingsFormSchemaValidator.validateIdentifier(symbol, field: "section '\(section.id)' symbolName")

            }
            guard !section.resetButtonTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  section.resetButtonTitle.count <= 128
            else {

                throw .invalidSchema(reason: "Section '\(section.id)' resetButtonTitle must be 1...128 characters.")

            }
            guard !section.fields.isEmpty else {

                throw .invalidSchema(reason: "Section '\(section.id)' must declare at least one field.")

            }

            for field in section.fields {

                try SettingsFormSchemaValidator.validateScopedIdentifier(
                    field.key,
                    field: "field key",
                    maxLength: 96
                )
                let combinedStorageKey = storagePrefix + field.key
                guard combinedStorageKey.count <= MacHooUIValidationLimits.maxIdentifierLength else {

                    throw .invalidSchema(
                        reason: "Combined storage key '\(combinedStorageKey)' exceeded \(MacHooUIValidationLimits.maxIdentifierLength) characters."
                    )

                }
                guard fieldMap[field.key] == nil else {

                    throw .duplicateFieldKey(field.key)

                }
                guard !field.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      field.title.count <= 128
                else {

                    throw .invalidSchema(reason: "Field '\(field.key)' title must be 1...128 characters.")

                }
                if let help = field.helpText, (help.count > 256 || help.contains("\0")) {

                    throw .invalidSchema(reason: "Field '\(field.key)' helpText must be <= 256 characters.")

                }
                if let configError = field.validateConfig() {

                    throw configError

                }

                if let defaultError = field.validateInState(defaults) {

                    throw .invalidDefaultValue(key: field.key, reason: defaultError)

                }

                let idx = flattened.count
                fieldMap[field.key] = idx
                flattened.append(IndexedField(fieldIndex: idx, sectionIndex: sectionIdx, field: field))

            }

        }

        if let crossError = validateState?(defaults) {

            throw .invalidDefaultValue(key: nil, reason: crossError)

        }

        self.surfaceID        = surfaceID
        self.title            = title
        self.subtitle         = subtitle
        self.symbolName       = symbolName
        self.storagePrefix    = storagePrefix
        self.showsResetButton = showsResetButton
        self.resetButtonTitle = resetButtonTitle
        self.resetButtonRole  = resetButtonRole
        self.defaults         = defaults
        self.sections         = builtSections
        self.validateState    = validateState
        self.indexedFields    = flattened
        self.fieldIndexByKey  = fieldMap
        self.sectionIndexByID = sectionMap

    }

    // MARK: - Derived Metadata & Inspection

    /// Ordered schema field keys across all declared sections.
    public var allFieldKeys: [String] {

        indexedFields.map(\.field.key)

    }

    /// Set of `PluginStorage` keys owned by this schema (incorporating `storagePrefix`).
    public var allStorageKeys: Set<String> {

        Set(indexedFields.map { storagePrefix + $0.field.key })

    }

    /// Derives a deterministic `PluginBackupSchema` from every field with `includeInBackup == true`.
    public var backupSchema: PluginBackupSchema {

        var boolKeys: [String]   = []
        var intKeys: [String]    = []
        var doubleKeys: [String] = []
        var stringKeys: [String] = []

        for entry in indexedFields where entry.field.includeInBackup {

            let key = storagePrefix + entry.field.key
            switch entry.field.backupCategory {
            case .bool:   boolKeys.append(key)
            case .int:    intKeys.append(key)
            case .double: doubleKeys.append(key)
            case .string: stringKeys.append(key)
            }

        }

        return PluginBackupSchema(
            boolKeys: boolKeys,
            intKeys: intKeys,
            doubleKeys: doubleKeys,
            stringKeys: stringKeys
        )

    }

    /// Resolves the `PluginStorage` key corresponding to a schema `fieldKey`.
    ///
    /// - Parameter fieldKey: Field key declared in this schema.
    ///
    /// - Returns: The storage key with `storagePrefix` applied.
    public func storageKey(for fieldKey: String) -> String {

        storagePrefix + fieldKey

    }

    /// Returns whether the section identified by `sectionID` is visible and has at least one visible field in `state`.
    ///
    /// - Parameters:
    ///   - sectionID: Section identifier to check.
    ///   - state: Candidate or committed form state.
    ///
    /// - Returns: `true` when the section exists, passes its visibility predicate, and contains a visible field.
    public func isSectionVisible(_ sectionID: String, in state: State) -> Bool {

        guard let idx = sectionIndexByID[sectionID] else { return false }
        let section = sections[idx]
        guard section.isVisible(in: state) else { return false }
        return section.fields.contains { $0.isVisible(in: state) }

    }

    /// Returns whether the field identified by `fieldKey` and its enclosing section are both visible in `state`.
    ///
    /// - Parameters:
    ///   - fieldKey: Field key to check.
    ///   - state: Candidate or committed form state.
    ///
    /// - Returns: `true` when the field exists and both section and field visibility predicates return `true`.
    public func isFieldVisible(_ fieldKey: String, in state: State) -> Bool {

        guard let idx = fieldIndexByKey[fieldKey] else { return false }
        let entry = indexedFields[idx]
        return sections[entry.sectionIndex].isVisible(in: state) && entry.field.isVisible(in: state)

    }

    /// Validates every declared field and the optional cross-field rule against `state`.
    ///
    /// - Parameter state: Candidate state to validate.
    ///
    /// - Throws: `SettingsFormError.validationFailed` on the first failing field or cross-field rule.
    public func validate(_ state: State) throws(SettingsFormError) {

        for entry in indexedFields {

            if let error = entry.field.validateInState(state) {

                throw .validationFailed(key: entry.field.key, reason: error)

            }

        }
        if let crossError = validateState?(state) {

            throw .validationFailed(key: nil, reason: crossError)

        }

    }

}

// MARK: - Internal Validation Helpers

enum SettingsFormSchemaValidator {

    static func validateIdentifier(_ value: String, field: String) throws(SettingsFormError) {

        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed == value,
              value.count <= MacHooUIValidationLimits.maxIdentifierLength,
              !value.contains("\0"),
              !value.contains("\n"),
              !value.contains("\r")
        else {

            throw .invalidSchema(reason: "\(field) must be a non-empty single-line identifier without outer whitespace.")

        }

    }

    static func validateScopedIdentifier(
        _ value: String,
        field: String,
        maxLength: Int
    ) throws(SettingsFormError) {

        try validateIdentifier(value, field: field)
        guard value.count <= maxLength else {

            throw .invalidSchema(reason: "\(field) '\(value)' exceeded maximum length of \(maxLength) characters.")

        }

    }

    /// Parses a decimal floating-point wire string while rejecting NaN, infinity, whitespace padding, and hex literals.
    static func parseStrictFiniteDouble(_ raw: String) -> Double? {

        guard !raw.isEmpty,
              raw.count <= 64,
              raw.unicodeScalars.allSatisfy({ scalar in
                  let v = scalar.value
                  return (v >= 48 && v <= 57) || v == 46 || v == 43 || v == 45 || v == 101 || v == 69
              }),
              let value = Double(raw),
              value.isFinite
        else {

            return nil

        }
        return value

    }

}
