# Automatic Native Settings Forms

`MacHooSDK` generates live, host-rendered Preferences interfaces directly from a type-safe Swift settings model using existing `MacHooUI` wire primitives (`MacHooSurfaceKind.settingsForm`), `PluginStorage`, and `PluginBackupSchema`.

Extensions declare their preferences once as a `SettingsFormSchema<State>` bound to a `Sendable` struct via `WritableKeyPath`s, then connect that schema to `context.storage` through `SettingsForm<State>`. The SDK derives the declarative `MacHooViewNode` tree, validates and commits incoming `PluginAction` updates, emits typed change events, handles scoped resets, and exports a deterministic `PluginBackupSchema` with no hand-maintained action parsers or duplicate key lists.

## Requirements

- **Permission:** declare `.settingsForm` (and `.ipc` for out-of-process extensions) in `PluginManifest.requiredPermissions`.
- **Platform:** Swift 6.0+, macOS 14.0+, zero external dependencies.

## Supported Native Controls & Wire Mapping

Every field factory binds at compile time to a matching Swift property type on `State` and emits only native `MacHooUI` AST nodes:

| Factory | Swift Property Type | Emitted `MacHooViewNode` | `PluginStorage` JSON Type | `PluginBackupSchema` Bucket |
| --- | --- | --- | --- | --- |
| `SettingsField.toggle(...)` | `Bool` | `.toggle` | `Bool` | `boolKeys` |
| `SettingsField.text(..., presentation: .singleLine)` | `String` | Labeled `.textField` | `String` | `stringKeys` |
| `SettingsField.text(..., presentation: .multiLine(...))` | `String` | Labeled `.textArea` | `String` | `stringKeys` |
| `SettingsField.picker(..., presentation: .menu)` | `RawRepresentable` (`RawValue == String`) | `.picker` | `String` (`rawValue`) | `stringKeys` |
| `SettingsField.picker(..., presentation: .segmented)` | `RawRepresentable` (`RawValue == String`) | Labeled `.segmented` | `String` (`rawValue`) | `stringKeys` |
| `SettingsField.slider(...)` | `Int` or `Double` | `.slider` | `Int` / `Double` | `intKeys` / `doubleKeys` |
| `SettingsField.stepper(...)` | `Int` or `Double` | `.stepper` | `Int` / `Double` | `intKeys` / `doubleKeys` |
| `SettingsField.color(...)` | `SettingsColor` | `.colorPicker` | `String` (`#RRGGBB` / `#RRGGBBAA`) | `stringKeys` |

### Grouping, Collapsible Sections & Reset Controls

- **`SettingsSection`** renders as a native `.glassCard` by default or as a zero-IPC `.disclosure` when `isCollapsible: true` (`actionID: nil` so collapse/expand stays local to the host view).
- **Empty hidden sections are omitted automatically:** if a section's `visibleWhen` predicate evaluates to `false` or all of its child fields are currently hidden, the section card is excluded from the emitted AST.
- **Scoped resets:** enable `showsResetButton: true` on `SettingsFormSchema` (full form reset) and/or individual `SettingsSection` declarations (section reset), or call `form.reset(.all | .section(id:) | .field(key:))` programmatically. Resets remove only schema-owned keys via throwing `PluginStorage.setData(nil, forKey:)` and never touch unrelated keys stored in the same plugin namespace.

## Quick Integration Example

