import Foundation

// MARK: - MacHoo Error

/// Represents errors thrown during manifest validation, plugin lifecycle management, activity publishing, storage access, or wire decoding.
public enum MacHooError: Error, Sendable, Hashable, LocalizedError {

    // MARK: - Manifest & Registration Errors

    /// Indicates that a plugin or bundle manifest failed schema or invariant validation.
    case invalidManifest(reason: String)

    /// Indicates that a plugin with the same reverse-DNS identifier is already registered.
    case duplicatePluginID(String)

    /// Indicates that no registered plugin matches the requested identifier.
    case pluginNotFound(String)

    /// Indicates that an operation requires an active plugin, but the target plugin is disabled or failed.
    case pluginNotActive(String)

    // MARK: - Activity Errors

    /// Indicates that a notch activity descriptor or its declarative content failed validation.
    case invalidActivity(reason: String)

    /// Indicates that a plugin attempted to mutate an activity owned by another plugin.
    case pluginIDMismatch(expected: String, actual: String)

    /// Indicates that no active activity with the specified identifier exists for the plugin.
    case activityNotFound(pluginID: String, activityID: String)

    // MARK: - Storage Errors

    /// Indicates that a storage key was empty or contained only whitespace.
    case invalidStorageKey(String)

    /// Indicates that encoding or decoding a persisted storage value failed.
    case storageCodingFailed(key: String, underlyingDescription: String)

    // MARK: - Wire & Reload Errors

    /// Indicates that an incoming wire message declared an incompatible protocol version.
    case unsupportedProtocolVersion(received: MacHooProtocolVersion, supported: MacHooProtocolVersion)

    /// Indicates that an IPC payload or URL route could not be decoded or validated.
    case invalidWirePayload(reason: String)

    /// Indicates that an IPC transport or dynamic loader operation failed.
    case ipcTransportFailed(reason: String)

    /// Indicates that a hot-reload state envelope could not be decoded or did not match the target plugin.
    case reloadStateInvalid(reason: String)

    // MARK: - LocalizedError

    /// Returns a human-readable diagnostic description of the failure.
    public var errorDescription: String? {

        switch self {
        case .invalidManifest(let reason):
            return "Invalid plugin manifest: \(reason)"
        case .duplicatePluginID(let id):
            return "A plugin with identifier '\(id)' is already registered."
        case .pluginNotFound(let id):
            return "No plugin registered with identifier '\(id)'."
        case .pluginNotActive(let id):
            return "Plugin '\(id)' is not currently active."
        case .invalidActivity(let reason):
            return "Invalid notch activity: \(reason)"
        case .pluginIDMismatch(let expected, let actual):
            return "Activity plugin ID '\(actual)' does not match owning plugin '\(expected)'."
        case .activityNotFound(let pluginID, let activityID):
            return "Activity '\(activityID)' was not found for plugin '\(pluginID)'."
        case .invalidStorageKey(let key):
            return "Invalid storage key '\(key)'."
        case .storageCodingFailed(let key, let underlyingDescription):
            return "Failed to encode or decode value for key '\(key)': \(underlyingDescription)"
        case .unsupportedProtocolVersion(let received, let supported):
            return "Unsupported wire protocol version \(received); host supports \(supported)."
        case .invalidWirePayload(let reason):
            return "Invalid wire payload: \(reason)"
        case .ipcTransportFailed(let reason):
            return "IPC transport failed: \(reason)"
        case .reloadStateInvalid(let reason):
            return "Invalid hot-reload state: \(reason)"
        }

    }

}
