import Foundation
import Observation

// MARK: - Plugin Lifecycle Types

/// Describes the lifecycle status of a plugin registered in `MacHooRegistry`.
public enum PluginLifecycleState: String, CaseIterable, Sendable, Hashable, Codable {

    /// The plugin passed manifest validation and is registered, but is currently disabled.
    case registered

    /// The plugin is enabled and completed `MacHooPlugin.activate(in:)`.
    case active

    /// Activation threw an error and any partially published activities were rolled back.
    case failed

}

/// Represents an immutable summary snapshot of a registered plugin exposed by `MacHooRegistry`.
public struct RegisteredPluginInfo: Sendable, Hashable, Identifiable {

    // MARK: - Properties

    /// The validated plugin manifest.
    public let manifest: PluginManifest

    /// The current lifecycle state in the registry.
    public let state: PluginLifecycleState

    /// The commands exposed by the plugin.
    public let commands: [PluginCommand]

    /// The keyboard shortcuts offered by the plugin.
    public let shortcuts: [ShortcutDescriptor]

    /// Indicates whether the plugin supplies a Settings page.
    public let hasSettingsPage: Bool

    /// The stable identifier matching `manifest.id`.
    public var id: String { manifest.id }

    // MARK: - Lifecycle

    /// Creates an immutable plugin summary snapshot.
    ///
    /// - Parameters:
    ///   - manifest: The validated plugin manifest.
    ///   - state: The plugin's current lifecycle state.
    ///   - commands: The commands exported by the plugin.
    ///   - shortcuts: The shortcut descriptors exported by the plugin.
    ///   - hasSettingsPage: `true` if the plugin provides a Settings page.
    public init(
        manifest: PluginManifest,
        state: PluginLifecycleState,
        commands: [PluginCommand],
        shortcuts: [ShortcutDescriptor],
        hasSettingsPage: Bool
    ) {

        self.manifest        = manifest
        self.state           = state
        self.commands        = commands
        self.shortcuts       = shortcuts
        self.hasSettingsPage = hasSettingsPage

    }

}

// MARK: - Plugin Registry

/// Manages in-process plugin validation, lifecycle transitions, scoped contexts, activity ownership,
/// and action routing on the host.
@MainActor
@Observable
public final class MacHooRegistry {

    // MARK: - Observable State

    /// The snapshot of all registered plugins in registration order.
    public private(set) var pluginInfos: [RegisteredPluginInfo] = []

    /// The active notch activities across all enabled plugins, sorted by priority and recency.
    public private(set) var activeActivities: [NotchActivity] = []

    /// The active host display surface environment shared with all scoped plugin contexts.
    public var environment: HostEnvironmentInfo

    /// The monotonically increasing counter incremented on every live hot-swap so SwiftUI hosts redraw cleanly.
    public private(set) var reloadGeneration: UInt64 = 0

    // MARK: - Capabilities & Signals

    /// The host capabilities exposed to all registered plugins.
    @ObservationIgnored
    public let capabilities: any HostCapabilities

    /// Emits whenever `activeActivities` changes.
    @ObservationIgnored
    public let onActivitiesChanged = MacHooSignal<[NotchActivity]>()

    // MARK: - Private Storage

    @ObservationIgnored
    private var entries: [String: PluginEntry] = [:]

    @ObservationIgnored
    private var registrationOrder: [String] = []

    @ObservationIgnored
    private var tearingDown = false

    // Nested activation can return to the same entry through another plugin. Only an independent
    // caller can safely await a coalesced operation already on this call path.
    @TaskLocal private static var activationPath = Set<ObjectIdentifier>()

    @ObservationIgnored
    private var retiring: [String: PluginEntry] = [:]

    @ObservationIgnored
    private var activitiesByQualifiedID: [String: NotchActivity] = [:]

    @ObservationIgnored
    private let storageFactory: @Sendable (String) -> any PluginStorage

    @ObservationIgnored
    private let onOutboundAction: (@MainActor (PluginAction) async throws -> Void)?

    // MARK: - Lifecycle

