import FocusPulseExtension
import Foundation
import MacHooSDK
import MacHooSDKTesting
import Observation

// MARK: - File-Backed Plugin Storage

/// Persists plugin key-value pairs in a single scoped JSON file so harness restarts can verify
/// real cross-process settings and runtime-state restoration without touching user preferences.
public final class HarnessFilePluginStorage: PluginStorage, @unchecked Sendable {

    // MARK: - Properties

    /// Reverse-DNS plugin namespace identifier.
    public let pluginID: String

    private let fileURL: URL
    // SAFETY: `lock` serializes every read/write and atomic disk flush against concurrent callers.
    private let lock = NSLock()
    private var entries: [String: Data]

    // MARK: - Lifecycle

    /// Creates a file-backed plugin storage instance, loading any previously persisted entries.
    ///
    /// - Parameters:
    ///   - pluginID: Owning plugin identifier.
    ///   - fileURL: Destination JSON file path owned by the harness session.
    public init(pluginID: String, fileURL: URL) {

        self.pluginID = pluginID
        self.fileURL  = fileURL
        self.entries  = Self.loadEntries(from: fileURL, pluginID: pluginID)

    }

    // MARK: - PluginStorage

    public func data(forKey key: String) -> Data? {

        lock.withLock { entries[key] }

    }

    public func setData(_ data: Data?, forKey key: String) throws {

        if key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

            throw MacHooError.invalidStorageKey(key)

        }

        try lock.withLock {

            if let data {

                entries[key] = data

            } else {

                entries.removeValue(forKey: key)

            }

            try persistLocked()

        }

    }

    public func removeValue(forKey key: String) {

        lock.withLock {

            entries.removeValue(forKey: key)
            try? persistLocked()

        }

    }

    public func allKeys() -> Set<String> {

        lock.withLock { Set(entries.keys) }

    }

    public func removeAll() {

        lock.withLock {

            entries.removeAll()
            try? persistLocked()

        }

    }

    // MARK: - Private Persistence

    private struct DiskEnvelope: Codable {

        let pluginID: String
        let entriesBase64: [String: String]

    }

    private static func loadEntries(from url: URL, pluginID: String) -> [String: Data] {

        guard let raw = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode(DiskEnvelope.self, from: raw),
              decoded.pluginID == pluginID
        else {

            return [:]

        }

        var result: [String: Data] = [:]
        for (key, base64) in decoded.entriesBase64 {

            if let bytes = Data(base64Encoded: base64) {

                result[key] = bytes

            }

        }

        return result

    }

    private func persistLocked() throws {

        var encoded: [String: String] = [:]
        for (key, value) in entries {

            encoded[key] = value.base64EncodedString()

        }

        let envelope = DiskEnvelope(pluginID: pluginID, entriesBase64: encoded)
        let encoder  = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let bytes = try encoder.encode(envelope)

        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try bytes.write(to: fileURL, options: .atomic)

    }

}

// MARK: - Simulated Permission & Fault Controls

/// Controls simulated capability authorization and transient fault injection inside `FocusPulseHarness`.
@MainActor
public final class HarnessPermissionController {

    /// When `true`, stay-awake capability calls fail with `FocusPulseServiceError.permissionDenied`.
    public var denyStayAwakePermission = false

    /// When `true`, outbound action dispatches fail with `FocusPulseServiceError.permissionDenied`.
    public var denyActionDispatchPermission = false

    /// One-shot transient error injected on the next stay-awake request, then cleared.
    public var nextStayAwakeErrorMessage: String?

    /// One-shot transient error injected on the next outbound action dispatch, then cleared.
    public var nextDispatchErrorMessage: String?

    /// Creates a default all-granted simulated permission controller.
    public init() {}

}

// MARK: - Signal Listener Counts

/// Summarizes live `MacHooSignal` listener counts across every simulated host capability stream.
public struct SignalListenerSnapshot: Sendable, Hashable, Codable {

