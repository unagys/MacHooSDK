import Foundation

/// Entry point implemented by every compile-time SwiftPM plugin built for `MacHooSDK`.
///
/// Only `manifest` is required. Commands, shortcuts, Settings, lifecycle hooks, and action
/// handling all ship with empty defaults so a minimal plugin fits in roughly 15 lines of Swift.
@MainActor
public protocol MacHooPlugin {

    /// Static metadata identifying the plugin and its declared requirements.
    var manifest: PluginManifest { get }

    /// Commands exposed to host command palettes and quick launchers.
    var commands: [PluginCommand] { get }

    /// Keyboard shortcuts offered by the plugin.
    var shortcuts: [ShortcutDescriptor] { get }

    /// Optional Settings page presented in the host Preferences window.
    var settingsPage: SettingsPage? { get }

    /// Portable preference keys owned by this plugin for host backup and restore.
    var backupSchema: PluginBackupSchema { get }

    /// Called once when the host enables the plugin.
    func activate(in context: any MacHooHostContext) async throws

    /// Called when the host disables or unregisters the plugin.
    func deactivate() async

    /// Handles an action routed from a notch button, command palette entry, shortcut, or IPC message.
    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws

    /// Captures ephemeral runtime state right before a live hot-reload swap.
    func captureReloadState() -> Data?

    /// Restores ephemeral runtime state captured from the previous instance during a live hot-reload swap.
    func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async

}

public extension MacHooPlugin {

    var commands: [PluginCommand] { [] }
    var shortcuts: [ShortcutDescriptor] { [] }
    var settingsPage: SettingsPage? { nil }
    var backupSchema: PluginBackupSchema { .empty }

    func activate(in context: any MacHooHostContext) async throws {}
    func deactivate() async {}
    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {}
    func captureReloadState() -> Data? { nil }
    func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {}

}