```swift
import MacHooSDK

struct TimerPreferences: Sendable, Equatable {

    enum SoundStyle: String, SettingsEnumOption {

        case gentle
        case chime
        case silent

        var settingsLabel: String {

            switch self {
            case .gentle: "Gentle"
            case .chime:  "Chime"
            case .silent: "Silent"
            }

        }

    }

    var enabled: Bool              = true
    var label: String              = "Focus"
    var focusMinutes: Int          = 25
    var dimOpacity: Double         = 0.35
    var soundStyle: SoundStyle     = .gentle
    var accentColor: SettingsColor = SettingsColor(red: 0x0A, green: 0x84, blue: 0xFF)

}

@MainActor
final class TimerPlugin: MacHooPlugin {

    let manifest = PluginManifest(
        id: "com.example.timer",
        name: "Timer",
        version: "1.0.0",
        summary: "Configurable focus timer.",
        requiredPermissions: [.ipc, .settingsForm]
    )

    let settingsSchema: SettingsFormSchema<TimerPreferences>
    private var settingsForm: SettingsForm<TimerPreferences>?
    private var settingsSub: MacHooSubscription?

    var backupSchema: PluginBackupSchema { settingsSchema.backupSchema }

    init() throws {

        self.settingsSchema = try SettingsFormSchema(
            surfaceID: "timer.settings",
            title: "Timer Settings",
            symbolName: "timer",
            defaults: TimerPreferences(),
            validateState: { state in
                if state.soundStyle == .silent && state.dimOpacity < 0.2 {

                    return "Silent mode requires backdrop opacity of at least 0.20."

                }
                return nil
            }
        ) {
            SettingsSection(id: "general", title: "General") {
                SettingsField.toggle(key: "enabled", title: "Enable Timer", binding: \.enabled)
                SettingsField.text(
                    key: "label",
                    title: "Session Label",
                    placeholder: "Enter label",
                    binding: \.label,
                    validation: .nonEmpty(maxLength: 64, trimWhitespace: true)
                )
                .visibleWhen(\.enabled)
                SettingsField.picker(
                    key: "soundStyle",
                    title: "Completion Sound",
                    binding: \.soundStyle
                )
                .visibleWhen(\.enabled)
            }

            SettingsSection(id: "tuning", title: "Timing & Accent", showsResetButton: true) {
                SettingsField.stepper(
                    key: "focusMinutes",
                    title: "Duration",
                    binding: \.focusMinutes,
                    in: 5...120,
                    step: 5,
                    unit: " min"
                )
                SettingsField.slider(
                    key: "dimOpacity",
                    title: "Backdrop Opacity",
                    binding: \.dimOpacity,
                    in: 0.0...1.0,
                    step: 0.05
                )
                SettingsField.color(
                    key: "accentColor",
                    title: "Accent Color",
                    binding: \.accentColor
                )
            }
            .visibleWhen(\.enabled)
        }

    }

    func activate(in context: any MacHooHostContext) async throws {

        let form = try SettingsForm(schema: settingsSchema, storage: context.storage)
        settingsSub = form.onChange(of: \.focusMinutes) { _, newMinutes in
            // React to committed preference changes.
            _ = newMinutes
        }
        settingsForm = form
        try await form.publish(to: context)

    }

    func deactivate() async {

        settingsSub?.disconnect()
        settingsSub  = nil
        settingsForm = nil

    }

    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        guard let settingsForm else { return }
        _ = try await settingsForm.handleAction(action, in: context)

    }

}
```

## Runtime Guarantees

### Commit-Before-Visibility & Persistence Rollback

- Mutations from `apply(_:)`, `commit(_:)`, and `reset(_:)` validate field-level rules and optional cross-field `validateState` predicates on an isolated candidate copy before touching `PluginStorage`.
- `SettingsForm` writes to `PluginStorage` **before** updating `values`, advancing `revision`, or notifying `onChange` observers. Code inspecting `form.values` while `PluginStorage.setData(_:forKey:)` is executing still observes the prior committed state.
- With [FilePluginStorage](persistence.md), a form loads one coherent snapshot. One transaction writes every changed key or clears a reset scope. The writer compares the stored fields against the last loaded snapshot and rejects a stale editor. Call `reloadFromStorage()` before retrying. Unrelated keys can change independently. A failed reload retains the last known values and returns a `storageUnavailable` issue.
- Legacy stores use individual writes. If a write fails, the form attempts to restore earlier values in reverse order. A failed rollback is reported. The in-memory values and revision only advance after success.

### Action Guards & Conditional Visibility