    /// Creates a host plugin registry with injectable storage, capabilities, and optional outbound action routing.
    ///
    /// - Parameters:
    ///   - environment: The initial display and appearance metadata exposed to plugins.
    ///   - capabilities: The host capability bundle injected into every scoped context.
    ///   - storageFactory: A closure producing an isolated `PluginStorage` per plugin identifier.
    ///   - onOutboundAction: An optional host callback handling actions dispatched by plugins.
    public init(
        environment: HostEnvironmentInfo = .default,
        capabilities: any HostCapabilities = DefaultHostCapabilities(),
        storageFactory: @escaping @Sendable (String) -> any PluginStorage = {
            InMemoryPluginStorage(pluginID: $0)
        },
        onOutboundAction: (@MainActor (PluginAction) async throws -> Void)? = nil
    ) {

        self.environment      = environment
        self.capabilities     = capabilities
        self.storageFactory   = storageFactory
        self.onOutboundAction = onOutboundAction

    }

    // MARK: - Registration & Lifecycle Management

    /// Validates and registers a plugin without activating it.
    ///
    /// - Parameter plugin: The plugin instance to register.
    ///
    /// - Throws: `MacHooError.duplicatePluginID` if another plugin with the same manifest identifier
    ///   is already registered, or a validation error from `PluginManifest.validate()`.
    public func register(_ plugin: any MacHooPlugin) throws {

        guard !tearingDown else { throw CancellationError() }
        let manifest = plugin.manifest
        try manifest.validate()

        if entries[manifest.id] != nil || retiring[manifest.id].map({
            ($0.plugin as AnyObject) === (plugin as AnyObject)
        }) == true {

            throw MacHooError.duplicatePluginID(manifest.id)

        }

        let storage = storageFactory(manifest.id)
        let context = RegistryHostContext(
            pluginID: manifest.id,
            storage: storage,
            registry: self
        )

        entries[manifest.id] = PluginEntry(
            plugin: plugin,
            context: context,
            state: .registered
        )
        registrationOrder.append(manifest.id)
        refreshPluginInfos()

    }

    /// Enables a registered plugin and invokes `activate(in:)`, coalescing concurrent enable calls.
    ///
    /// If activation throws, any activities published prior to failure are dismissed and the plugin
    /// transitions to `.failed`.
    ///
    /// - Parameter pluginID: The reverse-DNS identifier of the registered plugin to enable.
    ///
    /// - Throws: `MacHooError.pluginNotFound` if `pluginID` is not registered, or any error thrown
    ///   by `MacHooPlugin.activate(in:)`.
    public func enable(pluginID: String) async throws {

        try await activate(pluginID: pluginID, restoring: nil)

    }

    private func activate(pluginID: String, restoring snapshot: Data?, ownedByUpdate: Bool = false) async throws {

        guard let entry = entries[pluginID] else {

            throw MacHooError.pluginNotFound(pluginID)

        }

        guard !tearingDown, !entry.stopping else { throw CancellationError() }
        if entry.state == .active { return }

        // A previous generation can release an assertion under the same ID. Waiting here can
        // self-deadlock when a plugin unregisters and enables its successor from activate().
        guard retiring[pluginID] == nil else {
            throw MacHooError.reloadStateInvalid(reason: "Cleanup is pending for \(pluginID).")
        }

        // Coalesce concurrent callers onto the in-flight Task; otherwise two UI clicks across an
        // await boundary invoke activate(in:) twice and double-register every signal subscription.
        if let inFlight = entry.activationTask {

            guard !inFlight.isCancelled else { throw CancellationError() }
            if Self.activationPath.contains(ObjectIdentifier(entry)) {
                if entry.restoring { return }
                throw MacHooError.reloadStateInvalid(reason: "Recursive activation of \(pluginID).")
            }
            try await inFlight.value

            return

        }

        // A retained view can keep an old context alive across a disable/re-enable of the same object.
        // Issue a new context per activation, while preserving the installation's storage handle.
        if entry.context.isRetired {
            entry.context = RegistryHostContext(pluginID: pluginID, storage: entry.context.storage, registry: self)
        }
        let context = entry.context
        let generation = entry.generation
        let task = Task<Void, any Error> { @MainActor in
            defer {
                if self.retiring[pluginID] === entry { self.retiring.removeValue(forKey: pluginID) }
                entry.activationTask = nil
            }
            do {
                let path = Self.activationPath.union([ObjectIdentifier(entry)])
                try await Self.$activationPath.withValue(path) {
                    try Task.checkCancellation()
                    try await entry.plugin.activate(in: context)
                    try Task.checkCancellation()
                    if let snapshot {
                        entry.restoring = true
                        await entry.plugin.restoreReloadState(snapshot, in: context)
                        entry.restoring = false
                    }
                }
                try Task.checkCancellation()
                guard self.entries[pluginID] === entry, entry.generation == generation else {
                    throw CancellationError()
                }
                entry.state = .active
                self.refreshPluginInfos()
            } catch {
                // A failed activation may already own subscriptions or have published a partial view.
                // Never scrub a different instance registered under the same identifier.
                entry.stopping = true
                context.stopPublishing()
                await entry.plugin.deactivate()
                entry.stopping = false
                context.retire()
                if self.entries[pluginID] === entry, entry.generation == generation {
                    entry.state = .failed
                    self.dismissAllActivities(for: pluginID)
                    self.refreshPluginInfos()
                } else {
                    throw CancellationError()
                }
                throw error
            }
        }
        entry.activationTask = task
        if ownedByUpdate {
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } else {
            try await task.value
        }

    }