    public let focus: Int
    public let activeApp: Int
    public let systemBattery: Int
    public let displaySleep: Int

    /// Total number of connected listeners across all four push streams.
    public var total: Int {

        focus + activeApp + systemBattery + displaySleep

    }

}

// MARK: - Standalone Harness Host Controller

/// Coordinates `MacHooRegistry`, `MockHostCapabilities`, simulated permissions, and `FocusPulsePlugin`
/// without any private host source or hardcoded feature views.
@MainActor
@Observable
public final class HarnessHostController {

    // MARK: - Properties

    /// Underlying `MacHooRegistry` managing `FocusPulsePlugin` lifecycle and published activities.
    public let registry: MacHooRegistry

    /// Controllable mock capabilities double from `MacHooSDKTesting`.
    public let capabilities: MockHostCapabilities

    /// Active `FocusPulsePlugin` loaded into `registry`.
    public private(set) var plugin: FocusPulsePlugin

    /// Permission and fault-injection gate wired into simulated capability hooks.
    @ObservationIgnored
    public let permissions = HarnessPermissionController()

    /// Chronological record of outbound actions dispatched by the extension.
    public private(set) var outboundActions: [PluginAction] = []

    /// Active surface style simulated by the harness shell.
    public var surfaceKind: NotchSurfaceKind = .dynamicIsland {
        didSet { syncHostEnvironment() }
    }

    /// Active presentation tier displayed by the harness shell.
    public var tier: NotchPresentationTier = .expanded

    /// Controls visibility of the non-interactive camera cutout / hardware notch geometry guide.
    public var showGeometryGuide = true

    /// Simulated host Reduce Motion accessibility flag.
    public var prefersReducedMotion = false {
        didSet { syncHostEnvironment() }
    }

    /// Simulated host Low Power Mode flag.
    public var simulatedLowPowerMode = false {
        didSet {
            syncHostEnvironment()
            pushBattery(percentage: simulatedBatteryPercent, isCharging: simulatedCharging, isLowPowerMode: simulatedLowPowerMode)
        }
    }

    /// Simulated display sleep flag.
    public var simulatedDisplayAsleep = false {
        didSet {
            capabilities.simulateDisplaySleep(simulatedDisplayAsleep)
        }
    }

    /// Simulated battery percentage for interactive controls.
    public var simulatedBatteryPercent: Int = 86

    /// Simulated charging flag for interactive controls.
    public var simulatedCharging: Bool = true

    /// Simulated Focus mode toggle for interactive controls.
    public var simulatedFocusActive: Bool = true

    /// Simulated Focus mode name.
    public var simulatedFocusName: String = "Work"

    /// Simulated frontmost app name.
    public var simulatedAppName: String = "Xcode"

    /// Simulated stay-awake permission denial toggle for interactive controls.
    public var simulatedDenyPermissions: Bool = false {
        didSet {
            permissions.denyStayAwakePermission = simulatedDenyPermissions
        }
    }

    /// Tracks whether `plugin` is currently enabled inside `registry`.
    public private(set) var isExtensionActive = false

    @ObservationIgnored
    private let stateFileURL: URL?

    @ObservationIgnored
    private let outboundBox: OutboundActionBox

    // MARK: - Lifecycle

