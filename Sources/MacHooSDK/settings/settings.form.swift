import CryptoKit
import Foundation
import MacHooUI

// MARK: - Live Settings Form Binding

/// Binds a declarative `SettingsFormSchema` to a plugin's scoped `PluginStorage` and `settingsForm` surface.
///
/// `SettingsForm` guarantees:
/// - **Commit-before-visibility:** mutations validate and persist to `PluginStorage` before `values`,
///   `revision`, rendered ASTs, or `onChange` observers reflect the change.
/// - **Rollback on persistence error:** multi-key commits and resets snapshot prior raw bytes and restore
///   them if any write fails.
/// - **Defense-in-depth action guarding:** every emitted control embeds a surface-scoped revision token;
///   plugin/surface mismatches, malformed payloads, duplicate replays, stale revisions, and actions
///   targeting hidden fields or sections are rejected without mutating state or storage.
@MainActor
public final class SettingsForm<State: Sendable> {

    // MARK: - Private Types

    private struct ActionFingerprint: Hashable {

        let actionID: String
        let parameters: [(String, String)]

        init(actionID: String, parameters: [String: String]) {

            self.actionID   = actionID
            // Exclude host-injected `surfaceID` so identical replays match regardless of transport metadata.
            self.parameters = parameters
                .filter { $0.key != "surfaceID" }
                .sorted { $0.key < $1.key }

        }

        static func == (lhs: ActionFingerprint, rhs: ActionFingerprint) -> Bool {

            guard lhs.actionID == rhs.actionID, lhs.parameters.count == rhs.parameters.count else {

                return false

            }
            for (l, r) in zip(lhs.parameters, rhs.parameters) {

                if l.0 != r.0 || l.1 != r.1 { return false }

            }
            return true

        }

        func hash(into hasher: inout Hasher) {

            hasher.combine(actionID)
            for (key, value) in parameters {

                hasher.combine(key)
                hasher.combine(value)

            }

        }

    }

    private enum ParsedActionTarget {

        case field(Int)
        case resetAll
        case resetSection(Int)

    }

    // MARK: - Constants

    private static var maxRecordedFingerprints: Int { 64 }

    // MARK: - Properties

    /// Reverse-DNS identifier of the plugin owning this settings form and storage namespace.
    public let pluginID: String

    /// Validated declarative schema defining sections, fields, defaults, and constraints.
    public let schema: SettingsFormSchema<State>

    /// Current committed settings state; updated only after persistence succeeds.
    public private(set) var values: State

    /// Monotonically increasing revision embedded in emitted control action IDs.
    public private(set) var revision: UInt64 = 1

    /// Non-fatal hydration issues recorded during the most recent load from `PluginStorage`.
    public private(set) var loadIssues: [SettingsFormLoadIssue] = []

    /// Emits typed change payloads strictly after persistence commits succeed.
    public let onChange = MacHooSignal<SettingsFormChange<State>>()

    private let storage: any PluginStorage
    private var baseline: [String: Data]
    private let formTag: String
    private let isContinuousField: [Bool]
    private var fieldActionRevisions: [UInt64]
    private var activeContinuousFieldIndex: Int?
    private var activeContinuousLastFingerprint: ActionFingerprint?
    private var processedFingerprints: Set<ActionFingerprint> = []
    private var fingerprintOrder: [ActionFingerprint]         = []

    // MARK: - Lifecycle

    /// Creates a live settings form binding and hydrates committed values from `storage`.
    ///
    /// Corrupt or out-of-range persisted keys fall back safely to `schema.defaults` and are reported
    /// in `loadIssues` without mutating `storage`.
    ///
    /// - Parameters:
    ///   - pluginID: Optional explicit plugin ID; defaults to `storage.pluginID`. When supplied, must match `storage.pluginID`.
    ///   - schema: Validated `SettingsFormSchema` defining the form.
    ///   - storage: Scoped `PluginStorage` backing persisted preference entries.
    ///
    /// - Throws: `SettingsFormError.pluginIDMismatch` if `pluginID != storage.pluginID`,
    ///   `MacHooError.invalidManifest` if `pluginID` is not a valid reverse-DNS identifier, or
    ///   `SettingsFormError.astValidationFailed` if the initial form AST exceeds wire limits.
    public init(
        pluginID: String? = nil,
        schema: SettingsFormSchema<State>,
        storage: any PluginStorage
    ) throws {

        let resolvedPluginID = pluginID ?? storage.pluginID
        guard resolvedPluginID == storage.pluginID else {

            throw SettingsFormError.pluginIDMismatch(expected: resolvedPluginID, actual: storage.pluginID)

        }
        try PluginManifest.validatePluginID(resolvedPluginID)

        self.pluginID             = resolvedPluginID
        self.schema               = schema
        self.storage              = storage
        self.formTag              = Self.makeFormTag(pluginID: resolvedPluginID, surfaceID: schema.surfaceID)
        self.isContinuousField    = schema.indexedFields.map {
            Self.isContinuousControlNode($0.field.renderControl(schema.defaults, "probe"))
        }
        let initialFieldRevisions = Array(repeating: UInt64(1), count: schema.indexedFields.count)
        self.fieldActionRevisions = initialFieldRevisions

        let hydrated    = try Self.hydrate(schema: schema, storage: storage)
        self.baseline   = hydrated.raw
        self.values     = hydrated.state
        self.loadIssues = hydrated.issues

        // Verify eagerly that the initial rendered AST satisfies all wire depth and node-count limits.
        do {

            _ = try buildValidatedSurfacePayload(
                for: hydrated.state,
                formRevision: 1,
                fieldRevisions: initialFieldRevisions
            )

        } catch let error {

            // If externally persisted storage enabled a conditional state whose AST exceeds wire limits
            // while schema defaults remain valid, fall back to defaults instead of locking out launch.
            let hydratedDiffersFromDefaults = !collectFieldChanges(
                from: schema.defaults,
                to: hydrated.state,
                entries: schema.indexedFields
            ).isEmpty
            guard hydratedDiffersFromDefaults else { throw error }

            _ = try buildValidatedSurfacePayload(
                for: schema.defaults,
                formRevision: 1,
                fieldRevisions: initialFieldRevisions
            )
            self.values     = schema.defaults
            self.loadIssues = hydrated.issues + [
                SettingsFormLoadIssue(
                    key: nil,
                    kind: .crossFieldValidationFailed(
                        error.errorDescription ?? "Hydrated settings form AST exceeded wire limits."
                    )
                )
            ]

        }

    }