    /// Disables an active plugin, invokes `deactivate()`, and dismisses all of its activities.
    ///
    /// - Parameter pluginID: The reverse-DNS identifier of the registered plugin to disable.
    ///
    /// - Throws: `MacHooError.pluginNotFound` if `pluginID` is not registered.
    public func disable(pluginID: String) async throws {

        guard let entry = entries[pluginID] else {

            throw MacHooError.pluginNotFound(pluginID)

        }

        entry.generation &+= 1
        entry.activationTask?.cancel()
        entry.context.stopPublishing()
        let wasActive = entry.state == .active
        entry.state = .registered
        if wasActive {
            entry.stopping = true
            await entry.plugin.deactivate()
            entry.stopping = false
            if retiring[pluginID] === entry { retiring.removeValue(forKey: pluginID) }
        }
        // A cancelled activation can finish after unregister. Keep its cleanup services reachable
        // until deactivate returns, and prevent that same object being reused in the meantime.
        if entry.activationTask != nil || entry.stopping {
            retiring[pluginID] = entry
        } else {
            entry.context.retire()
        }
        guard entries[pluginID] === entry else { return }
        dismissAllActivities(for: pluginID)
        refreshPluginInfos()

    }

    /// Disables a plugin if active and removes it from the registry.
    ///
    /// - Parameter pluginID: The reverse-DNS identifier of the plugin to remove.
    ///
    /// - Throws: `MacHooError.pluginNotFound` if `pluginID` is not registered.
    public func unregister(pluginID: String) async throws {

        guard let entry = entries[pluginID] else {

            throw MacHooError.pluginNotFound(pluginID)

        }

        try await disable(pluginID: pluginID)
        guard entries[pluginID] === entry else { return }
        entries.removeValue(forKey: pluginID)
        registrationOrder.removeAll { $0 == pluginID }
        refreshPluginInfos()

    }

    /// First load and subsequent replacements must agree on identity. A failed first load leaves
    /// no disabled entry for a watcher to mistake for a successful replacement on the next save.
    func installOrSwap(pluginID: String, with plugin: any MacHooPlugin) async throws -> PluginHotSwapResult {

        try Task.checkCancellation()
        guard plugin.manifest.id == pluginID else {
            throw MacHooError.pluginIDMismatch(expected: pluginID, actual: plugin.manifest.id)
        }
        guard retiring[pluginID] == nil else {
            throw MacHooError.reloadStateInvalid(reason: "Cleanup is pending for \(pluginID).")
        }
        if entries[pluginID] != nil {
            return try await hotSwap(pluginID: pluginID, with: plugin)
        }

        try register(plugin)
        guard let entry = entries[pluginID] else { throw MacHooError.pluginNotFound(pluginID) }
        do {
            try await activate(pluginID: pluginID, restoring: nil, ownedByUpdate: true)
        } catch {
            if entries[pluginID] === entry, entry.state == .failed {
                entries.removeValue(forKey: pluginID)
                registrationOrder.removeAll { $0 == pluginID }
                refreshPluginInfos()
            }
            throw error
        }
        guard entries[pluginID] === entry, entry.state == .active else { throw CancellationError() }
        return PluginHotSwapResult(
            pluginID: pluginID,
            generation: reloadGeneration,
            restoredState: false,
            activeActivityCount: activities(for: pluginID).count
        )

    }

