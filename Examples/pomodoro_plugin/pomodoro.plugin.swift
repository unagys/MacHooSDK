import MacHooSDK
import Observation
import SwiftUI

/// Implements a Pomodoro focus timer plugin built on `MacHooSDK` and Swift Observation.
@MainActor
@Observable
public final class PomodoroPlugin: MacHooPlugin {

    // MARK: - Properties

    /// Static metadata and permission declarations for the Pomodoro plugin.
    public let manifest = PluginManifest(
        id: "dev.machoo.example.pomodoro",
        name: "Pomodoro Focus",
        version: "1.0.0",
        summary: "Tracks focused work sessions beside the camera cutout.",
        category: .productivity,
        symbolName: "timer",
        requiredPermissions: [.shortcuts]
    )

    /// Configured focus session duration in minutes.
    public var focusMinutes                   = 25

    /// Remaining countdown time in seconds for the current session.
    public private(set) var remainingSeconds  = 25 * 60

    /// A Boolean value indicating whether the focus session countdown is actively running.
    public private(set) var isRunning         = false

    // MARK: - Lifecycle

    /// Creates a new `PomodoroPlugin` initialized to a 25-minute paused focus session.
    public init() {}

    // MARK: - Commands, Shortcuts & Settings

    /// Returns the keyboard shortcuts offered by the Pomodoro plugin.
    public var shortcuts: [ShortcutDescriptor] {

        [ShortcutDescriptor(id: "toggle", title: "Toggle Pomodoro", key: "p", modifiers: [.control, .option])]

    }

    /// Returns the command-palette entries exposed by the Pomodoro plugin.
    public var commands: [PluginCommand] {

        [
            PluginCommand(
                id: "toggle",
                title: "Start or Pause Focus",
                symbolName: "playpause",
                defaultShortcut: shortcuts.first
            ),
            PluginCommand(id: "reset", title: "Reset Focus Timer", symbolName: "arrow.counterclockwise")
        ]

    }

    /// Returns the SwiftUI Settings page for configuring the focus session duration.
    public var settingsPage: SettingsPage? {

        SettingsPage(id: manifest.id, title: manifest.name, symbolName: "timer", category: .productivity) {
            PomodoroSettingsView(plugin: self)
        }

    }

    // MARK: - MacHooPlugin Lifecycle & Actions

    /// Loads the persisted focus duration from scoped storage and publishes the initial session activity.
    ///
    /// - Parameters:
    ///   - context: Host context supplying scoped `PluginStorage` and activity publishing.
    ///
    /// - Throws: Any storage decoding error or activity publishing failure.
    public func activate(in context: any MacHooHostContext) async throws {

        focusMinutes     = try context.storage.value(forKey: "focusMinutes", default: 25)
        remainingSeconds = focusMinutes * 60
        try publishActivity(in: context)

    }

    /// Pauses any active focus session when the host disables or unregisters the plugin.
    public func deactivate() async {

        isRunning = false

    }

    /// Handles timer control actions (`"toggle"`, `"reset"`, `"tick"`, and `"setDuration"`) and republishes state.
    ///
    /// - Parameters:
    ///   - action: Action routed from the notch control, shortcut, command palette, or test harness.
    ///   - context: Host context used to persist updated durations and publish activity changes.
    ///
    /// - Throws: Any storage persistence error or activity publishing failure.
    public func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        // Keeping countdown advancement driven by explicit `"tick"` actions avoids an internal
        // background `Timer` — zero idle wakeups when paused and 100% deterministic unit tests.
        switch action.actionID {
        case "toggle":
            isRunning.toggle()
        case "reset":
            isRunning        = false
            remainingSeconds = focusMinutes * 60
        case "tick" where isRunning && remainingSeconds > 0:
            remainingSeconds -= 1
        case "setDuration":
            // Clamp to `1...120` to stay aligned with `PomodoroSettingsView`'s stepper bounds.
            if let minutes = action.parameters["minutes"].flatMap(Int.init), (1...120).contains(minutes) {

                focusMinutes     = minutes
                remainingSeconds = minutes * 60
                try context.storage.set(minutes, forKey: "focusMinutes")

            }
        default:
            break
        }

        try publishActivity(in: context)

    }

    // MARK: - Formatting

    /// Returns `remainingSeconds` formatted as zero-padded `MM:SS` text.
    public var formattedRemaining: String {

        String(format: "%02d:%02d", remainingSeconds / 60, remainingSeconds % 60)

    }

    // MARK: - Private Helpers

    private func publishActivity(in context: any MacHooHostContext) throws {

        let label    = formattedRemaining
        // `max(1, ...)` prevents `0 / 0` NaN progress from poisoning SwiftUI's `ProgressView` if
        // a caller mutates `focusMinutes` to `<= 0` directly on the observable model.
        let progress = 1.0 - (Double(remainingSeconds) / Double(max(1, focusMinutes * 60)))
        let state: NotchActivityState = remainingSeconds == 0 ? .completed : (isRunning ? .active : .paused)

        let content = NotchContent(
            title: isRunning ? "Focusing" : "Focus Ready",
            subtitle: label,
            symbolName: "timer",
            badgeText: label,
            progress: progress,
            actions: [
                NotchContentAction(id: "toggle", title: isRunning ? "Pause" : "Start", role: .primary)
            ]
        )

        let activity = NotchActivity(
            id: "session",
            pluginID: manifest.id,
            priority: isRunning ? .high : .normal,
            style: .accent,
            state: state,
            cameraCutoutLayout: .flankCamera,
            content: content
        )
        .compactLeading { Image(systemName: "timer") }
        // `monospacedDigit()` keeps the compact pill width steady instead of jittering left/right
        // every second as proportional digits (`1` vs `8`) change advance widths.
        .compactTrailing { Text(label).monospacedDigit() }

        try context.publish(activity)

    }

}

// MARK: - Settings View

private struct PomodoroSettingsView: View {

    // Mutates `focusMinutes` in memory for live bindings; durable persistence to `PluginStorage`
    // is handled by the `"setDuration"` action path.
    @Bindable var plugin: PomodoroPlugin

    var body: some View {

        Form {
            Stepper("Focus Duration: \(plugin.focusMinutes) min", value: $plugin.focusMinutes, in: 1...120)
        }

    }

}