    // MARK: - Typed Observation

    /// Subscribes to committed changes affecting a single typed property on `State`.
    ///
    /// - Parameters:
    ///   - keyPath: Sendable equatable property key path to watch.
    ///   - handler: Main-actor callback receiving `(oldValue, newValue)` strictly after commit.
    ///
    /// - Returns: An owned `MacHooSubscription` token that disconnects automatically on release.
    @discardableResult
    public func onChange<Value: Equatable & Sendable>(
        of keyPath: KeyPath<State, Value> & Sendable,
        handler: @escaping @MainActor (Value, Value) -> Void
    ) -> MacHooSubscription {

        onChange.connect { change in
            let old = change.previous[keyPath: keyPath]
            let new = change.current[keyPath: keyPath]
            if old != new {

                handler(old, new)

            }
        }

    }

    // MARK: - Declarative Surface Rendering

    /// Generates and validates the current declarative `MacHooViewNode` tree for committed `values`.
    ///
    /// Hidden fields and sections with zero visible fields are omitted cleanly so the host never renders
    /// inactive controls and host-side `action_ids` extraction enforces the same visibility boundary.
    ///
    /// - Returns: A validated `MacHooViewNode` representing the current settings form.
    ///
    /// - Throws: `SettingsFormError.astValidationFailed` if the generated tree violates `MacHooUIValidationLimits`.
    public func renderNode() throws(SettingsFormError) -> MacHooViewNode {

        try buildValidatedNode(
            for: values,
            formRevision: revision,
            fieldRevisions: fieldActionRevisions
        )

    }

    /// Builds a wire-validated `SurfaceUpsertPayload` targeting `MacHooSurfaceKind.settingsForm`.
    ///
    /// - Returns: A validated `SurfaceUpsertPayload` ready for `context.capabilities.surfaces.publishSurface(_:)`.
    ///
    /// - Throws: `SettingsFormError.astValidationFailed` if validation fails.
    public func makeSurfacePayload() throws(SettingsFormError) -> SurfaceUpsertPayload {

        try buildValidatedSurfacePayload(
            for: values,
            formRevision: revision,
            fieldRevisions: fieldActionRevisions
        )

    }

    /// Publishes the current `settingsForm` surface to `context.capabilities.surfaces`.
    ///
    /// - Parameter context: Active host context for the owning plugin.
    ///
    /// - Throws: `SettingsFormError.astValidationFailed` or any IPC/capability transport error.
    public func publish(to context: any MacHooHostContext) async throws {

        let payload = try makeSurfacePayload()
        try await context.capabilities.surfaces.publishSurface(payload)

    }

    // MARK: - Action Handling