    /// Replaces a registered plugin in place without restarting the host.
    ///
    /// Preserves the existing scoped `PluginStorage` instance and transfers ephemeral state via
    /// `captureReloadState()` and `restoreReloadState(_:in:)` when the replaced plugin was active.
    /// Failed activation reactivates the previous instance unless a newer lifecycle request has
    /// superseded this swap. External effects and committed storage writes are not transactional.
    ///
    /// - Parameters:
    ///   - pluginID: The reverse-DNS identifier of the registered plugin to replace.
    ///   - replacement: The new plugin instance whose manifest identifier must match `pluginID`.
    ///
    /// - Returns: A `PluginHotSwapResult` describing the updated generation and restoration outcome.
    ///
    /// - Throws: `MacHooError.pluginIDMismatch`, `MacHooError.pluginNotFound`, or any validation
    ///   or activation error thrown by `replacement`.
    @discardableResult
    public func hotSwap(
        pluginID: String,
        with replacement: any MacHooPlugin
    ) async throws -> PluginHotSwapResult {

        try Task.checkCancellation()
        try replacement.manifest.validate()

        guard replacement.manifest.id == pluginID else {

            throw MacHooError.pluginIDMismatch(expected: pluginID, actual: replacement.manifest.id)

        }

        guard let existing = entries[pluginID] else {

            throw MacHooError.pluginNotFound(pluginID)

        }

        guard !tearingDown, !existing.stopping, existing.activationTask == nil, retiring[pluginID] == nil else {
            throw MacHooError.reloadStateInvalid(reason: "A lifecycle change is in progress for \(pluginID).")
        }
        let wasActive     = existing.state == .active
        let retryFailure  = existing.state == .failed
        let capturedState = wasActive ? existing.plugin.captureReloadState() : nil
        // Reuse the exact storage handle so persistent state survives the swap untouched.
        let storage       = existing.context.storage

        let retiredGeneration = existing.generation &+ 1
        try await disable(pluginID: pluginID)
        guard !tearingDown, entries[pluginID] === existing, existing.generation == retiredGeneration else {
            throw CancellationError()
        }

        let freshContext = RegistryHostContext(
            pluginID: pluginID,
            storage: storage,
            registry: self
        )
        let replacementEntry = PluginEntry(
            plugin: replacement,
            context: freshContext,
            state: .registered
        )
        entries[pluginID] = replacementEntry
        refreshPluginInfos()

        if wasActive || retryFailure {

            let generation = replacementEntry.generation
            do {
                try await activate(pluginID: pluginID, restoring: capturedState, ownedByUpdate: true)
            } catch {
                guard !tearingDown, entries[pluginID] === replacementEntry,
                      replacementEntry.generation == generation, replacementEntry.state == .failed else {
                    throw error
                }
                let failure = error
                entries[pluginID] = existing
                if retryFailure { existing.state = .failed }
                refreshPluginInfos()
                guard wasActive else { throw failure }
                do {
                    try await activate(pluginID: pluginID, restoring: capturedState)
                } catch {
                    throw MacHooError.reloadStateInvalid(
                        reason: "\(pluginID) update failed (\(failure)). Recovery also failed (\(error))."
                    )
                }
                throw failure
            }
            guard entries[pluginID] === replacementEntry, replacementEntry.generation == generation,
                  replacementEntry.state == .active else {
                throw CancellationError()
            }

        }

        reloadGeneration &+= 1
        refreshPluginInfos()

        return PluginHotSwapResult(
            pluginID: pluginID,
            generation: reloadGeneration,
            restoredState: capturedState != nil,
            activeActivityCount: activities(for: pluginID).count
        )

    }