    /// Creates a standalone simulated host controller with optional file-backed storage persistence.
    ///
    /// - Parameters:
    ///   - surfaceKind: Initial simulated surface kind.
    ///   - stateFileURL: Optional JSON file path backing `PluginStorage` across harness restarts.
    public init(
        surfaceKind: NotchSurfaceKind = .dynamicIsland,
        stateFileURL: URL? = nil
    ) {

        let mockCaps    = MockHostCapabilities()
        let storageBox  = InMemoryStorageVault()
        let actionBox   = OutboundActionBox()
        let initialEnv  = HostEnvironmentInfo(
            surfaceKind: surfaceKind,
            cameraCutout: surfaceKind == .dynamicIsland ? .standardPill : .none,
            prefersReducedMotion: false,
            appearance: .dark,
            isLowPowerMode: false
        )

        self.surfaceKind  = surfaceKind
        self.capabilities = mockCaps
        self.plugin       = FocusPulsePlugin()
        self.stateFileURL = stateFileURL
        self.outboundBox  = actionBox

        let capturedStateURL = stateFileURL
        let permRef          = self.permissions

        self.registry = MacHooRegistry(
            environment: initialEnv,
            capabilities: mockCaps,
            storageFactory: { pluginID in
                if let capturedStateURL {

                    return HarnessFilePluginStorage(pluginID: pluginID, fileURL: capturedStateURL)

                }

                return storageBox.storage(for: pluginID)
            },
            onOutboundAction: { action in
                if permRef.denyActionDispatchPermission {

                    throw FocusPulseServiceError.permissionDenied(
                        permission: .systemEvents,
                        reason: "Simulated host policy blocked outbound action dispatch."
                    )

                }

                if let message = permRef.nextDispatchErrorMessage {

                    permRef.nextDispatchErrorMessage = nil
                    throw FocusPulseServiceError.capabilityUnavailable(
                        capability: "ActionDispatch",
                        reason: message
                    )

                }

                actionBox.actions.append(action)
            }
        )

        installSimulatedCapabilityHooks()
        seedInitialSnapshots()

    }

    // MARK: - Lifecycle Control

    /// Registers (if needed) and activates `FocusPulsePlugin` inside `registry`.
    public func activateExtension() async throws {

        if registry.plugin(id: plugin.manifest.id) == nil {

            try registry.register(plugin)

        }

        try await registry.enable(pluginID: plugin.manifest.id)
        isExtensionActive = true
        syncOutboundActions()

    }

    /// Disables `FocusPulsePlugin`, cancelling all signal subscriptions and layer animations.
    public func deactivateExtension() async throws {

        if registry.plugin(id: plugin.manifest.id) != nil {

            try await registry.disable(pluginID: plugin.manifest.id)

        }

        isExtensionActive = false

    }

    /// Tears down the entire registry and clears all active activities.
    public func tearDown() async {

        await registry.tearDownAll()
        isExtensionActive = false

    }

    /// Hot-swaps `FocusPulsePlugin` with a fresh instance while preserving storage and reload state.
    @discardableResult
    public func hotSwapExtension() async throws -> PluginHotSwapResult {

        let replacement = FocusPulsePlugin()
        let result      = try await registry.hotSwap(pluginID: plugin.manifest.id, with: replacement)
        plugin          = replacement
        isExtensionActive = registry.isEnabled(pluginID: replacement.manifest.id)
        return result

    }

    /// Routes an action to the active `FocusPulsePlugin` through `MacHooRegistry`.
    public func sendAction(_ actionID: String, parameters: [String: String] = [:]) async throws {

        let action = PluginAction(
            pluginID: plugin.manifest.id,
            actionID: actionID,
            activityID: FocusPulsePlugin.activityID,
            parameters: parameters
        )
        try await registry.sendAction(action)
        syncOutboundActions()

    }

    // MARK: - Simulated Service Pushes

    /// Pushes a simulated Focus state snapshot to connected listeners.
    public func pushFocus(isActive: Bool, name: String? = nil, symbolName: String? = nil) {

        simulatedFocusActive = isActive
        if let name { simulatedFocusName = name }
        capabilities.simulateFocus(
            FocusStateSnapshot(
                isActive: isActive,
                name: isActive ? (name ?? simulatedFocusName) : nil,
                symbolName: symbolName ?? (isActive ? "laptopcomputer" : "moon")
            )
        )

    }

    /// Pushes a simulated frontmost application snapshot to connected listeners.
    public func pushActiveApp(bundleID: String, name: String) {

        simulatedAppName = name
        capabilities.simulateActiveApp(
            ActiveAppSnapshot(bundleID: bundleID, localizedName: name)
        )

    }