    /// Validates, persists, and commits an incoming `PluginAction` synchronously against `storage`.
    ///
    /// Unrelated actions (those not targeting this settings form) return `.ignored` so plugins can chain
    /// `SettingsForm` alongside other action routes cleanly.
    ///
    /// - Parameter action: Incoming action from the host Preferences surface or simulator.
    ///
    /// - Returns: A typed `SettingsFormActionResult` describing whether the action committed, was a no-op,
    ///   was ignored, or was rejected with an exact reason.
    public func apply(_ action: PluginAction) -> SettingsFormActionResult<State> {

        guard action.pluginID == pluginID else {

            return .rejected(.pluginMismatch(expected: pluginID, actual: action.pluginID))

        }

        let expectedPrefix = "mhsf.\(formTag)."
        if !action.actionID.hasPrefix(expectedPrefix) {

            // Catch tampered or cross-surface form actions explicitly addressed to this surfaceID,
            // while letting unrelated plugin actions (`"timer.toggle"`, etc.) pass through as `.ignored`.
            let targetsThisSurface = action.parameters["surfaceID"] == schema.surfaceID
                || action.activityID == schema.surfaceID
            if targetsThisSurface && action.actionID.hasPrefix("mhsf.") {

                return .rejected(.malformedAction(reason: "Action '\(action.actionID)' does not match this settings form."))

            }
            return .ignored

        }

        if let paramSurfaceID = action.parameters["surfaceID"], paramSurfaceID != schema.surfaceID {

            return .rejected(.surfaceMismatch(expected: schema.surfaceID, actual: paramSurfaceID))

        }
        if let activityID = action.activityID, activityID != schema.surfaceID {

            return .rejected(.surfaceMismatch(expected: schema.surfaceID, actual: activityID))

        }

        let fingerprint = ActionFingerprint(actionID: action.actionID, parameters: action.parameters)
        if processedFingerprints.contains(fingerprint) {

            return .rejected(.duplicateAction(actionID: action.actionID))

        }

        let suffix = String(action.actionID.dropFirst(expectedPrefix.count))
        guard let (receivedRevision, target) = parseActionSuffix(suffix) else {

            return .rejected(.malformedAction(reason: "Malformed settings form action identifier '\(action.actionID)'."))

        }

        switch target {

        case .field(let fieldIndex):
            let expectedRevision = (fieldIndex >= 0 && fieldIndex < fieldActionRevisions.count)
                ? fieldActionRevisions[fieldIndex]
                : revision
            guard receivedRevision == expectedRevision else {

                return .rejected(.staleAction(expectedRevision: expectedRevision, receivedRevision: receivedRevision))

            }
            return applyFieldAction(
                action,
                fieldIndex: fieldIndex,
                fingerprint: fingerprint
            )

        case .resetAll:
            guard receivedRevision == revision else {

                return .rejected(.staleAction(expectedRevision: revision, receivedRevision: receivedRevision))

            }
            guard schema.showsResetButton else {

                return .rejected(.malformedAction(reason: "Form-wide reset is disabled on this schema."))

            }
            if let scope = action.parameters["scope"], scope != "all" {

                return .rejected(.malformedAction(reason: "Reset-all action scope mismatch '\(scope)'."))

            }
            return applyResetAction(scope: .all, actionID: action.actionID, fingerprint: fingerprint)

        case .resetSection(let sectionIndex):
            guard receivedRevision == revision else {

                return .rejected(.staleAction(expectedRevision: revision, receivedRevision: receivedRevision))

            }
            guard sectionIndex >= 0, sectionIndex < schema.sections.count else {

                return .rejected(.malformedAction(reason: "Section index \(sectionIndex) out of bounds."))

            }
            let section = schema.sections[sectionIndex]
            guard section.showsResetButton else {

                return .rejected(.malformedAction(reason: "Section '\(section.id)' reset is disabled."))

            }
            if let scope = action.parameters["scope"], scope != "section" {

                return .rejected(.malformedAction(reason: "Section reset action scope mismatch '\(scope)'."))

            }
            if let paramSectionID = action.parameters["sectionID"], paramSectionID != section.id {

                return .rejected(.malformedAction(reason: "Section reset parameter '\(paramSectionID)' did not match '\(section.id)'."))

            }
            guard schema.isSectionVisible(section.id, in: values) else {

                return .rejected(.hiddenSection(id: section.id))

            }
            return applyResetAction(scope: .section(id: section.id), actionID: action.actionID, fingerprint: fingerprint)

        }

    }

    /// Processes an incoming `PluginAction` and republishes the `settingsForm` surface on commit, reset,
    /// or validation/persistence rejection so optimistic host controls reconcile to committed values.
    ///
    /// Spoofed, stale, duplicate, hidden, malformed, unchanged, and unrelated actions do not trigger a republish.
    ///
    /// - Parameters:
    ///   - action: Incoming action from the host Preferences surface.
    ///   - context: Host context receiving the republished `settingsForm` surface on commit or reconciliation.
    ///
    /// - Returns: The `SettingsFormActionResult` returned by `apply(_:)`.
    ///
    /// - Throws: Any surface publishing error if republishing after a committed update or rejection fails.
    @discardableResult
    public func handleAction(
        _ action: PluginAction,
        in context: any MacHooHostContext
    ) async throws -> SettingsFormActionResult<State> {

        let result = apply(action)
        switch result {
        case .applied, .reset,
             .rejected(.validationFailed),
             .rejected(.persistenceFailed):
            try await publish(to: context)
        case .unchanged, .ignored, .rejected:
            break
        }
        return result

    }

    // MARK: - Programmatic Transactional Commit & Reset

    /// Validates and persists a complete candidate `State`, making changes visible only after commit succeeds.
    ///
    /// Only fields whose values differ from committed `values` are written to `storage`. If any write fails,
    /// earlier writes in the batch are rolled back and `values` remains untouched.
    ///
    /// - Parameter nextValues: Candidate replacement state.
    ///
    /// - Returns: A typed `SettingsFormChange` if at least one declared field changed, or `nil` when unchanged.
    ///
    /// - Throws: `SettingsFormError.validationFailed` or `SettingsFormError.persistenceFailed`.
    @discardableResult
    public func commit(_ nextValues: State) throws(SettingsFormError) -> SettingsFormChange<State>? {

        try schema.validate(nextValues)
        return try persistAndCommit(
            candidate: nextValues,
            targetEntries: schema.indexedFields,
            clearStorageForTargets: false,
            source: .programmatic,
            fingerprint: nil
        )

    }

    /// Applies mutations to an isolated draft copy of `values`, validates, persists, and commits atomically.
    ///
    /// Mutations to the `inout` draft are never visible on `values`, rendered ASTs, or `onChange` until
    /// `edit` returns normally, validation passes, and `PluginStorage` persistence succeeds.
    ///
    /// - Parameter edit: Closure mutating an isolated draft copy of `values`.
    ///
    /// - Returns: A typed `SettingsFormChange` when at least one declared field changed, or `nil` when unchanged.
    ///
    /// - Throws: Any error thrown by `edit`, `SettingsFormError.validationFailed`, or `SettingsFormError.persistenceFailed`.
    @discardableResult
    public func commit(_ edit: (inout State) throws -> Void) throws -> SettingsFormChange<State>? {

        var draft = values
        try edit(&draft)
        return try commit(draft)

    }