    /// Deactivates all active plugins in reverse registration order, dismisses all activities,
    /// and empties the registry.
    public func tearDownAll() async {

        guard !tearingDown else { return }
        tearingDown = true
        defer { tearingDown = false }
        // Snapshot reverse order before awaiting deactivate() so reentrant mutations cannot scramble LIFO teardown.
        let orderedIDs = Array(registrationOrder.reversed())

        for pluginID in orderedIDs {

            try? await disable(pluginID: pluginID)

        }

        entries.removeAll()
        registrationOrder.removeAll()
        activitiesByQualifiedID.removeAll()
        refreshActiveActivities()
        refreshPluginInfos()

    }

    // MARK: - Queries

    /// Returns the registered plugin instance matching `id`, or `nil` if not registered.
    ///
    /// - Parameter id: The reverse-DNS plugin identifier to look up.
    ///
    /// - Returns: The registered `MacHooPlugin`, or `nil`.
    public func plugin(id: String) -> (any MacHooPlugin)? {

        entries[id]?.plugin

    }

    /// Returns the manifest for `pluginID`, or `nil` if not registered.
    ///
    /// - Parameter pluginID: The reverse-DNS plugin identifier to look up.
    ///
    /// - Returns: The plugin's `PluginManifest`, or `nil`.
    public func manifest(for pluginID: String) -> PluginManifest? {

        entries[pluginID]?.plugin.manifest

    }

    /// Returns the current lifecycle state for `pluginID`, or `nil` if not registered.
    ///
    /// - Parameter pluginID: The reverse-DNS plugin identifier to look up.
    ///
    /// - Returns: The plugin's `PluginLifecycleState`, or `nil`.
    public func state(for pluginID: String) -> PluginLifecycleState? {

        entries[pluginID]?.state

    }

    /// Returns `true` when `pluginID` is registered and currently in the `.active` state.
    ///
    /// - Parameter pluginID: The reverse-DNS plugin identifier to inspect.
    ///
    /// - Returns: `true` if the plugin is enabled and active; otherwise `false`.
    public func isEnabled(pluginID: String) -> Bool {

        entries[pluginID]?.state == .active

    }

    /// Returns registered plugin manifests belonging to `category` in registration order.
    ///
    /// - Parameter category: The category filter to match against each manifest.
    ///
    /// - Returns: Matching `PluginManifest` values in registration order.
    public func plugins(in category: PluginCategory) -> [PluginManifest] {

        registrationOrder.compactMap { id in
            guard let manifest = entries[id]?.plugin.manifest, manifest.category == category else {
                return nil
            }
            return manifest
        }

    }

    /// Returns commands exposed by registered plugins.
    ///
    /// - Parameter includeDisabled: Pass `true` to include commands from non-active plugins; defaults to `false`.
    ///
    /// - Returns: Pairs of owning plugin identifier and `PluginCommand` in registration order.
    public func allCommands(includeDisabled: Bool = false) -> [(pluginID: String, command: PluginCommand)] {

        registrationOrder.flatMap { id -> [(pluginID: String, command: PluginCommand)] in
            guard let entry = entries[id], includeDisabled || entry.state == .active else {
                return []
            }
            return entry.plugin.commands.map { (pluginID: id, command: $0) }
        }

    }

    /// Returns keyboard shortcuts offered by registered plugins.
    ///
    /// - Parameter includeDisabled: Pass `true` to include shortcuts from non-active plugins; defaults to `false`.
    ///
    /// - Returns: Pairs of owning plugin identifier and `ShortcutDescriptor` in registration order.
    public func allShortcuts(includeDisabled: Bool = false) -> [(pluginID: String, shortcut: ShortcutDescriptor)] {

        registrationOrder.flatMap { id -> [(pluginID: String, shortcut: ShortcutDescriptor)] in
            guard let entry = entries[id], includeDisabled || entry.state == .active else {
                return []
            }
            return entry.plugin.shortcuts.map { (pluginID: id, shortcut: $0) }
        }

    }