Each emitted control carries a deterministic, surface-scoped, revision-tagged identifier (`mhsf.<tag>.r<revision>.<target>`). Incoming `PluginAction`s pass through an ordered guard pipeline:

1. **Plugin ownership:** mismatches against `pluginID` reject with `.pluginMismatch`.
2. **Surface ownership:** actions belonging to other plugin routes return `.ignored`; tampered form actions or mismatched `surfaceID` / `activityID` reject with `.surfaceMismatch` or `.malformedAction`.
3. **Duplicate replay detection:** exact replays of recently committed actions reject with `.duplicateAction` (bounded 64-entry history). Failed persistence attempts are not recorded, so retrying after recovery succeeds.
4. **Revision freshness:** superseded or forged future revisions reject with `.staleAction(expectedRevision:receivedRevision:)`.
5. **Visibility enforcement:** actions targeting a hidden field or hidden section (even at the current revision) reject with `.hiddenField` / `.hiddenSection`.
6. **Strict parsing & validation:** malformed wire literals (such as `"yes"` for a toggle, `"NaN"` or `"0x1p2"` for a number, or fractional `"25.4"` for an integer field) reject with `.malformedAction`; out-of-range, off-step, unknown enum, invalid hex color, or failed custom/cross-field checks reject with `.validationFailed`.
7. **Automatic host reconciliation:** `handleAction(_:in:)` republishes the committed `settingsForm` surface after `.applied`, `.reset`, `.rejected(.validationFailed)`, and `.rejected(.persistenceFailed)` so optimistic host controls snap back to authoritative values without custom plugin glue. Spoofed, mismatched, duplicate, stale, hidden, malformed, unchanged, and ignored actions do not trigger a republish.

### Safe Hydration & Namespace Isolation

- `SettingsForm.init` verifies `pluginID == storage.pluginID` and validates `pluginID` via `PluginManifest.validatePluginID`.
- Corrupt JSON bytes or persisted values that violate updated schema constraints never crash initialization: affected keys fall back to `schema.defaults` and are reported in `form.loadIssues` without mutating `storage`.
- Multiple forms sharing one plugin's `PluginStorage` can set distinct `surfaceID`s and `storagePrefix` values so keys, resets, and `PluginBackupSchema` exports remain strictly partitioned.

## Wire Limitations & Missing Native Primitives

`SettingsForm` intentionally emits only real, host-supported `MacHooUI` controls and does not synthesize fake fallback controls:

- **No keyboard shortcut recorder node:** `MacHooViewNode` currently has no native key-capture control (such as a `.shortcutRecorder` node). Adding shortcut recording requires a new `MacHooViewNode` case with modifier/key validation limits, a native host key-capture leaf handling conflict checks and clear gestures, and simulator parity.
- **Opaque color picker in current host renderers:** `MacHooViewNode.colorPicker` validates both 6-digit `#RRGGBB` and 8-digit `#RRGGBBAA`, and `SettingsField.color(..., allowsAlpha: true)` supports alpha persistence, but current host color-picker leaves configure `supportsOpacity: false` and emit 6-digit `#RRGGBB`. Supporting opacity interactively requires adding an optional `supportsOpacity: Bool` parameter to `.colorPicker`.
- **Secrets belong in `capabilities.secrets`, not `PluginStorage`:** `MacHooViewNode.secureField` is intentionally not bound to `SettingsForm` because `PluginStorage` is designed for non-secret preferences rather than Keychain credentials.
- **No inline file/folder picker, multi-select list, or disabled control state:** file selection remains an explicit action invoking `capabilities.fileDialog`, and `MacHooViewNode` interactive leaves currently support conditional omission rather than a native `isEnabled: Bool` disabled appearance.
- Choose `FilePluginStorage` for atomic multi-key commits. Process termination can interrupt a legacy store between individual writes.
- **AST size limits:** emitted forms are validated eagerly against `MacHooUIValidationLimits` (`maxDepth = 12`, `maxNodes = 128`). Forms with very large field counts should split preferences across multiple `settingsForm` surfaces or collapsible sections.