    /// Resets the specified scope back to `schema.defaults` and removes stored overrides for those keys only.
    ///
    /// Unrelated keys stored in the same `PluginStorage` namespace are never modified or deleted.
    ///
    /// - Parameter scope: `.all`, `.section(id:)`, or `.field(key:)`. Defaults to `.all`.
    ///
    /// - Returns: A typed `SettingsFormChange` when committed values or stored overrides changed, or `nil` when already clean.
    ///
    /// - Throws: `SettingsFormError.unknownSection`, `SettingsFormError.unknownField`,
    ///   `SettingsFormError.validationFailed`, or `SettingsFormError.persistenceFailed`.
    @discardableResult
    public func reset(_ scope: SettingsResetScope = .all) throws(SettingsFormError) -> SettingsFormChange<State>? {

        let targets = try resolveResetTargets(for: scope)
        var candidate = values
        for entry in targets {

            entry.field.copyValue(schema.defaults, &candidate)

        }
        try schema.validate(candidate)
        return try persistAndCommit(
            candidate: candidate,
            targetEntries: targets,
            clearStorageForTargets: true,
            source: .reset(scope: scope),
            fingerprint: nil
        )

    }

    /// Re-hydrates committed `values` from `storage`, advancing `revision` if any stored value changed.
    ///
    /// - Returns: Any non-fatal `SettingsFormLoadIssue` diagnostics encountered during hydration.
    @discardableResult
    public func reloadFromStorage() -> [SettingsFormLoadIssue] {

        let hydrated: (state: State, issues: [SettingsFormLoadIssue], raw: [String: Data])
        do {

            hydrated = try Self.hydrate(schema: schema, storage: storage)

        } catch {

            loadIssues = [.init(key: nil, kind: .storageUnavailable(error.localizedDescription))]
            return loadIssues

        }
        let diffs              = collectFieldChanges(from: values, to: hydrated.state, entries: schema.indexedFields)
        let nextRevision       = diffs.isEmpty ? revision : (revision &+ 1)
        let nextFieldRevisions = diffs.isEmpty
            ? fieldActionRevisions
            : Array(repeating: nextRevision, count: schema.indexedFields.count)

        do {

            _ = try buildValidatedSurfacePayload(
                for: hydrated.state,
                formRevision: nextRevision,
                fieldRevisions: nextFieldRevisions
            )

        } catch let error {

            loadIssues = hydrated.issues + [
                SettingsFormLoadIssue(
                    key: nil,
                    kind: .crossFieldValidationFailed(
                        error.errorDescription ?? "Reloaded settings form AST exceeded wire limits."
                    )
                )
            ]
            return loadIssues

        }

        baseline   = hydrated.raw
        loadIssues = hydrated.issues

        if !diffs.isEmpty {

            let previous                    = values
            values                          = hydrated.state
            revision                        = nextRevision
            fieldActionRevisions            = nextFieldRevisions
            activeContinuousFieldIndex      = nil
            activeContinuousLastFingerprint = nil
            let change = SettingsFormChange(
                previous: previous,
                current: hydrated.state,
                changes: diffs,
                source: .programmatic,
                revision: revision
            )
            onChange.emit(change)

        }

        return hydrated.issues

    }

    // MARK: - Private Action Helpers

    private func applyFieldAction(
        _ action: PluginAction,
        fieldIndex: Int,
        fingerprint: ActionFingerprint
    ) -> SettingsFormActionResult<State> {

        guard fieldIndex >= 0, fieldIndex < schema.indexedFields.count else {

            return .rejected(.malformedAction(reason: "Field index \(fieldIndex) out of bounds."))

        }

        let entry = schema.indexedFields[fieldIndex]
        let field = entry.field

        guard let providedKey = action.parameters["key"], providedKey == field.key else {

            return .rejected(.malformedAction(reason: "Action parameter 'key' did not match field '\(field.key)'."))

        }
        guard let rawValue = action.parameters["value"] else {

            return .rejected(.malformedAction(reason: "Action for field '\(field.key)' is missing 'value'."))

        }
        guard schema.isFieldVisible(field.key, in: values) else {

            return .rejected(.hiddenField(key: field.key))

        }

        var candidate = values
        switch field.applyWireValue(rawValue, &candidate) {
        case .valid:
            break
        case .malformed(let reason):
            return .rejected(.malformedAction(reason: reason))
        case .invalid(let reason):
            return .rejected(.validationFailed(key: field.key, reason: reason))
        }

        if field.valuesEqual(values, candidate) {

            do {

                try verifyFileStorageBaseline()

            } catch let error {

                switch error {
                case .persistenceFailed(let key, let reason):
                    return .rejected(.persistenceFailed(key: key, reason: reason))
                default:
                    return .rejected(.malformedAction(reason: error.errorDescription ?? "Action failed."))
                }

            }
            return .unchanged

        }

        if let crossError = schema.validateState?(candidate) {

            return .rejected(.validationFailed(key: field.key, reason: crossError))

        }

        do {

            guard let change = try persistAndCommit(
                candidate: candidate,
                targetEntries: [entry],
                clearStorageForTargets: false,
                source: .userAction(actionID: action.actionID),
                fingerprint: fingerprint,
                editedFieldIndex: fieldIndex
            ) else {

                return .unchanged

            }
            return .applied(change)

        } catch let error {

            switch error {
            case .persistenceFailed(let key, let reason):
                return .rejected(.persistenceFailed(key: key, reason: reason))
            case .validationFailed(let key, let reason):
                return .rejected(.validationFailed(key: key, reason: reason))
            case .astValidationFailed(let reason):
                return .rejected(.validationFailed(key: field.key, reason: reason))
            default:
                return .rejected(.malformedAction(reason: error.errorDescription ?? "Action failed."))
            }

        }

    }