    /// Returns Settings pages supplied by registered plugins.
    ///
    /// - Parameter includeDisabled: Pass `true` to include Settings pages from non-active plugins; defaults to `false`.
    ///
    /// - Returns: Pairs of owning plugin identifier and `SettingsPage` in registration order.
    public func allSettingsPages(includeDisabled: Bool = false) -> [(pluginID: String, page: SettingsPage)] {

        registrationOrder.compactMap { id in
            guard
                let entry = entries[id],
                includeDisabled || entry.state == .active,
                let page = entry.plugin.settingsPage
            else {
                return nil
            }
            return (pluginID: id, page: page)
        }

    }

    /// Returns the scoped `PluginStorage` assigned to `pluginID`, or `nil` if not registered.
    ///
    /// - Parameter pluginID: The reverse-DNS plugin identifier to look up.
    ///
    /// - Returns: The plugin's isolated `PluginStorage`, or `nil`.
    public func storage(for pluginID: String) -> (any PluginStorage)? {

        entries[pluginID]?.context.storage

    }

    /// Returns active activities owned by `pluginID`, sorted by priority and recency.
    ///
    /// - Parameter pluginID: The reverse-DNS plugin identifier to filter by.
    ///
    /// - Returns: Active `NotchActivity` descriptors belonging to `pluginID`.
    public func activities(for pluginID: String) -> [NotchActivity] {

        activeActivities.filter { $0.pluginID == pluginID }

    }

    /// Returns a specific active activity belonging to `pluginID`, or `nil` if absent.
    ///
    /// - Parameters:
    ///   - pluginID: The owning plugin's reverse-DNS identifier.
    ///   - activityID: The plugin-local activity identifier.
    ///
    /// - Returns: The matching active `NotchActivity`, or `nil`.
    public func activity(pluginID: String, id activityID: String) -> NotchActivity? {

        activitiesByQualifiedID["\(pluginID).\(activityID)"]

    }

    // MARK: - Action Routing

    /// Routes an incoming `PluginAction` to its target active plugin.
    ///
    /// - Parameter action: The action payload targeting a registered plugin.
    ///
    /// - Throws: `MacHooError.pluginNotFound` if the target is unregistered, `MacHooError.pluginNotActive`
    ///   if the target is not currently active, or any error thrown by `handleAction(_:in:)`.
    public func sendAction(_ action: PluginAction) async throws {

        guard let entry = entries[action.pluginID] else {

            throw MacHooError.pluginNotFound(action.pluginID)

        }

        guard entry.state == .active else {

            throw MacHooError.pluginNotActive(action.pluginID)

        }

        try await entry.plugin.handleAction(action, in: entry.context)

    }

    // MARK: - Context Callbacks

    fileprivate func publishActivity(_ activity: NotchActivity, for pluginID: String) throws {

        try verifyOwnership(activity: activity, expectedPluginID: pluginID)
        try activity.validate()

        if activity.state == .dismissed {

            activitiesByQualifiedID.removeValue(forKey: activity.qualifiedID)

        } else {

            activitiesByQualifiedID[activity.qualifiedID] = activity

        }

        refreshActiveActivities()

    }

    fileprivate func updateActivity(_ activity: NotchActivity, for pluginID: String) throws {

        try verifyOwnership(activity: activity, expectedPluginID: pluginID)
        try activity.validate()

        guard activitiesByQualifiedID[activity.qualifiedID] != nil else {

            throw MacHooError.activityNotFound(pluginID: pluginID, activityID: activity.id)

        }

        if activity.state == .dismissed {

            activitiesByQualifiedID.removeValue(forKey: activity.qualifiedID)

        } else {

            activitiesByQualifiedID[activity.qualifiedID] = activity

        }

        refreshActiveActivities()

    }

    fileprivate func dismissActivity(pluginID: String, id activityID: String) {

        let key = "\(pluginID).\(activityID)"
        guard activitiesByQualifiedID.removeValue(forKey: key) != nil else { return }

        refreshActiveActivities()

    }