    /// Pushes a simulated battery and Low Power Mode snapshot to connected listeners.
    public func pushBattery(percentage: Int, isCharging: Bool, isLowPowerMode: Bool) {

        simulatedBatteryPercent = percentage
        simulatedCharging       = isCharging
        capabilities.simulateBattery(
            SystemBatterySnapshot(
                percentage: percentage,
                isCharging: isCharging,
                isLowPowerMode: isLowPowerMode
            )
        )

    }

    /// Pushes a simulated display sleep or wake notification.
    public func pushDisplaySleep(_ asleep: Bool) {

        simulatedDisplayAsleep = asleep

    }

    // MARK: - Queries

    /// Returns the currently published primary `NotchActivity` owned by `FocusPulsePlugin`.
    public var activeActivity: NotchActivity? {

        registry.activity(pluginID: plugin.manifest.id, id: FocusPulsePlugin.activityID)

    }

    /// Returns current listener counts across every simulated `MacHooSignal`.
    public func signalListenerSnapshot() -> SignalListenerSnapshot {

        SignalListenerSnapshot(
            focus: capabilities.backing.onFocusChanged.listenerCount,
            activeApp: capabilities.backing.onActiveAppChanged.listenerCount,
            systemBattery: capabilities.backing.onBatteryChanged.listenerCount,
            displaySleep: capabilities.backing.onDisplaySleepChanged.listenerCount
        )

    }

    /// Builds the current `HostEnvironmentInfo` matching the harness toggles.
    public var currentEnvironment: HostEnvironmentInfo {

        HostEnvironmentInfo(
            surfaceKind: surfaceKind,
            cameraCutout: surfaceKind == .dynamicIsland ? .standardPill : .none,
            prefersReducedMotion: prefersReducedMotion,
            appearance: .dark,
            isLowPowerMode: simulatedLowPowerMode
        )

    }

    // MARK: - Private Wiring

    private func syncHostEnvironment() {

        registry.environment = currentEnvironment

    }

    private func syncOutboundActions() {

        outboundActions = outboundBox.actions

    }

    private func seedInitialSnapshots() {

        capabilities.simulateFocus(
            FocusStateSnapshot(isActive: true, name: "Work", symbolName: "laptopcomputer")
        )
        capabilities.simulateActiveApp(
            ActiveAppSnapshot(bundleID: "com.apple.dt.Xcode", localizedName: "Xcode")
        )
        capabilities.simulateBattery(
            SystemBatterySnapshot(percentage: 86, isCharging: true, isLowPowerMode: false)
        )
        capabilities.simulateDisplaySleep(false)

    }

    private func installSimulatedCapabilityHooks() {

        let permRef     = permissions
        let originalAcq = capabilities.backing.onAcquireSleepAssertion
        let originalRel = capabilities.backing.onReleaseSleepAssertion

        capabilities.backing.onAcquireSleepAssertion = { state in
            if permRef.denyStayAwakePermission {

                throw FocusPulseServiceError.permissionDenied(
                    permission: .systemEvents,
                    reason: "Simulated stay-awake permission is denied."
                )

            }

            if let message = permRef.nextStayAwakeErrorMessage {

                permRef.nextStayAwakeErrorMessage = nil
                throw FocusPulseServiceError.capabilityUnavailable(
                    capability: "SleepAssertion",
                    reason: message
                )

            }

            try await originalAcq?(state)
        }

        capabilities.backing.onReleaseSleepAssertion = { id in
            if let message = permRef.nextStayAwakeErrorMessage {

                permRef.nextStayAwakeErrorMessage = nil
                throw FocusPulseServiceError.capabilityUnavailable(
                    capability: "SleepAssertion",
                    reason: message
                )

            }

            try await originalRel?(id)
        }

    }

}

@MainActor
private final class OutboundActionBox {

    var actions: [PluginAction] = []

}