    private func applyResetAction(
        scope: SettingsResetScope,
        actionID: String,
        fingerprint: ActionFingerprint
    ) -> SettingsFormActionResult<State> {

        do {

            let targets = try resolveResetTargets(for: scope)
            var candidate = values
            for entry in targets {

                entry.field.copyValue(schema.defaults, &candidate)

            }
            try schema.validate(candidate)
            guard let change = try persistAndCommit(
                candidate: candidate,
                targetEntries: targets,
                clearStorageForTargets: true,
                source: .reset(scope: scope),
                fingerprint: fingerprint,
                editedFieldIndex: nil
            ) else {

                return .unchanged

            }
            return .reset(change)

        } catch let error {

            switch error {
            case .persistenceFailed(let key, let reason):
                return .rejected(.persistenceFailed(key: key, reason: reason))
            case .validationFailed(let key, let reason):
                return .rejected(.validationFailed(key: key, reason: reason))
            case .astValidationFailed(let reason):
                return .rejected(.validationFailed(key: nil, reason: reason))
            default:
                return .rejected(.malformedAction(reason: error.errorDescription ?? "Reset action '\(actionID)' failed."))
            }

        }

    }

    private func resolveResetTargets(
        for scope: SettingsResetScope
    ) throws(SettingsFormError) -> [SettingsFormSchema<State>.IndexedField] {

        switch scope {
        case .all:
            return schema.indexedFields
        case .section(let sectionID):
            guard let sectionIndex = schema.sectionIndexByID[sectionID] else {

                throw .unknownSection(sectionID)

            }
            return schema.indexedFields.filter { $0.sectionIndex == sectionIndex }
        case .field(let key):
            guard let fieldIndex = schema.fieldIndexByKey[key] else {

                throw .unknownField(key)

            }
            return [schema.indexedFields[fieldIndex]]
        }

    }

    // MARK: - Private Write-Ahead Commit & Rollback

    private struct StagedStorageWrite {

        let fieldKey: String
        let storageKey: String
        let previous: Data?
        let next: Data?

    }

    private func verifyFileStorageBaseline() throws(SettingsFormError) {

        guard let disk = storage as? FilePluginStorage else { return }
        do {

            try disk.readTransaction { snapshot in

                for field in schema.indexedFields {

                    let key = schema.storageKey(for: field.field.key)
                    guard try snapshot.data(forKey: key) == baseline[key] else {

                        throw SettingsFormError.persistenceFailed(
                            key: field.field.key,
                            reason: "Settings changed in another editor. Reload before saving."
                        )

                    }

                }

            }

        } catch let error as SettingsFormError {

            throw error

        } catch {

            throw .persistenceFailed(key: nil, reason: error.localizedDescription)

        }

    }

    private func persistAndCommit(
        candidate: State,
        targetEntries: [SettingsFormSchema<State>.IndexedField],
        clearStorageForTargets: Bool,
        source: SettingsChangeSource,
        fingerprint: ActionFingerprint?,
        editedFieldIndex: Int? = nil
    ) throws(SettingsFormError) -> SettingsFormChange<State>? {

        let diffs = collectFieldChanges(from: values, to: candidate, entries: targetEntries)

        var writes: [StagedStorageWrite] = []
        for entry in targetEntries {

            let storageKey = schema.storageKey(for: entry.field.key)
            let previous   = storage is FilePluginStorage ? baseline[storageKey] : storage.data(forKey: storageKey)
            if clearStorageForTargets {

                if previous != nil {

                    writes.append(
                        StagedStorageWrite(
                            fieldKey: entry.field.key,
                            storageKey: storageKey,
                            previous: previous,
                            next: nil
                        )
                    )

                }

            } else if !entry.field.valuesEqual(values, candidate) {

                let encoded: Data
                do {

                    encoded = try entry.field.encodeFromState(candidate)

                } catch {

                    throw .persistenceFailed(key: entry.field.key, reason: error.localizedDescription)

                }
                writes.append(
                    StagedStorageWrite(
                        fieldKey: entry.field.key,
                        storageKey: storageKey,
                        previous: previous,
                        next: encoded
                    )
                )

            }

        }

        if diffs.isEmpty && writes.isEmpty {

            // Always verify the persisted snapshot via a read transaction even on empty/default no-ops
            // so concurrent peer edits and on-disk corruption are never silently masked.
            try verifyFileStorageBaseline()
            return nil

        }

        let nextRevision = revision &+ 1
        let projected    = projectedFieldActionRevisions(
            for: candidate,
            nextRevision: nextRevision,
            source: source,
            editedFieldIndex: editedFieldIndex
        )

        // Pre-validate the candidate AST and projected post-commit action IDs before mutating storage
        // or in-memory state so conditional visibility can never persist an unrenderable setting.
        _ = try buildValidatedSurfacePayload(
            for: candidate,
            formRevision: nextRevision,
            fieldRevisions: projected.revisions
        )

        // Order removals and shrinking writes before growing writes so swaps near maxTotalPayloadBytes
        // stay within eager per-write payload bounds without transient quota failures.
        let orderedWrites = Self.orderWritesShrinkFirst(writes)

        if let disk = storage as? FilePluginStorage {

            do {

                try disk.transaction { transaction in

                    // Check this form's dependencies under the writer lock. Other namespaces may change freely.
                    for field in schema.indexedFields {

                        let key = schema.storageKey(for: field.field.key)
                        guard try transaction.data(forKey: key) == baseline[key] else {

                            throw SettingsFormError.persistenceFailed(
                                key: field.field.key, reason: "Settings changed in another editor. Reload before saving."
                            )

                        }

                    }
                    for write in orderedWrites { try transaction.setData(write.next, forKey: write.storageKey) }

                }

            } catch let error as SettingsFormError {

                throw error

            } catch {

                throw .persistenceFailed(key: nil, reason: error.localizedDescription)

            }
            for write in orderedWrites { baseline[write.storageKey] = write.next }

        } else {

            // Legacy stores only support individual writes. Report failed compensation instead of hiding it.
            for (index, write) in orderedWrites.enumerated() {

                do {

                    try storage.setData(write.next, forKey: write.storageKey)

                } catch {

                    var failed = false
                    for prior in orderedWrites.prefix(index).reversed() {

                        do { try storage.setData(prior.previous, forKey: prior.storageKey) }
                        catch { failed = true }

                    }
                    let reason = failed ? "Rollback incomplete. Reload settings before retrying." : error.localizedDescription
                    throw .persistenceFailed(key: write.fieldKey, reason: reason)

                }

            }

        }

        // Commit point passed — atomically expose new state, advance revision, and emit typed changes.
        let previous         = values
        values               = candidate
        revision             = nextRevision
        fieldActionRevisions = projected.revisions

        if let continuousIndex = projected.nextContinuousFieldIndex {

            // Replace only the active continuous field's previous tick fingerprint so dragging back
            // to an earlier value succeeds while immediate duplicate replay of the latest tick rejects.
            if activeContinuousFieldIndex == continuousIndex, let prior = activeContinuousLastFingerprint {

                removeFingerprint(prior)

            }
            activeContinuousFieldIndex = continuousIndex
            if let fingerprint {

                recordFingerprint(fingerprint)
                activeContinuousLastFingerprint = fingerprint

            } else {

                activeContinuousLastFingerprint = nil

            }

        } else {

            activeContinuousFieldIndex      = nil
            activeContinuousLastFingerprint = nil
            if let fingerprint {

                recordFingerprint(fingerprint)

            }

        }

        let change = SettingsFormChange(
            previous: previous,
            current: candidate,
            changes: diffs,
            source: source,
            revision: revision
        )
        if !diffs.isEmpty {

            onChange.emit(change)

        }
        return change

    }