    fileprivate func dismissAllActivities(for pluginID: String) {

        let previousCount = activitiesByQualifiedID.count
        activitiesByQualifiedID = activitiesByQualifiedID.filter { $0.value.pluginID != pluginID }

        if activitiesByQualifiedID.count != previousCount {

            refreshActiveActivities()

        }

    }

    fileprivate func dispatchOutboundAction(_ action: PluginAction) async throws {

        if let onOutboundAction {

            try await onOutboundAction(action)

        }

    }

    // MARK: - Private Helpers

    private func verifyOwnership(activity: NotchActivity, expectedPluginID: String) throws(MacHooError) {

        guard activity.pluginID == expectedPluginID else {

            throw .pluginIDMismatch(expected: expectedPluginID, actual: activity.pluginID)

        }

    }

    private func refreshPluginInfos() {

        pluginInfos = registrationOrder.compactMap { id in
            guard let entry = entries[id] else { return nil }
            return RegisteredPluginInfo(
                manifest: entry.plugin.manifest,
                state: entry.state,
                commands: entry.plugin.commands,
                shortcuts: entry.plugin.shortcuts,
                hasSettingsPage: entry.plugin.settingsPage != nil
            )
        }

    }

    private func refreshActiveActivities() {

        // Three-tier tie-breaker keeps SwiftUI diffing deterministic when two activities land
        // with identical priority and timestamps instead of jittering on Dictionary hash order.
        activeActivities = activitiesByQualifiedID.values.sorted { lhs, rhs in
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
            return lhs.qualifiedID < rhs.qualifiedID
        }
        onActivitiesChanged.emit(activeActivities)

    }

}

// MARK: - Private Registry Support

@MainActor
private final class PluginEntry {

    let plugin: any MacHooPlugin
    var context: RegistryHostContext
    var state: PluginLifecycleState
    var stopping = false
    var restoring = false
    var generation: UInt64 = 0
    var activationTask: Task<Void, any Error>?

    init(
        plugin: any MacHooPlugin,
        context: RegistryHostContext,
        state: PluginLifecycleState
    ) {

        self.plugin  = plugin
        self.context = context
        self.state   = state

    }

}

@MainActor
private final class RegistryHostContext: MacHooHostContext {

    let pluginID: String
    let storage: any PluginStorage

    // SAFETY: Weak back-reference breaks the MacHooRegistry -> entries -> PluginEntry -> context
    // retain cycle that would otherwise pin every registered plugin in memory until process exit.
    private weak var owner: MacHooRegistry?
    private var publishing = true
    private var registry: MacHooRegistry? { publishing ? owner : nil }

    var isRetired: Bool { owner == nil }

    func stopPublishing() { publishing = false }

    func retire() { owner = nil }

    init(
        pluginID: String,
        storage: any PluginStorage,
        registry: MacHooRegistry
    ) {

        self.pluginID = pluginID
        self.storage  = storage
        self.owner    = registry

    }

    var environment: HostEnvironmentInfo {

        registry?.environment ?? .default

    }

    var capabilities: any HostCapabilities {

        owner?.capabilities ?? DefaultHostCapabilities.noop

    }

    func publish(_ activity: NotchActivity) throws {

        guard let registry else { throw MacHooError.pluginNotActive(pluginID) }
        try registry.publishActivity(activity, for: pluginID)

    }

    func update(_ activity: NotchActivity) throws {

        guard let registry else { throw MacHooError.pluginNotActive(pluginID) }
        try registry.updateActivity(activity, for: pluginID)

    }

    func dismissActivity(id activityID: String) {

        registry?.dismissActivity(pluginID: pluginID, id: activityID)

    }

    func dismissAllActivities() {

        registry?.dismissAllActivities(for: pluginID)

    }

    func dispatch(_ action: PluginAction) async throws {

        guard let registry else { throw MacHooError.pluginNotActive(pluginID) }
        try await registry.dispatchOutboundAction(action)

    }

    func activeActivities() -> [NotchActivity] {

        registry?.activities(for: pluginID) ?? []

    }

}
