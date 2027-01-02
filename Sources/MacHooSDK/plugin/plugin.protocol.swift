import Foundation

// MARK: - MacHoo Plugin Protocol

/// Defines the entry point implemented by every compile-time SwiftPM plugin built for `MacHooSDK`.
///
/// Only `manifest` is required. Commands, shortcuts, Settings, lifecycle hooks, and action
/// handling all ship with empty defaults so a minimal plugin stays concise.
@MainActor
public protocol MacHooPlugin {

    // MARK: - Metadata

    /// Provides static metadata identifying the plugin and its declared requirements.
    var manifest: PluginManifest { get }

    // MARK: - Capabilities & Settings

    /// Lists commands exposed to host command palettes and quick launchers.
    var commands: [PluginCommand] { get }

    /// Lists keyboard shortcuts offered by the plugin.
    var shortcuts: [ShortcutDescriptor] { get }

    /// Supplies an optional Settings page presented in the host Preferences window.
    var settingsPage: SettingsPage? { get }

    /// Supplies an optional native SwiftUI / AppKit floating scene for in-process `MacHooSDKRuntime` hosts.
    var nativeFloatingScene: NativeFloatingScene? { get }

    /// Supplies an optional native SwiftUI / AppKit Lock Screen scene for in-process `MacHooSDKRuntime` hosts.
    var nativeLockScreenScene: NativeLockScreenScene? { get }

    /// Declares portable preference keys owned by this plugin for host backup and restore.
    var backupSchema: PluginBackupSchema { get }

    // MARK: - Lifecycle

    /// Activates the plugin once when enabled by the host.
    ///
    /// - Parameter context: Host context used to publish activities, read storage, and inspect environment state.
    /// - Throws: Any plugin-defined startup error that should prevent activation.
    func activate(in context: any MacHooHostContext) async throws

    /// Tears down plugin resources when disabled or unregistered by the host.
    func deactivate() async

    // MARK: - Actions

    /// Handles an action routed from a notch button, command palette entry, shortcut, or IPC message.
    ///
    /// - Parameters:
    ///   - action: Action payload describing the trigger source and identifier.
    ///   - context: Host context for publishing updates or accessing plugin storage.
    /// - Throws: Any error surfaced while executing the action.
    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws

    // MARK: - Hot Reload

    /// Captures ephemeral runtime state immediately before a live hot-reload swap.
    ///
    /// - Returns: Serialized opaque state bytes passed to the replacement instance, or `nil` if stateless.
    func captureReloadState() -> Data?

    /// Restores ephemeral runtime state captured from the previous instance during a live hot-reload swap.
    ///
    /// - Parameters:
    ///   - data: Opaque state bytes previously produced by `captureReloadState()`.
    ///   - context: Host context for re-publishing restored activities or UI state.
    func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async

}

// MARK: - Default Implementations

public extension MacHooPlugin {

    /// Returns an empty command list by default.
    var commands: [PluginCommand] { [] }

    /// Returns an empty shortcut list by default.
    var shortcuts: [ShortcutDescriptor] { [] }

    /// Returns `nil`, indicating the plugin provides no Settings page by default.
    var settingsPage: SettingsPage? { nil }

    /// Returns `nil`, indicating the plugin provides no native in-process floating scene by default.
    var nativeFloatingScene: NativeFloatingScene? { nil }

    /// Returns `nil`, indicating the plugin provides no native in-process Lock Screen scene by default.
    var nativeLockScreenScene: NativeLockScreenScene? { nil }

    /// Returns `.empty`, indicating no portable backup keys by default.
    var backupSchema: PluginBackupSchema { .empty }

    /// Performs no startup work by default.
    func activate(in context: any MacHooHostContext) async throws {}

    /// Performs no teardown work by default.
    func deactivate() async {}

    /// Ignores incoming actions by default.
    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {}

    /// Returns `nil`, opting out of ephemeral hot-reload state transfer by default.
    func captureReloadState() -> Data? { nil }

    /// Ignores restored hot-reload payloads by default.
    func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {}

}