    private static func orderWritesShrinkFirst(_ writes: [StagedStorageWrite]) -> [StagedStorageWrite] {

        guard writes.count > 1 else { return writes }

        let indexed = writes.enumerated().map { index, write -> (index: Int, bucket: Int, delta: Int, write: StagedStorageWrite) in

            let keyBytes      = write.storageKey.utf8.count
            let previousBytes = write.previous.map { keyBytes + $0.count } ?? 0
            let nextBytes     = write.next.map { keyBytes + $0.count } ?? 0
            let delta         = nextBytes - previousBytes
            let bucket: Int
            if write.next == nil {

                bucket = 0

            } else if delta < 0 {

                bucket = 1

            } else if delta == 0 {

                bucket = 2

            } else if write.previous != nil {

                bucket = 3

            } else {

                bucket = 4

            }
            return (index: index, bucket: bucket, delta: delta, write: write)

        }

        return indexed.sorted { lhs, rhs in
            if lhs.bucket != rhs.bucket { return lhs.bucket < rhs.bucket }
            if lhs.delta != rhs.delta { return lhs.delta < rhs.delta }
            return lhs.index < rhs.index
        }.map(\.write)

    }

    private func projectedFieldActionRevisions(
        for candidate: State,
        nextRevision: UInt64,
        source: SettingsChangeSource,
        editedFieldIndex: Int?
    ) -> (revisions: [UInt64], nextContinuousFieldIndex: Int?) {

        let visibilityChanged = Self.didVisibilityChange(schema: schema, from: values, to: candidate)
        guard !visibilityChanged,
              case .userAction = source,
              let idx = editedFieldIndex,
              idx >= 0,
              idx < fieldActionRevisions.count
        else {

            return (
                revisions: Array(repeating: nextRevision, count: schema.indexedFields.count),
                nextContinuousFieldIndex: nil
            )

        }

        var next = fieldActionRevisions
        let hasCrossFieldValidator = schema.validateState != nil

        if isContinuousField[idx] {

            if hasCrossFieldValidator {

                // Cross-field invariants couple sibling fields: advance every other control while
                // keeping the active slider/color control's actionID live across drag ticks.
                for other in next.indices where other != idx {

                    next[other] = nextRevision

                }

            } else if let prevContinuous = activeContinuousFieldIndex, prevContinuous != idx {

                next[prevContinuous] = nextRevision

            }
            return (revisions: next, nextContinuousFieldIndex: idx)

        }

        if hasCrossFieldValidator {

            return (
                revisions: Array(repeating: nextRevision, count: schema.indexedFields.count),
                nextContinuousFieldIndex: nil
            )

        }

        next[idx] = nextRevision
        if let prevContinuous = activeContinuousFieldIndex {

            next[prevContinuous] = nextRevision

        }
        return (revisions: next, nextContinuousFieldIndex: nil)

    }

    private static func didVisibilityChange(
        schema: SettingsFormSchema<State>,
        from oldState: State,
        to newState: State
    ) -> Bool {

        for section in schema.sections {

            if section.isVisible(in: oldState) != section.isVisible(in: newState) { return true }

        }
        for entry in schema.indexedFields {

            if entry.field.isVisible(in: oldState) != entry.field.isVisible(in: newState) { return true }

        }
        return false

    }

    private static func isContinuousControlNode(_ node: MacHooViewNode) -> Bool {

        switch node {
        case .slider, .colorPicker:
            return true
        case .vstack(_, _, let children), .hstack(_, _, let children), .zstack(_, let children),
             .grid(_, _, let children):
            return children.contains(where: isContinuousControlNode)
        case .keyed(_, let child), .padded(_, _, _, _, let child), .glassCard(_, _, _, let child),
             .scroll(_, _, let child), .disclosure(_, _, _, _, _, let child), .animated(_, let child),
             .styled(_, _, _, _, _, _, _, _, _, _, let child), .contextMenu(_, let child):
            return isContinuousControlNode(child)
        default:
            return false
        }

    }

    private func collectFieldChanges(
        from oldState: State,
        to newState: State,
        entries: [SettingsFormSchema<State>.IndexedField]
    ) -> [SettingsFieldChange] {

        var result: [SettingsFieldChange] = []
        for entry in entries where !entry.field.valuesEqual(oldState, newState) {

            result.append(
                SettingsFieldChange(
                    key: entry.field.key,
                    oldValue: entry.field.readValue(oldState),
                    newValue: entry.field.readValue(newState)
                )
            )

        }
        return result

    }

    private func recordFingerprint(_ fingerprint: ActionFingerprint) {

        guard processedFingerprints.insert(fingerprint).inserted else { return }
        fingerprintOrder.append(fingerprint)
        if fingerprintOrder.count > Self.maxRecordedFingerprints {

            let evicted = fingerprintOrder.removeFirst()
            processedFingerprints.remove(evicted)

        }

    }

    private func removeFingerprint(_ fingerprint: ActionFingerprint) {

        guard processedFingerprints.remove(fingerprint) != nil else { return }
        if let index = fingerprintOrder.firstIndex(of: fingerprint) {

            fingerprintOrder.remove(at: index)

        }

    }

    // MARK: - Private AST Rendering Helpers

    private func buildValidatedNode(
        for state: State,
        formRevision: UInt64,
        fieldRevisions: [UInt64]
    ) throws(SettingsFormError) -> MacHooViewNode {

        var rootChildren: [MacHooViewNode] = []

        for (sectionIndex, section) in schema.sections.enumerated() {

            guard section.isVisible(in: state) else { continue }

            var visibleFieldNodes: [MacHooViewNode] = []
            for entry in schema.indexedFields where entry.sectionIndex == sectionIndex {

                guard entry.field.isVisible(in: state) else { continue }
                let actionRev = fieldRevisions[entry.fieldIndex]
                let actionID  = fieldActionID(fieldIndex: entry.fieldIndex, revision: actionRev)
                let fieldNode = entry.field.renderControl(state, actionID)
                    .keyed("field.\(entry.field.key)")
                visibleFieldNodes.append(fieldNode)

            }

            // Omit empty sections so toggling off a parent flag collapses dependent cards cleanly.
            guard !visibleFieldNodes.isEmpty else { continue }

            let sectionNode = renderSection(
                section,
                sectionIndex: sectionIndex,
                formRevision: formRevision,
                fieldNodes: visibleFieldNodes
            )
            rootChildren.append(sectionNode)

        }

        if schema.showsResetButton {

            let resetRow = MacHooHStack(spacing: 8, alignment: .center) {
                MacHooSpacer()
                MacHooButton(
                    id: resetAllActionID(revision: formRevision),
                    title: schema.resetButtonTitle,
                    symbolName: "arrow.counterclockwise",
                    role: schema.resetButtonRole,
                    parameters: ["scope": "all"]
                )
            }
            .keyed("form.reset")
            rootChildren.append(resetRow)

        }

        let tree = MacHooViewNode.vstack(spacing: 12, alignment: .leading, children: rootChildren)
        do {

            try tree.validateTree()

        } catch let error {

            throw .astValidationFailed(reason: error.errorDescription ?? "Invalid settings form AST.")

        }
        return tree

    }

    private func buildValidatedSurfacePayload(
        for state: State,
        formRevision: UInt64,
        fieldRevisions: [UInt64]
    ) throws(SettingsFormError) -> SurfaceUpsertPayload {

        let node    = try buildValidatedNode(for: state, formRevision: formRevision, fieldRevisions: fieldRevisions)
        let payload = SurfaceUpsertPayload(
            pluginID: pluginID,
            surfaceID: schema.surfaceID,
            kind: .settingsForm,
            title: schema.title,
            subtitle: schema.subtitle,
            symbolName: schema.symbolName,
            cameraCutoutLayout: .belowCamera,
            node: node,
            metadata: ["formRevision": String(formRevision)]
        )
        do {

            try payload.validate()

        } catch let error {

            throw .astValidationFailed(reason: error.errorDescription ?? "Invalid settingsForm surface payload.")

        }
        return payload

    }

    private func renderSection(
        _ section: SettingsSection<State>,
        sectionIndex: Int,
        formRevision: UInt64,
        fieldNodes: [MacHooViewNode]
    ) -> MacHooViewNode {

        var interior: [MacHooViewNode] = []

        if !section.isCollapsible {

            if let symbolName = section.symbolName {

                interior.append(
                    MacHooHStack(spacing: 6, alignment: .center) {
                        MacHooSymbol(symbolName, size: 13, weight: .semibold)
                        MacHooText(section.title, style: .headline, weight: .semibold, lineLimit: 1)
                    }
                )

            } else {

                interior.append(MacHooText(section.title, style: .headline, weight: .semibold, lineLimit: 1))

            }

        }

        if let subtitle = section.subtitle, !subtitle.isEmpty {

            interior.append(MacHooText(subtitle, style: .caption, weight: .regular))

        }

        interior.append(contentsOf: fieldNodes)

        if let footer = section.footer, !footer.isEmpty {

            interior.append(MacHooText(footer, style: .caption, weight: .regular))

        }

        if section.showsResetButton {

            interior.append(
                MacHooHStack(spacing: 8, alignment: .center) {
                    MacHooSpacer()
                    MacHooButton(
                        id: resetSectionActionID(sectionIndex: sectionIndex, revision: formRevision),
                        title: section.resetButtonTitle,
                        symbolName: "arrow.counterclockwise",
                        role: schema.resetButtonRole,
                        parameters: ["scope": "section", "sectionID": section.id]
                    )
                }
            )

        }

        let sectionKey = "section.\(section.id)"
        if section.isCollapsible {

            // Omit `actionID` on `.disclosure` so the host toggles collapse purely in local view state with zero IPC.
            return MacHooDisclosure(
                id: sectionKey,
                title: section.title,
                symbolName: section.symbolName,
                isExpanded: section.initiallyExpanded,
                actionID: nil
            ) {
                interior
            }
            .keyed(sectionKey)

        }

        return MacHooGlassCard(cornerRadius: 12, padding: 12) {
            interior
        }
        .keyed(sectionKey)

    }

    // MARK: - Private Action ID Encoding & Parsing

    private static func makeFormTag(pluginID: String, surfaceID: String) -> String {

        // Length-delimited SHA-256 tag guarantees distinct (pluginID, surfaceID) forms never collide
        // while keeping every control actionID comfortably below MacHooUI's 128-char identifier ceiling.
        var hasher = SHA256()
        for piece in [pluginID, surfaceID] {

            let bytes = Data(piece.utf8)
            var len   = UInt64(bytes.count).bigEndian
            withUnsafeBytes(of: &len) { hasher.update(bufferPointer: $0) }
            hasher.update(data: bytes)

        }
        let digest = hasher.finalize()
        return digest.prefix(4).map { String(format: "%02x", $0) }.joined()

    }

    private func fieldActionID(fieldIndex: Int, revision: UInt64) -> String {

        "mhsf.\(formTag).r\(revision).f\(fieldIndex)"

    }

    private func resetAllActionID(revision: UInt64) -> String {

        "mhsf.\(formTag).r\(revision).reset.all"

    }

    private func resetSectionActionID(sectionIndex: Int, revision: UInt64) -> String {

        "mhsf.\(formTag).r\(revision).reset.s\(sectionIndex)"

    }

    private func parseActionSuffix(_ suffix: String) -> (UInt64, ParsedActionTarget)? {

        let parts = suffix.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 || parts.count == 3 else { return nil }

        let revPart = parts[0]
        guard revPart.hasPrefix("r"),
              let rev = parseStrictUInt64(revPart.dropFirst())
        else {

            return nil

        }

        if parts.count == 2 {

            let fieldPart = parts[1]
            guard fieldPart.hasPrefix("f"),
                  let idx = parseStrictInt(fieldPart.dropFirst())
            else {

                return nil

            }
            return (rev, .field(idx))

        }

        guard parts[1] == "reset" else { return nil }
        let targetPart = parts[2]
        if targetPart == "all" {

            return (rev, .resetAll)

        }
        if targetPart.hasPrefix("s"), let idx = parseStrictInt(targetPart.dropFirst()) {

            return (rev, .resetSection(idx))

        }
        return nil

    }

    private func parseStrictUInt64(_ raw: Substring) -> UInt64? {

        guard !raw.isEmpty, raw.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) else {

            return nil

        }
        return UInt64(raw)

    }

    private func parseStrictInt(_ raw: Substring) -> Int? {

        guard !raw.isEmpty, raw.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) else {

            return nil

        }
        return Int(raw)

    }

    // MARK: - Private Hydration

    private static func hydrate(
        schema: SettingsFormSchema<State>,
        storage: any PluginStorage
    ) throws -> (state: State, issues: [SettingsFormLoadIssue], raw: [String: Data]) {

        var state  = schema.defaults
        var issues: [SettingsFormLoadIssue] = []
        var rawValues: [String: Data] = [:]
        let snapshot = try (storage as? FilePluginStorage)?.readTransaction { $0 }

        for entry in schema.indexedFields {

            let storageKey = schema.storageKey(for: entry.field.key)
            let bytes: Data?
            if let snapshot {

                bytes = try snapshot.data(forKey: storageKey)
                rawValues[storageKey] = bytes

            } else {

                bytes = storage.data(forKey: storageKey)

            }
            guard let raw = bytes else { continue }
            if let issueKind = entry.field.decodeIntoState(raw, &state) {

                // Restore this single field back to its default and surface the diagnostic cleanly.
                entry.field.copyValue(schema.defaults, &state)
                issues.append(SettingsFormLoadIssue(key: entry.field.key, kind: issueKind))

            }

        }

        if let crossError = schema.validateState?(state) {

            state = schema.defaults
            issues.append(SettingsFormLoadIssue(key: nil, kind: .crossFieldValidationFailed(crossError)))

        }

        return (state, issues, rawValues)

    }

}
