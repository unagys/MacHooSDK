import Foundation
import MacHooSDK
import MacHooSDKTesting
import MacHooUI
import Testing

// MARK: - Compilable Example Plugin & Settings Model

/// Demonstrates a complete plugin using `SettingsFormSchema`, `SettingsForm`, `PluginBackupSchema`,
/// and the live `settingsForm` surface with zero manual AST or action boilerplate.
private struct FocusPreferences: Sendable, Equatable {

    enum AlertStyle: String, SettingsEnumOption {

        case subtle
        case banner
        case full

        var settingsLabel: String {

            switch self {
            case .subtle: "Subtle"
            case .banner: "Banner"
            case .full:   "Full Alert"
            }

        }

    }

    enum Density: String, CaseIterable, Sendable {

        case compact
        case comfortable

    }

    var enabled: Bool               = true
    var sessionLabel: String        = "Deep Work"
    var notes: String               = ""
    var alertStyle: AlertStyle      = .banner
    var density: Density            = .comfortable
    var focusMinutes: Int           = 25
    var dimOpacity: Double          = 0.35
    var accentColor: SettingsColor  = SettingsColor(red: 0x0A, green: 0x84, blue: 0xFF)
    var advancedEnabled: Bool       = false
    var webhookEndpoint: String     = "https://example.com/hook"

}

/// Compilable example plugin wiring `SettingsForm` into `MacHooPlugin` lifecycle, `backupSchema`,
/// and `settingsForm` surface action handling.
@MainActor
private final class ExampleFocusPlugin: MacHooPlugin {

    let manifest = PluginManifest(
        id: "dev.machoo.example.focus-settings",
        name: "Focus Settings Example",
        version: "1.0.0",
        summary: "Demonstrates automatic native settings generation on MacHooSDK.",
        category: .productivity,
        symbolName: "timer",
        requiredPermissions: [.ipc, .settingsForm]
    )

    static func makeSchema() throws -> SettingsFormSchema<FocusPreferences> {

        try SettingsFormSchema<FocusPreferences>(
            surfaceID: "focus.preferences",
            title: "Focus Settings",
            subtitle: "Configure session defaults and appearance.",
            symbolName: "timer",
            showsResetButton: true,
            defaults: FocusPreferences(),
            validateState: { state in
                if state.alertStyle == .full && state.dimOpacity < 0.2 {

                    return "Full alerts require backdrop opacity of at least 0.20."

                }
                return nil
            }
        ) {

            SettingsSection(
                id: "general",
                title: "General",
                subtitle: "Core session controls",
                footer: "Changes save immediately after validation."
            ) {

                SettingsField.toggle(
                    key: "enabled",
                    title: "Enable Focus Sessions",
                    binding: \.enabled
                )

                SettingsField.text(
                    key: "sessionLabel",
                    title: "Session Label",
                    placeholder: "Enter session name",
                    helpText: "Shown in the active session header.",
                    binding: \.sessionLabel,
                    validation: .nonEmpty(maxLength: 64, trimWhitespace: true)
                )
                .visibleWhen(\.enabled)

                SettingsField.picker(
                    key: "alertStyle",
                    title: "Alert Style",
                    binding: \.alertStyle,
                    presentation: .menu
                )
                .visibleWhen(\.enabled)

                SettingsField.picker(
                    key: "density",
                    title: "Layout Density",
                    binding: \.density,
                    presentation: .segmented
                ) { option in
                    option == .compact ? "Compact" : "Comfortable"
                }
                .visibleWhen(\.enabled)

            }

            SettingsSection(
                id: "timing",
                title: "Timing & Appearance",
                showsResetButton: true,
                resetButtonTitle: "Reset Timing"
            ) {

                SettingsField.stepper(
                    key: "focusMinutes",
                    title: "Focus Duration",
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

                SettingsField.text(
                    key: "notes",
                    title: "Session Notes",
                    placeholder: "Optional checklist",
                    binding: \.notes,
                    presentation: .multiLine(maxHeight: 88),
                    validation: .bounded(maxLength: 512, allowNewlines: true)
                )

            }
            .visibleWhen(\.enabled)

            SettingsSection(
                id: "advanced",
                title: "Advanced",
                symbolName: "slider.horizontal.3",
                isCollapsible: true,
                initiallyExpanded: false
            ) {

                SettingsField.toggle(
                    key: "advancedEnabled",
                    title: "Enable Webhook",
                    binding: \.advancedEnabled
                )

                SettingsField.text(
                    key: "webhookEndpoint",
                    title: "Webhook URL",
                    placeholder: "https://...",
                    binding: \.webhookEndpoint,
                    validation: .nonEmpty(maxLength: 256, trimWhitespace: true) { value in
                        value.hasPrefix("https://") ? nil : "Webhook URL must use https://."
                    }
                )
                .visibleWhen(\.advancedEnabled)

            }
            .visibleWhen(\.enabled)

        }

    }

    let schema: SettingsFormSchema<FocusPreferences>
    private(set) var form: SettingsForm<FocusPreferences>?
    private(set) var observedChanges: [SettingsFormChange<FocusPreferences>] = []
    private var changeSub: MacHooSubscription?

    var backupSchema: PluginBackupSchema { schema.backupSchema }

    init() throws {

        self.schema = try Self.makeSchema()

    }

    func activate(in context: any MacHooHostContext) async throws {

        let settingsForm = try SettingsForm(
            pluginID: manifest.id,
            schema: schema,
            storage: context.storage
        )
        changeSub = settingsForm.onChange.connect { [weak self] change in
            self?.observedChanges.append(change)
        }
        form = settingsForm
        try await settingsForm.publish(to: context)

    }

    func deactivate() async {

        changeSub?.disconnect()
        changeSub = nil
        form = nil

    }

    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        guard let form else { return }
        _ = try await form.handleAction(action, in: context)

    }

}

// MARK: - Test Doubles & AST Inspectors

/// Inspectable storage double that supports fault injection and commit-visibility hooks.
private final class ControlledPluginStorage: PluginStorage, @unchecked Sendable {

    enum StorageFailure: Error, LocalizedError {

        case diskFull(key: String)

        var errorDescription: String? {

            switch self {
            case .diskFull(let key): "Simulated persistence failure writing '\(key)'."
            }

        }

    }

    let pluginID: String
    private let lock = NSLock()
    private var entries: [String: Data] = [:]
    private var writeLog: [(key: String, isDelete: Bool)] = []
    private var failingKeys: Set<String> = []
    private var failOnWriteNumber: Int?
    private var writeAttempts = 0
    private var beforeWriteHook: (@Sendable (String, Data?) -> Void)?

    init(pluginID: String) {

        self.pluginID = pluginID

    }

    func setFailingKeys(_ keys: Set<String>) {

        lock.withLock { failingKeys = keys }

    }

    func setFailOnWriteNumber(_ number: Int?) {

        lock.withLock {
            failOnWriteNumber = number
            writeAttempts     = 0
        }

    }

    func setBeforeWriteHook(_ hook: (@Sendable (String, Data?) -> Void)?) {

        lock.withLock { beforeWriteHook = hook }

    }

    func recordedWrites() -> [(key: String, isDelete: Bool)] {

        lock.withLock { writeLog }

    }

    func data(forKey key: String) -> Data? {

        lock.withLock { entries[key] }

    }

    func setData(_ data: Data?, forKey key: String) throws {

        let hook = lock.withLock { beforeWriteHook }
        hook?(key, data)

        try lock.withLock {

            writeAttempts += 1
            if failingKeys.contains(key) || failOnWriteNumber == writeAttempts {

                throw StorageFailure.diskFull(key: key)

            }
            writeLog.append((key: key, isDelete: data == nil))
            if let data {

                entries[key] = data

            } else {

                entries.removeValue(forKey: key)

            }

        }

    }

    func removeValue(forKey key: String) {

        lock.withLock { _ = entries.removeValue(forKey: key) }

    }

    func allKeys() -> Set<String> {

        lock.withLock { Set(entries.keys) }

    }

    func removeAll() {

        lock.withLock { entries.removeAll() }

    }

}

/// Extracts real emitted control bindings from a `MacHooViewNode` tree so tests drive the exact wire AST.
private struct EmittedASTIndex {

    struct ControlRecord: Equatable {

        let kind: String
        let key: String
        let actionID: String
        let valueSummary: String

    }

    struct ButtonRecord: Equatable {

        let id: String
        let title: String
        let parameters: [String: String]

    }

    var controlsByKey: [String: ControlRecord] = [:]
    var buttons: [ButtonRecord]                = []
    var keyedIDs: [String]                     = []
    var disclosureIDs: [String]                = []

    init(node: MacHooViewNode) {

        walk(node)

    }

    private mutating func walk(_ node: MacHooViewNode) {

        switch node {
        case .vstack(_, _, let children), .hstack(_, _, let children), .zstack(_, let children),
             .grid(_, _, let children):
            for child in children { walk(child) }
        case .glassCard(_, _, _, let child), .scroll(_, _, let child), .padded(_, _, _, _, let child),
             .animated(_, let child), .styled(_, _, _, _, _, _, _, _, _, _, let child),
             .contextMenu(_, let child):
            walk(child)
        case .keyed(let id, let child):
            keyedIDs.append(id)
            walk(child)
        case .disclosure(let id, _, _, _, _, let child):
            disclosureIDs.append(id)
            walk(child)
        case .hoverOverlay(_, _, let content, let overlay):
            walk(content)
            walk(overlay)
        case .cameraKeepoutRow(let leading, let center, let trailing):
            if let leading { walk(leading) }
            if let center { walk(center) }
            if let trailing { walk(trailing) }
        case .toggle(let key, _, let isOn, let actionID):
            controlsByKey[key] = ControlRecord(kind: "toggle", key: key, actionID: actionID, valueSummary: isOn ? "true" : "false")
        case .textField(let key, _, let value, let submitActionID):
            controlsByKey[key] = ControlRecord(kind: "textField", key: key, actionID: submitActionID, valueSummary: value)
        case .textArea(let key, _, let value, _, let submitActionID):
            controlsByKey[key] = ControlRecord(kind: "textArea", key: key, actionID: submitActionID, valueSummary: value)
        case .picker(let key, _, _, let selectedID, let actionID):
            controlsByKey[key] = ControlRecord(kind: "picker", key: key, actionID: actionID, valueSummary: selectedID)
        case .segmented(let key, _, let selectedID, let actionID):
            controlsByKey[key] = ControlRecord(kind: "segmented", key: key, actionID: actionID, valueSummary: selectedID)
        case .slider(let key, _, let value, _, _, _, let actionID):
            controlsByKey[key] = ControlRecord(kind: "slider", key: key, actionID: actionID, valueSummary: String(value))
        case .stepper(let key, _, let value, _, _, _, _, let actionID):
            controlsByKey[key] = ControlRecord(kind: "stepper", key: key, actionID: actionID, valueSummary: String(value))
        case .colorPicker(let key, _, let hexValue, let actionID):
            controlsByKey[key] = ControlRecord(kind: "colorPicker", key: key, actionID: actionID, valueSummary: hexValue)
        case .button(let id, let title, _, _, let parameters):
            buttons.append(ButtonRecord(id: id, title: title, parameters: parameters))
        default:
            break
        }

    }

    func makeAction(
        pluginID: String,
        surfaceID: String,
        forKey key: String,
        value: String
    ) throws -> PluginAction {

        let control = try #require(controlsByKey[key], "Expected control for key '\(key)' in emitted AST.")
        return PluginAction(
            pluginID: pluginID,
            actionID: control.actionID,
            activityID: surfaceID,
            parameters: [
                "key": control.key,
                "value": value,
                "surfaceID": surfaceID
            ]
        )

    }

    func makeButtonAction(
        pluginID: String,
        surfaceID: String,
        matchingScope scope: String,
        sectionID: String? = nil
    ) throws -> PluginAction {

        let button = try #require(
            buttons.first {
                $0.parameters["scope"] == scope && (sectionID == nil || $0.parameters["sectionID"] == sectionID)
            },
            "Expected reset button for scope '\(scope)'."
        )
        var params = button.parameters
        params["surfaceID"] = surfaceID
        return PluginAction(
            pluginID: pluginID,
            actionID: button.id,
            activityID: surfaceID,
            parameters: params
        )

    }

}

// MARK: - Settings Form Tests

@Suite("Automatic Native Settings Forms")
struct SettingsFormTests {

    @Test("A native store commits a multi-field form once and rejects obsolete editors without dropping sibling data")
    @MainActor
    func fileBackedCommitAndConflictingEditors() throws {

        let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let id = "dev.machoo.test.editor"
        let schema = try ExampleFocusPlugin.makeSchema()
        let store = try FilePluginStorage(pluginID: id, directory: dir)
        let peer = try FilePluginStorage(pluginID: id, directory: dir)
        let a = try SettingsForm(schema: schema, storage: store)
        let b = try SettingsForm(schema: schema, storage: peer)
        var changes = 0
        let token = a.onChange.connect { _ in changes += 1 }
        defer { token.disconnect() }
        try a.commit { state in

            state.enabled = false
            state.sessionLabel = "Session A"
            state.focusMinutes = 50

        }
        #expect(try store.verifyIntegrity().revision == 1)
        #expect(changes == 1)
        #expect(throws: SettingsFormError.self) { try b.commit { $0.sessionLabel = "Session B" } }
        #expect(b.values == FocusPreferences())
        #expect(try peer.verifyIntegrity().revision == 1)
        #expect(b.reloadFromStorage().isEmpty)
        #expect(b.values == a.values)
        try peer.set("preserve", forKey: "unrelated")
        try a.reset()
        #expect(changes == 2)
        #expect(try store.verifyIntegrity().revision == 3)
        #expect(try peer.readAllKeys() == ["unrelated"])
        #expect(try peer.readValue(forKey: "unrelated", as: String.self) == "preserve")
        let broken = Data("truncated".utf8)
        try broken.write(to: store.storeFileURL)
        let prior = b.values
        #expect(!b.reloadFromStorage().isEmpty)
        #expect(b.values == prior)
        #expect(throws: SettingsFormError.self) { try b.reset() }
        #expect(try Data(contentsOf: store.storeFileURL) == broken)

    }

    @Test("Compilable example plugin emits valid settingsForm AST, completes full action round-trip, and exports backupSchema")
    @MainActor
    func examplePluginRoundTripAndBackupSchema() async throws {

        let plugin  = try ExampleFocusPlugin()
        let context = MockHostContext(pluginID: plugin.manifest.id)
        try await plugin.activate(in: context)

        // Backup schema must expose every portable preference key in its exact category.
        let backup = plugin.backupSchema
        #expect(backup.boolKeys == ["enabled", "advancedEnabled"])
        #expect(backup.intKeys == ["focusMinutes"])
        #expect(backup.doubleKeys == ["dimOpacity"])
        #expect(backup.stringKeys == ["sessionLabel", "alertStyle", "density", "accentColor", "notes", "webhookEndpoint"])

        // Initial published surface must be a valid settingsForm AST with wire Codable round-trip.
        let initialSurface = try #require(context.mockCapabilities.publishedSurfaces.first { $0.kind == .settingsForm })
        try initialSurface.validate()
        let wireData    = try JSONEncoder().encode(initialSurface)
        let wireDecoded = try JSONDecoder().decode(SurfaceUpsertPayload.self, from: wireData)
        #expect(wireDecoded == initialSurface)

        var index = EmittedASTIndex(node: initialSurface.node)
        #expect(index.controlsByKey["enabled"]?.kind == "toggle")
        #expect(index.controlsByKey["sessionLabel"]?.kind == "textField")
        #expect(index.controlsByKey["alertStyle"]?.kind == "picker")
        #expect(index.controlsByKey["density"]?.kind == "segmented")
        #expect(index.controlsByKey["focusMinutes"]?.kind == "stepper")
        #expect(index.controlsByKey["dimOpacity"]?.kind == "slider")
        #expect(index.controlsByKey["accentColor"]?.kind == "colorPicker")
        #expect(index.controlsByKey["notes"]?.kind == "textArea")
        #expect(index.controlsByKey["advancedEnabled"]?.kind == "toggle")
        #expect(index.controlsByKey["webhookEndpoint"] == nil) // Hidden while advancedEnabled == false
        #expect(index.disclosureIDs.contains("section.advanced"))

        // Round-trip every control type through real emitted AST action IDs.
        let surfaceID = initialSurface.surfaceID

        func dispatchAndRefresh(key: String, value: String) async throws {

            let currentSurface = try #require(context.mockCapabilities.publishedSurfaces.last { $0.kind == .settingsForm })
            let currentIndex   = EmittedASTIndex(node: currentSurface.node)
            let action         = try currentIndex.makeAction(
                pluginID: plugin.manifest.id,
                surfaceID: surfaceID,
                forKey: key,
                value: value
            )
            try await plugin.handleAction(action, in: context)

        }

        try await dispatchAndRefresh(key: "sessionLabel", value: "  Sprint Planning  ")
        try await dispatchAndRefresh(key: "alertStyle", value: "subtle")
        try await dispatchAndRefresh(key: "density", value: "compact")
        // Host Stepper sends Double-formatted strings ("45.0") over the wire even for Int fields.
        try await dispatchAndRefresh(key: "focusMinutes", value: "45.0")
        try await dispatchAndRefresh(key: "dimOpacity", value: "0.75")
        try await dispatchAndRefresh(key: "accentColor", value: "#ff2d55")
        try await dispatchAndRefresh(key: "notes", value: "Line 1\nLine 2")
        try await dispatchAndRefresh(key: "advancedEnabled", value: "true")

        // Enabling advancedEnabled must expose webhookEndpoint in the newly published AST.
        let afterAdvanced = try #require(context.mockCapabilities.publishedSurfaces.last { $0.kind == .settingsForm })
        index = EmittedASTIndex(node: afterAdvanced.node)
        #expect(index.controlsByKey["webhookEndpoint"]?.kind == "textField")

        try await dispatchAndRefresh(key: "webhookEndpoint", value: "https://hooks.example.com/focus")

        let form = try #require(plugin.form)
        #expect(form.values.sessionLabel == "Sprint Planning")
        #expect(form.values.alertStyle == .subtle)
        #expect(form.values.density == .compact)
        #expect(form.values.focusMinutes == 45)
        #expect(form.values.dimOpacity == 0.75)
        #expect(form.values.accentColor == SettingsColor(red: 0xFF, green: 0x2D, blue: 0x55))
        #expect(form.values.notes == "Line 1\nLine 2")
        #expect(form.values.advancedEnabled == true)
        #expect(form.values.webhookEndpoint == "https://hooks.example.com/focus")

        // Verify persisted values in PluginStorage survive fresh hydration.
        let rehydrated = try SettingsForm(pluginID: plugin.manifest.id, schema: plugin.schema, storage: context.storage)
        #expect(rehydrated.values == form.values)
        #expect(rehydrated.loadIssues.isEmpty)

        // Section reset restores only timing fields while preserving general settings.
        let surfaceBeforeSectionReset = try #require(context.mockCapabilities.publishedSurfaces.last { $0.kind == .settingsForm })
        let timingResetAction = try EmittedASTIndex(node: surfaceBeforeSectionReset.node).makeButtonAction(
            pluginID: plugin.manifest.id,
            surfaceID: surfaceID,
            matchingScope: "section",
            sectionID: "timing"
        )
        try await plugin.handleAction(timingResetAction, in: context)
        #expect(form.values.focusMinutes == 25)
        #expect(form.values.dimOpacity == 0.35)
        #expect(form.values.accentColor == FocusPreferences().accentColor)
        #expect(form.values.sessionLabel == "Sprint Planning")

        // Full reset restores defaults and clears schema keys from PluginStorage.
        let surfaceBeforeFullReset = try #require(context.mockCapabilities.publishedSurfaces.last { $0.kind == .settingsForm })
        let fullResetAction = try EmittedASTIndex(node: surfaceBeforeFullReset.node).makeButtonAction(
            pluginID: plugin.manifest.id,
            surfaceID: surfaceID,
            matchingScope: "all"
        )
        try await plugin.handleAction(fullResetAction, in: context)
        #expect(form.values == FocusPreferences())
        #expect(context.storage.allKeys().isEmpty)

    }

    @Test("Conditional visibility omits hidden sections/fields and rejects actions targeting hidden controls")
    @MainActor
    func conditionalVisibilityAndHiddenActionRejection() throws {

        let schema  = try ExampleFocusPlugin.makeSchema()
        let storage = InMemoryPluginStorage(pluginID: "dev.machoo.test.visibility")
        let form    = try SettingsForm(pluginID: "dev.machoo.test.visibility", schema: schema, storage: storage)

        // Initially enabled == true, advancedEnabled == false -> webhookEndpoint is hidden.
        let initialNode = try form.renderNode()
        let initialIdx  = EmittedASTIndex(node: initialNode)
        #expect(initialIdx.controlsByKey["webhookEndpoint"] == nil)
        #expect(!schema.isFieldVisible("webhookEndpoint", in: form.values))

        // Flip enabled -> false via emitted toggle action.
        let toggleOff = try initialIdx.makeAction(
            pluginID: form.pluginID,
            surfaceID: schema.surfaceID,
            forKey: "enabled",
            value: "false"
        )
        let toggleResult = form.apply(toggleOff)
        guard case .applied(let toggleChange) = toggleResult else {

            Issue.record("Expected toggle to apply, got \(toggleResult)")
            return

        }
        #expect(toggleChange.didChange(\.enabled))
        #expect(form.values.enabled == false)

        // Emitted AST must omit all dependent fields and empty dependent sections.
        let hiddenNode = try form.renderNode()
        let hiddenIdx  = EmittedASTIndex(node: hiddenNode)
        #expect(hiddenIdx.controlsByKey.keys.sorted() == ["enabled"])
        #expect(!hiddenIdx.keyedIDs.contains("section.timing"))
        #expect(!hiddenIdx.keyedIDs.contains("section.advanced"))

        // Craft a current-revision action targeting a hidden field inside a visible section (`sessionLabel`)
        // and a hidden field inside a hidden section (`focusMinutes`).
        let currentRev      = form.revision
        let enabledActionID = try #require(hiddenIdx.controlsByKey["enabled"]?.actionID)
        let prefix          = enabledActionID.split(separator: ".").dropLast().joined(separator: ".") + "."
        // field 1 is sessionLabel, field 4 is focusMinutes in FocusPreferences schema declaration order.
        let hiddenFieldAction = PluginAction(
            pluginID: form.pluginID,
            actionID: "\(prefix)f1",
            activityID: schema.surfaceID,
            parameters: ["key": "sessionLabel", "value": "Sneaky", "surfaceID": schema.surfaceID]
        )
        let hiddenSectionFieldAction = PluginAction(
            pluginID: form.pluginID,
            actionID: "\(prefix)f4",
            activityID: schema.surfaceID,
            parameters: ["key": "focusMinutes", "value": "60", "surfaceID": schema.surfaceID]
        )
        let hiddenSectionResetAction = PluginAction(
            pluginID: form.pluginID,
            actionID: "\(prefix)reset.s1",
            activityID: schema.surfaceID,
            parameters: ["scope": "section", "sectionID": "timing", "surfaceID": schema.surfaceID]
        )

        #expect(form.apply(hiddenFieldAction) == .rejected(.hiddenField(key: "sessionLabel")))
        #expect(form.apply(hiddenSectionFieldAction) == .rejected(.hiddenField(key: "focusMinutes")))
        #expect(form.apply(hiddenSectionResetAction) == .rejected(.hiddenSection(id: "timing")))
        #expect(form.revision == currentRev)
        #expect(form.values.sessionLabel == "Deep Work")
        #expect(form.values.focusMinutes == 25)

    }

    @Test("Rejects malformed, duplicate, and stale actions without mutating committed state or storage")
    @MainActor
    func malformedDuplicateAndStaleActions() throws {

        let schema  = try ExampleFocusPlugin.makeSchema()
        let storage = ControlledPluginStorage(pluginID: "dev.machoo.test.guards")
        let form    = try SettingsForm(pluginID: "dev.machoo.test.guards", schema: schema, storage: storage)

        var emittedChanges = 0
        let sub = form.onChange.connect { _ in emittedChanges += 1 }
        defer { _ = sub }

        let r1Index = EmittedASTIndex(node: try form.renderNode())

        // Malformed values across control types.
        let badBool = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "enabled", value: "yes")
        let badInt  = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "focusMinutes", value: "25.4")
        let badStep = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "focusMinutes", value: "27")
        let badRange = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "focusMinutes", value: "500")
        let badDouble = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "dimOpacity", value: "NaN")
        let badEnum = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "alertStyle", value: "siren")
        let badColor = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "accentColor", value: "#FFF")
        let badText = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "sessionLabel", value: "   ")
        let crossFieldFail = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "dimOpacity", value: "0.10")
        let validFullAlert = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "alertStyle", value: "full")

        // Missing key / mismatched key / missing value.
        let enabledActionID = try #require(r1Index.controlsByKey["enabled"]?.actionID)
        let missingValue = PluginAction(
            pluginID: form.pluginID,
            actionID: enabledActionID,
            activityID: schema.surfaceID,
            parameters: ["key": "enabled", "surfaceID": schema.surfaceID]
        )
        let mismatchedKey = PluginAction(
            pluginID: form.pluginID,
            actionID: enabledActionID,
            activityID: schema.surfaceID,
            parameters: ["key": "focusMinutes", "value": "false", "surfaceID": schema.surfaceID]
        )
        let revPrefix = enabledActionID.split(separator: ".").dropLast().joined(separator: ".") + "."
        let unrenderedFieldReset = PluginAction(
            pluginID: form.pluginID,
            actionID: "\(revPrefix)reset.f0",
            activityID: schema.surfaceID,
            parameters: ["key": "enabled", "surfaceID": schema.surfaceID]
        )

        for action in [badBool, badInt, badDouble, missingValue, mismatchedKey, unrenderedFieldReset] {

            guard case .rejected(.malformedAction) = form.apply(action) else {

                Issue.record("Expected malformedAction for \(action)")
                return

            }

        }

        for action in [badStep, badRange, badEnum, badColor, badText] {

            guard case .rejected(.validationFailed) = form.apply(action) else {

                Issue.record("Expected validationFailed for \(action)")
                return

            }

        }

        // Unrelated action IDs are cleanly ignored so other plugin commands keep working.
        let unrelated = PluginAction(pluginID: form.pluginID, actionID: "timer.startPause")
        #expect(form.apply(unrelated) == .ignored)

        #expect(emittedChanges == 0)
        #expect(storage.recordedWrites().isEmpty)

        // Apply one valid action at r1 (advances revision 1 -> 2).
        let setAlertFull = form.apply(validFullAlert)
        guard case .applied = setAlertFull else {

            Issue.record("Expected validFullAlert to apply, got \(setAlertFull)")
            return

        }
        #expect(form.revision == 2)
        #expect(emittedChanges == 1)

        // Exact duplicate replay of validFullAlert must be rejected as duplicateAction.
        #expect(form.apply(validFullAlert) == .rejected(.duplicateAction(actionID: validFullAlert.actionID)))

        // Stale r1 action for a different control must be rejected as staleAction.
        let staleOpacity = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "dimOpacity", value: "0.50")
        #expect(form.apply(staleOpacity) == .rejected(.staleAction(expectedRevision: 2, receivedRevision: 1)))

        // Cross-field validation at r2: full alert + dimOpacity 0.10 must be rejected.
        let r2Index = EmittedASTIndex(node: try form.renderNode())
        let r2LowOpacity = try r2Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "dimOpacity", value: "0.10")
        guard case .rejected(.validationFailed(key: "dimOpacity", _)) = form.apply(r2LowOpacity) else {

            Issue.record("Expected cross-field validation failure for low opacity with full alert.")
            return

        }

        // Keep unused variable warning away by testing crossFieldFail was stale at r2.
        #expect(form.apply(crossFieldFail) == .rejected(.staleAction(expectedRevision: 2, receivedRevision: 1)))
        #expect(emittedChanges == 1)
        #expect(form.values.alertStyle == .full)
        #expect(form.values.dimOpacity == 0.35)

    }

    @Test("Changes become visible only after storage commit succeeds, and persistence failures leave state and storage rolled back")
    @MainActor
    func commitVisibilityAndPersistenceFailureRollback() throws {

        let schema  = try ExampleFocusPlugin.makeSchema()
        let storage = ControlledPluginStorage(pluginID: "dev.machoo.test.commit")
        let form    = try SettingsForm(pluginID: "dev.machoo.test.commit", schema: schema, storage: storage)

        var observedDuringWrite: Int?
        var changesReceived = 0
        let sub = form.onChange.connect { _ in changesReceived += 1 }
        defer { _ = sub }

        // While storage.setData is executing, form.values must STILL show the previous committed value.
        storage.setBeforeWriteHook { key, _ in
            if key == "focusMinutes" {

                MainActor.assumeIsolated {
                    observedDuringWrite = form.values.focusMinutes
                    #expect(changesReceived == 0)
                }

            }
        }

        let r1Index   = EmittedASTIndex(node: try form.renderNode())
        let setForty  = try r1Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "focusMinutes", value: "40")
        let applied   = form.apply(setForty)
        guard case .applied(let change) = applied else {

            Issue.record("Expected commit to succeed, got \(applied)")
            return

        }
        #expect(observedDuringWrite == 25)
        #expect(form.values.focusMinutes == 40)
        #expect(change.previous.focusMinutes == 25)
        #expect(change.current.focusMinutes == 40)
        #expect(changesReceived == 1)

        storage.setBeforeWriteHook(nil)

        // Single-field persistence failure: state, revision, and listeners stay untouched.
        storage.setFailingKeys(["sessionLabel"])
        let revBeforeFail = form.revision
        let r2Index       = EmittedASTIndex(node: try form.renderNode())
        let setLabel      = try r2Index.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: "sessionLabel", value: "Will Fail")
        guard case .rejected(.persistenceFailed(key: "sessionLabel", _)) = form.apply(setLabel) else {

            Issue.record("Expected persistenceFailed for failing storage key.")
            return

        }
        #expect(form.values.sessionLabel == "Deep Work")
        #expect(form.revision == revBeforeFail)
        #expect(changesReceived == 1)

        // Multi-key batch commit failure on 2nd write: 1st write must roll back cleanly.
        storage.setFailingKeys([])
        storage.setFailOnWriteNumber(2)
        #expect(throws: SettingsFormError.self) {
            try form.commit { draft in
                draft.sessionLabel = "Batched Label"
                draft.focusMinutes = 60
            }
        }
        #expect(form.values.sessionLabel == "Deep Work")
        #expect(form.values.focusMinutes == 40)
        #expect(try storage.value(forKey: "sessionLabel", as: String.self) == nil)
        #expect(try storage.value(forKey: "focusMinutes", as: Int.self) == 40)
        #expect(form.revision == revBeforeFail)
        #expect(changesReceived == 1)

        // Clear fault injection -> retry succeeds cleanly.
        storage.setFailOnWriteNumber(nil)
        let batchChange = try form.commit { draft in
            draft.sessionLabel = "Batched Label"
            draft.focusMinutes = 60
        }
        #expect(batchChange?.changedKeys == ["sessionLabel", "focusMinutes"])
        #expect(form.values.sessionLabel == "Batched Label")
        #expect(form.values.focusMinutes == 60)
        #expect(changesReceived == 2)

    }

    @Test("Enforces strict namespace isolation across sibling plugins, sibling forms, and unrelated plugin keys")
    @MainActor
    func namespaceIsolationAcrossPluginsAndForms() throws {

        let vault   = InMemoryStorageVault()
        let alphaDB = vault.storage(for: "dev.machoo.test.alpha")
        let betaDB  = vault.storage(for: "dev.machoo.test.beta")

        // Unrelated non-schema key owned by alpha must survive form reset.
        try alphaDB.set("keep-me", forKey: "internal.cacheVersion")

        let schemaA = try ExampleFocusPlugin.makeSchema()
        let schemaB = try ExampleFocusPlugin.makeSchema()

        let formA = try SettingsForm(pluginID: "dev.machoo.test.alpha", schema: schemaA, storage: alphaDB)
        let formB = try SettingsForm(pluginID: "dev.machoo.test.beta", schema: schemaB, storage: betaDB)

        // Mismatched pluginID vs storage.pluginID must fail at init.
        #expect(throws: SettingsFormError.pluginIDMismatch(expected: "dev.machoo.test.alpha", actual: "dev.machoo.test.beta")) {
            _ = try SettingsForm(pluginID: "dev.machoo.test.alpha", schema: schemaA, storage: betaDB)
        }

        // Sending beta's emitted action to alpha's form must be rejected.
        let betaIdx    = EmittedASTIndex(node: try formB.renderNode())
        let betaAction = try betaIdx.makeAction(
            pluginID: "dev.machoo.test.beta",
            surfaceID: schemaB.surfaceID,
            forKey: "focusMinutes",
            value: "50"
        )
        #expect(
            formA.apply(betaAction)
                == .rejected(.pluginMismatch(expected: "dev.machoo.test.alpha", actual: "dev.machoo.test.beta"))
        )

        // Mutating alpha does not leak into beta.
        let alphaIdx    = EmittedASTIndex(node: try formA.renderNode())
        let alphaAction = try alphaIdx.makeAction(
            pluginID: "dev.machoo.test.alpha",
            surfaceID: schemaA.surfaceID,
            forKey: "focusMinutes",
            value: "90"
        )
        guard case .applied = formA.apply(alphaAction) else {

            Issue.record("Expected alpha update to apply.")
            return

        }
        #expect(formA.values.focusMinutes == 90)
        #expect(formB.values.focusMinutes == 25)

        // Resetting alpha clears alpha's schema keys ONLY, preserving unrelated keys and beta's namespace.
        _ = try formB.commit { $0.focusMinutes = 40 }
        _ = try formA.reset(.all)
        #expect(formA.values.focusMinutes == 25)
        #expect(try alphaDB.value(forKey: "internal.cacheVersion", as: String.self) == "keep-me")
        #expect(try betaDB.value(forKey: "focusMinutes", as: Int.self) == 40)

    }

    @Test("Schema rejects duplicate keys/sections and invalid defaults; hydration recovers safely from corrupt storage")
    @MainActor
    func schemaValidationAndCorruptStorageRecovery() throws {

        struct Tiny: Sendable, Equatable {
            var a: Bool = true
            var b: Int  = 999
        }

        // Duplicate field key rejected.
        #expect(throws: SettingsFormError.duplicateFieldKey("dup")) {
            _ = try SettingsFormSchema<Tiny>(surfaceID: "s", title: "T", defaults: Tiny()) {
                SettingsSection(id: "sec1", title: "One") {
                    SettingsField.toggle(key: "dup", title: "A", binding: \.a)
                    SettingsField.toggle(key: "dup", title: "B", binding: \.a)
                }
            }
        }

        // Duplicate section ID rejected.
        #expect(throws: SettingsFormError.duplicateSectionID("same")) {
            _ = try SettingsFormSchema<Tiny>(surfaceID: "s", title: "T", defaults: Tiny()) {
                SettingsSection(id: "same", title: "One") {
                    SettingsField.toggle(key: "a", title: "A", binding: \.a)
                }
                SettingsSection(id: "same", title: "Two") {
                    SettingsField.stepper(key: "b", title: "B", binding: \.b, in: 0...1000, step: 1)
                }
            }
        }

        // Out-of-range default value rejected eagerly.
        #expect(throws: SettingsFormError.self) {
            _ = try SettingsFormSchema<Tiny>(surfaceID: "s", title: "T", defaults: Tiny(a: true, b: 999)) {
                SettingsSection(id: "sec1", title: "One") {
                    SettingsField.stepper(key: "b", title: "B", binding: \.b, in: 1...60, step: 1)
                }
            }
        }

        // Untrimmed storagePrefix rejected eagerly.
        #expect(throws: SettingsFormError.self) {
            _ = try SettingsFormSchema<Tiny>(surfaceID: "s", title: "T", storagePrefix: " bad. ", defaults: Tiny(a: true, b: 10)) {
                SettingsSection(id: "sec1", title: "One") {
                    SettingsField.toggle(key: "a", title: "A", binding: \.a)
                }
            }
        }

        // Corrupt JSON & out-of-range persisted values fall back to defaults with explicit loadIssues.
        let schema  = try ExampleFocusPlugin.makeSchema()
        let storage = InMemoryPluginStorage(pluginID: "dev.machoo.test.corrupt")
        try storage.setData(Data("{not-json".utf8), forKey: "sessionLabel")
        try storage.set(9_999, forKey: "focusMinutes")
        try storage.set("not-a-color", forKey: "accentColor")
        try storage.set("compact", forKey: "density")

        let form = try SettingsForm(pluginID: "dev.machoo.test.corrupt", schema: schema, storage: storage)
        #expect(form.values.sessionLabel == "Deep Work")
        #expect(form.values.focusMinutes == 25)
        #expect(form.values.accentColor == FocusPreferences().accentColor)
        #expect(form.values.density == .compact)
        #expect(form.loadIssues.count == 3)
        try form.makeSurfacePayload().validate()

    }

    @Test("Sibling forms inside one plugin isolate storage prefixes, surface IDs, and action routing")
    @MainActor
    func siblingFormsNamespaceIsolation() throws {

        struct ToggleState: Sendable, Equatable {
            var enabled: Bool = false
        }

        let sharedStorage = InMemoryPluginStorage(pluginID: "dev.machoo.test.multi")
        let generalSchema = try SettingsFormSchema<ToggleState>(
            surfaceID: "prefs.general",
            title: "General",
            storagePrefix: "general.",
            defaults: ToggleState()
        ) {
            SettingsSection(id: "s", title: "General") {
                SettingsField.toggle(key: "enabled", title: "Enable General", binding: \.enabled)
            }
        }
        let syncSchema = try SettingsFormSchema<ToggleState>(
            surfaceID: "prefs.sync",
            title: "Sync",
            storagePrefix: "sync.",
            defaults: ToggleState()
        ) {
            SettingsSection(id: "s", title: "Sync") {
                SettingsField.toggle(key: "enabled", title: "Enable Sync", binding: \.enabled)
            }
        }

        #expect(generalSchema.backupSchema.boolKeys == ["general.enabled"])
        #expect(syncSchema.backupSchema.boolKeys == ["sync.enabled"])

        let generalForm = try SettingsForm(schema: generalSchema, storage: sharedStorage)
        let syncForm    = try SettingsForm(schema: syncSchema, storage: sharedStorage)

        let generalAction = try EmittedASTIndex(node: try generalForm.renderNode()).makeAction(
            pluginID: sharedStorage.pluginID,
            surfaceID: generalSchema.surfaceID,
            forKey: "enabled",
            value: "true"
        )

        // Sibling form ignores unrelated surface actions cleanly so routers can chain forms.
        #expect(syncForm.apply(generalAction) == .ignored)

        // Tampered surfaceID paired with generalForm's actionID must reject with surfaceMismatch.
        let spoofedForGeneral = PluginAction(
            pluginID: sharedStorage.pluginID,
            actionID: generalAction.actionID,
            activityID: syncSchema.surfaceID,
            parameters: ["key": "enabled", "value": "true", "surfaceID": syncSchema.surfaceID]
        )
        #expect(
            generalForm.apply(spoofedForGeneral)
                == .rejected(.surfaceMismatch(expected: generalSchema.surfaceID, actual: syncSchema.surfaceID))
        )

        // Cross-surface tampered form action addressed explicitly to syncSchema must reject as malformed.
        guard case .rejected(.malformedAction) = syncForm.apply(spoofedForGeneral) else {

            Issue.record("Expected syncForm to reject tampered mhsf action targeting its surfaceID.")
            return

        }

        // Legitimate mutation and reset on generalForm never affect syncForm's prefixed key.
        guard case .applied = generalForm.apply(generalAction) else {

            Issue.record("Expected generalAction to commit.")
            return

        }
        _ = try syncForm.commit { $0.enabled = true }
        #expect(try sharedStorage.value(forKey: "general.enabled", as: Bool.self) == true)
        #expect(try sharedStorage.value(forKey: "sync.enabled", as: Bool.self) == true)

        _ = try generalForm.reset(.all)
        #expect(generalForm.values.enabled == false)
        #expect(syncForm.values.enabled == true)
        #expect(try sharedStorage.value(forKey: "general.enabled", as: Bool.self) == nil)
        #expect(try sharedStorage.value(forKey: "sync.enabled", as: Bool.self) == true)

    }

    @Test("Typed per-field observations, wire codec round-trip, and external reloadFromStorage invalidation")
    @MainActor
    func typedObservationsWireRoundTripAndReload() throws {

        let schema  = try ExampleFocusPlugin.makeSchema()
        let storage = InMemoryPluginStorage(pluginID: "dev.machoo.test.observe")
        let form    = try SettingsForm(schema: schema, storage: storage)

        var minuteTransitions: [(Int, Int)] = []
        let minuteSub = form.onChange(of: \.focusMinutes) { old, new in
            minuteTransitions.append((old, new))
        }
        defer { _ = minuteSub }

        // Wire NDJSON round-trip for emitted SurfaceUpsertPayload and returning PluginActionPayload.
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let upsertWire  = MacHooWireMessage(payload: .surfaceUpsert(try form.makeSurfacePayload()))
        let decodedUpsert = try decoder.decode(MacHooWireMessage.self, from: try encoder.encode(upsertWire))
        guard case .surfaceUpsert(let decodedSurface) = decodedUpsert.payload else {

            Issue.record("Expected surfaceUpsert after wire round-trip.")
            return

        }
        let wireIndex = EmittedASTIndex(node: decodedSurface.node)
        let labelAction = try wireIndex.makeAction(
            pluginID: form.pluginID,
            surfaceID: schema.surfaceID,
            forKey: "sessionLabel",
            value: "Writing Docs"
        )
        let actionWire = MacHooWireMessage(payload: .pluginAction(PluginActionPayload(action: labelAction)))
        let decodedActionMsg = try decoder.decode(MacHooWireMessage.self, from: try encoder.encode(actionWire))
        guard case .pluginAction(let decodedActionPayload) = decodedActionMsg.payload else {

            Issue.record("Expected pluginAction after wire round-trip.")
            return

        }

        guard case .applied = form.apply(decodedActionPayload.makeAction()) else {

            Issue.record("Expected wire-decoded action to apply.")
            return

        }
        // Changing sessionLabel must NOT trigger focusMinutes observer.
        #expect(minuteTransitions.isEmpty)

        // Updating focusMinutes triggers typed observer with exact (old, new) values.
        let r2Index = EmittedASTIndex(node: try form.renderNode())
        let setMinutes = try r2Index.makeAction(
            pluginID: form.pluginID,
            surfaceID: schema.surfaceID,
            forKey: "focusMinutes",
            value: "55"
        )
        guard case .applied = form.apply(setMinutes) else {

            Issue.record("Expected focusMinutes update to apply.")
            return

        }
        #expect(minuteTransitions.count == 1)
        #expect(minuteTransitions[0].0 == 25 && minuteTransitions[0].1 == 55)

        // Capture r3 action before an external storage reload bumps revision to r4.
        let preReloadIndex = EmittedASTIndex(node: try form.renderNode())
        let staleAfterReload = try preReloadIndex.makeAction(
            pluginID: form.pluginID,
            surfaceID: schema.surfaceID,
            forKey: "focusMinutes",
            value: "60"
        )

        try storage.set(80, forKey: "focusMinutes")
        let issues = form.reloadFromStorage()
        #expect(issues.isEmpty)
        #expect(form.values.focusMinutes == 80)
        #expect(minuteTransitions.count == 2)
        #expect(minuteTransitions[1].0 == 55 && minuteTransitions[1].1 == 80)
        #expect(form.apply(staleAfterReload) == .rejected(.staleAction(expectedRevision: 4, receivedRevision: 3)))

    }

    @Test("Covers numeric slider/stepper variants, alpha color policy, explicit picker subset, and backup exclusions")
    @MainActor
    func numericColorSubsetAndBackupExclusions() throws {

        enum Channel: String, Hashable, Sendable {
            case stable
            case beta
            case nightly
        }

        struct MediaControls: Sendable, Equatable {
            var gain: Double             = 0.0
            var speed: Double            = 1.0
            var volumePercent: Int       = 50
            var retryLimit: Int          = 1
            var channel: Channel         = .stable
            var overlayTint: SettingsColor = SettingsColor(red: 0x10, green: 0x20, blue: 0x30, alpha: 0xCC)
            var opaqueAccent: SettingsColor = SettingsColor(red: 0xAA, green: 0xBB, blue: 0xCC)
            var ephemeralNote: String    = ""
        }

        let schema = try SettingsFormSchema<MediaControls>(
            surfaceID: "media.controls",
            title: "Media Controls",
            defaults: MediaControls()
        ) {
            SettingsSection(id: "audio", title: "Audio & Channels") {
                SettingsField.slider(
                    key: "gain",
                    title: "Gain",
                    binding: \.gain,
                    in: -12.0...12.0
                )
                SettingsField.stepper(
                    key: "speed",
                    title: "Playback Speed",
                    binding: \.speed,
                    in: 0.5...2.0,
                    step: 0.25,
                    unit: "x"
                )
                SettingsField.slider(
                    key: "volumePercent",
                    title: "Volume",
                    binding: \.volumePercent,
                    in: 0...100,
                    step: 10
                )
                SettingsField.stepper(
                    key: "retryLimit",
                    title: "Retry Limit",
                    binding: \.retryLimit,
                    in: 1...100,
                    step: 5
                )
                SettingsField.picker(
                    key: "channel",
                    title: "Release Channel",
                    binding: \.channel,
                    choices: [
                        SettingsPickerChoice(.stable, label: "Stable"),
                        SettingsPickerChoice(.beta, label: "Beta")
                    ]
                )
                SettingsField.color(
                    key: "overlayTint",
                    title: "Overlay Tint",
                    binding: \.overlayTint,
                    allowsAlpha: true
                )
                SettingsField.color(
                    key: "opaqueAccent",
                    title: "Accent",
                    binding: \.opaqueAccent,
                    allowsAlpha: false
                )
                SettingsField.text(
                    key: "ephemeralNote",
                    title: "Temporary Note",
                    binding: \.ephemeralNote,
                    includeInBackup: false
                )
            }
        }

        // Ephemeral field must be omitted from backupSchema while other fields export cleanly.
        #expect(!schema.backupSchema.allKeys.contains("ephemeralNote"))
        #expect(schema.backupSchema.doubleKeys == ["gain", "speed"])
        #expect(schema.backupSchema.intKeys == ["volumePercent", "retryLimit"])
        #expect(schema.backupSchema.stringKeys == ["channel", "overlayTint", "opaqueAccent"])

        let storage = InMemoryPluginStorage(pluginID: "dev.machoo.test.variants")
        let form    = try SettingsForm(schema: schema, storage: storage)

        func applyKey(_ key: String, _ value: String) throws -> SettingsFormActionResult<MediaControls> {

            let idx    = EmittedASTIndex(node: try form.renderNode())
            let action = try idx.makeAction(pluginID: form.pluginID, surfaceID: schema.surfaceID, forKey: key, value: value)
            return form.apply(action)

        }

        // Continuous negative Double slider accepts arbitrary finite values inside range and rejects hex floats.
        guard case .applied = try applyKey("gain", "-3.75") else { Issue.record("Expected continuous gain commit."); return }
        #expect(form.values.gain == -3.75)
        guard case .rejected(.malformedAction) = try applyKey("gain", "0x1p2") else {
            Issue.record("Expected hex float rejection.")
            return
        }

        // Double stepper validates step increments and rejects off-step floats.
        guard case .applied = try applyKey("speed", "1.75") else { Issue.record("Expected valid double stepper."); return }
        guard case .rejected(.validationFailed(key: "speed", _)) = try applyKey("speed", "1.33") else {
            Issue.record("Expected off-step double stepper rejection.")
            return
        }

        // Int slider with step 10 and Int stepper allowing non-multiple upperBound (100 in 1...100 step 5).
        guard case .applied = try applyKey("volumePercent", "80.0") else { Issue.record("Expected int slider commit."); return }
        guard case .applied = try applyKey("retryLimit", "100") else { Issue.record("Expected upperBound clamp commit."); return }
        guard case .rejected(.validationFailed(key: "retryLimit", _)) = try applyKey("retryLimit", "3") else {
            Issue.record("Expected off-step int stepper rejection.")
            return
        }

        // Explicit choice subset rejects unlisted enum cases (`nightly`).
        guard case .rejected(.validationFailed(key: "channel", _)) = try applyKey("channel", "nightly") else {
            Issue.record("Expected unlisted enum choice rejection.")
            return
        }
        guard case .applied = try applyKey("channel", "beta") else { Issue.record("Expected beta choice commit."); return }

        // Alpha color allowed where opted in, rejected where opaque-only.
        guard case .applied = try applyKey("overlayTint", "#11223380") else {
            Issue.record("Expected RGBA color commit when allowsAlpha == true.")
            return
        }
        #expect(form.values.overlayTint.hexString == "#11223380")
        guard case .rejected(.validationFailed(key: "opaqueAccent", _)) = try applyKey("opaqueAccent", "#11223380") else {
            Issue.record("Expected RGBA rejection when allowsAlpha == false.")
            return
        }

        // Programmatic single-field reset restores only that key.
        let singleReset = try form.reset(.field(key: "gain"))
        #expect(singleReset?.changedKeys == ["gain"])
        #expect(form.values.gain == 0.0)
        #expect(form.values.speed == 1.75)

    }

    @Test("Mid-reset persistence failure rolls back prior key deletions and keeps retryable action valid after recovery")
    @MainActor
    func resetRollbackAndRecoveryAfterPersistenceFailure() throws {

        let schema  = try ExampleFocusPlugin.makeSchema()
        let storage = ControlledPluginStorage(pluginID: "dev.machoo.test.reset-rollback")
        let form    = try SettingsForm(schema: schema, storage: storage)

        _ = try form.commit { draft in
            draft.sessionLabel = "Custom"
            draft.focusMinutes = 50
        }

        var stateSeenDuringResetWrite: String?
        storage.setBeforeWriteHook { key, data in
            if key == "sessionLabel" && data == nil {

                MainActor.assumeIsolated {
                    stateSeenDuringResetWrite = form.values.sessionLabel
                }

            }
        }
        // Fail on the 2nd delete during reset all -> 1st deleted key must be restored!
        storage.setFailOnWriteNumber(2)

        let resetAction = try EmittedASTIndex(node: try form.renderNode()).makeButtonAction(
            pluginID: form.pluginID,
            surfaceID: schema.surfaceID,
            matchingScope: "all"
        )
        let revBefore = form.revision

        guard case .rejected(.persistenceFailed) = form.apply(resetAction) else {

            Issue.record("Expected persistenceFailed during mid-reset failure.")
            return

        }
        #expect(stateSeenDuringResetWrite == "Custom")
        #expect(form.values.sessionLabel == "Custom")
        #expect(form.values.focusMinutes == 50)
        #expect(form.revision == revBefore)
        #expect(try storage.value(forKey: "sessionLabel", as: String.self) == "Custom")
        #expect(try storage.value(forKey: "focusMinutes", as: Int.self) == 50)

        // Once storage recovers, retrying the SAME resetAction must succeed (not poisoned as duplicate).
        storage.setBeforeWriteHook(nil)
        storage.setFailOnWriteNumber(nil)
        guard case .reset(let resetChange) = form.apply(resetAction) else {

            Issue.record("Expected retried resetAction to succeed after storage recovery.")
            return

        }
        #expect(Set(resetChange.changedKeys) == ["sessionLabel", "focusMinutes"])
        #expect(form.values == FocusPreferences())
        #expect(storage.allKeys().isEmpty)

        // Now replaying that succeeded resetAction is rejected as duplicateAction.
        #expect(form.apply(resetAction) == .rejected(.duplicateAction(actionID: resetAction.actionID)))

    }

    @Test("Enforces wire AST node limits and bounded action fingerprint history across > 64 updates")
    @MainActor
    func astNodeCeilingAndBoundedFingerprintHistory() throws {

        struct ToggleBox: Sendable, Equatable {
            var flag: Bool = false
        }

        // Building a form with > 64 keyed toggles exceeds MacHooUIValidationLimits.maxNodes (128)
        // and must fail closed with SettingsFormError.astValidationFailed instead of shipping invalid AST.
        let oversizedSchema = try SettingsFormSchema<ToggleBox>(
            surfaceID: "oversized",
            title: "Too Many Controls",
            defaults: ToggleBox()
        ) {
            SettingsSection(id: "bulk", title: "Bulk") {
                for index in 0..<70 {
                    SettingsField.toggle(key: "k\(index)", title: "Toggle \(index)", binding: \.flag)
                }
            }
        }
        let oversizedStorage = InMemoryPluginStorage(pluginID: "dev.machoo.test.oversized")
        #expect(throws: SettingsFormError.self) {
            _ = try SettingsForm(schema: oversizedSchema, storage: oversizedStorage)
        }

        // Sequential commits past the 64-entry fingerprint window still reject ancient actions as stale.
        let tinySchema = try SettingsFormSchema<ToggleBox>(
            surfaceID: "tiny",
            title: "Tiny",
            defaults: ToggleBox()
        ) {
            SettingsSection(id: "main", title: "Main") {
                SettingsField.toggle(key: "flag", title: "Flag", binding: \.flag)
            }
        }
        let tinyForm = try SettingsForm(schema: tinySchema, storage: InMemoryPluginStorage(pluginID: "dev.machoo.test.tiny"))
        let firstAction = try EmittedASTIndex(node: try tinyForm.renderNode()).makeAction(
            pluginID: tinyForm.pluginID,
            surfaceID: tinySchema.surfaceID,
            forKey: "flag",
            value: "true"
        )

        var nextBool = true
        for _ in 0..<70 {

            let action = try EmittedASTIndex(node: try tinyForm.renderNode()).makeAction(
                pluginID: tinyForm.pluginID,
                surfaceID: tinySchema.surfaceID,
                forKey: "flag",
                value: nextBool ? "true" : "false"
            )
            guard case .applied = tinyForm.apply(action) else {

                Issue.record("Expected sequential toggle to apply.")
                return

            }
            nextBool.toggle()

        }
        #expect(tinyForm.revision == 71)
        #expect(tinyForm.apply(firstAction) == .rejected(.staleAction(expectedRevision: 71, receivedRevision: 1)))

    }

    @Test("Stale no-op reset and commit detect peer edits and corrupted storage even when baseline and defaults are empty")
    @MainActor
    func staleNoOpResetAndCommitDetectPeerEditsAndCorruption() throws {

        let dir = FileManager.default.temporaryDirectory.appending(path: "machoo-noop-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let pluginID = "dev.machoo.test.noop-stale"
        let schema   = try ExampleFocusPlugin.makeSchema()

        // Case A: Both editors start on empty storage (defaults, empty baseline).
        // Peer A writes a value; stale Peer B attempts no-op reset/commit/actions.
        let peerDir = dir.appending(path: "peer-stale", directoryHint: .isDirectory)
        let storeA  = try FilePluginStorage(pluginID: pluginID, directory: peerDir)
        let storeB  = try FilePluginStorage(pluginID: pluginID, directory: peerDir)
        let formA   = try SettingsForm(schema: schema, storage: storeA)
        let formB   = try SettingsForm(schema: schema, storage: storeB)

        let bIndex      = EmittedASTIndex(node: try formB.renderNode())
        let bResetAll   = try bIndex.makeButtonAction(pluginID: pluginID, surfaceID: schema.surfaceID, matchingScope: "all")
        let bNoOpToggle = try bIndex.makeAction(pluginID: pluginID, surfaceID: schema.surfaceID, forKey: "enabled", value: "true")

        _ = try formA.commit { $0.sessionLabel = "Committed By Peer A" }
        #expect(try storeA.verifyIntegrity().revision == 1)

        // Stale formB still has defaults and empty baseline; no-op reset/commit MUST fail instead of returning nil.
        #expect(throws: SettingsFormError.self) { _ = try formB.reset(.all) }
        #expect(throws: SettingsFormError.self) { _ = try formB.commit(formB.values) }
        guard case .rejected(.persistenceFailed) = formB.apply(bResetAll) else {

            Issue.record("Expected stale no-op reset action to reject with persistenceFailed.")
            return

        }
        guard case .rejected(.persistenceFailed) = formB.apply(bNoOpToggle) else {

            Issue.record("Expected stale no-op field action to reject with persistenceFailed.")
            return

        }
        #expect(try storeA.readValue(forKey: "sessionLabel", as: String.self) == "Committed By Peer A")

        // Case B: Editor starts on empty storage, then storage.json is corrupted on disk.
        let corruptDir   = dir.appending(path: "corrupt-empty", directoryHint: .isDirectory)
        let corruptStore = try FilePluginStorage(pluginID: pluginID, directory: corruptDir)
        let formC        = try SettingsForm(schema: schema, storage: corruptStore)
        let cIndex       = EmittedASTIndex(node: try formC.renderNode())
        let cResetAll    = try cIndex.makeButtonAction(pluginID: pluginID, surfaceID: schema.surfaceID, matchingScope: "all")
        let cNoOpToggle  = try cIndex.makeAction(pluginID: pluginID, surfaceID: schema.surfaceID, forKey: "enabled", value: "true")

        let corruptBytes = Data("{corrupted-json".utf8)
        try corruptBytes.write(to: corruptStore.storeFileURL)

        #expect(throws: SettingsFormError.self) { _ = try formC.reset(.all) }
        #expect(throws: SettingsFormError.self) { _ = try formC.commit(formC.values) }
        guard case .rejected(.persistenceFailed) = formC.apply(cResetAll) else {

            Issue.record("Expected no-op reset action on corrupted storage to reject with persistenceFailed.")
            return

        }
        guard case .rejected(.persistenceFailed) = formC.apply(cNoOpToggle) else {

            Issue.record("Expected no-op field action on corrupted storage to reject with persistenceFailed.")
            return

        }
        #expect(try Data(contentsOf: corruptStore.storeFileURL) == corruptBytes)

        // Case C: Healthy empty store remains unwritten on no-op reset/commit.
        let cleanDir   = dir.appending(path: "clean-empty", directoryHint: .isDirectory)
        let cleanStore = try FilePluginStorage(pluginID: pluginID, directory: cleanDir)
        let formD      = try SettingsForm(schema: schema, storage: cleanStore)
        #expect(try formD.reset(.all) == nil)
        #expect(try formD.commit(formD.values) == nil)
        #expect(formD.revision == 1)
        #expect(FileManager.default.fileExists(atPath: cleanStore.storeFileURL.path) == false)

    }

    @Test("Conditional visibility exceeding 128 AST nodes is rejected before mutating state or persisting to storage")
    @MainActor
    func conditionalVisibilityExceedingASTLimitRejectedBeforeMutationOrWrite() throws {

        struct ConditionalGiant: Sendable, Equatable {

            var gateA: Bool = true
            var gateB: Bool = false
            var dummy: Bool = false

        }

        let schema = try SettingsFormSchema<ConditionalGiant>(
            surfaceID: "conditional.giant",
            title: "Conditional Giant",
            defaults: ConditionalGiant()
        ) {
            SettingsSection(id: "controls", title: "Controls") {
                SettingsField.toggle(key: "gateA", title: "Gate A", binding: \.gateA)
                SettingsField.toggle(key: "gateB", title: "Gate B", binding: \.gateB)
            }
            SettingsSection(id: "huge", title: "Oversized Hidden Section") {
                for index in 0..<70 {
                    SettingsField.toggle(key: "f\(index)", title: "Item \(index)", binding: \.dummy)
                }
            }
            .visibleWhen { $0.gateA && $0.gateB }
        }

        let dir = FileManager.default.temporaryDirectory.appending(path: "machoo-ast-guard-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let store = try FilePluginStorage(pluginID: "dev.machoo.test.ast-guard", directory: dir)
        let form  = try SettingsForm(schema: schema, storage: store)

        var emittedChanges = 0
        let sub = form.onChange.connect { _ in emittedChanges += 1 }
        defer { sub.disconnect() }

        // User action enabling gateB would reveal 70 keyed toggles (> 128 AST nodes).
        let idx = EmittedASTIndex(node: try form.renderNode())
        let enableGateB = try idx.makeAction(
            pluginID: form.pluginID,
            surfaceID: schema.surfaceID,
            forKey: "gateB",
            value: "true"
        )
        guard case .rejected(.validationFailed) = form.apply(enableGateB) else {

            Issue.record("Expected apply() to reject transition producing > 128 AST nodes.")
            return

        }
        #expect(form.values.gateB == false)
        #expect(form.revision == 1)
        #expect(emittedChanges == 0)
        #expect(try store.readAllKeys().isEmpty)

        // Programmatic commit revealing > 128 AST nodes must fail closed before writing storage.
        #expect(throws: SettingsFormError.self) {
            _ = try form.commit { $0.gateB = true }
        }
        #expect(form.values.gateB == false)
        #expect(form.revision == 1)
        #expect(try store.readAllKeys().isEmpty)

        // Scoped reset that re-enables gateA while gateB is true must also fail closed before writing.
        _ = try form.commit { state in
            state.gateA = false
            state.gateB = true
        }
        #expect(form.values.gateA == false && form.values.gateB == true)
        #expect(throws: SettingsFormError.self) {
            _ = try form.reset(.field(key: "gateA"))
        }
        #expect(form.values.gateA == false && form.values.gateB == true)
        #expect(try store.readValue(forKey: "gateA", as: Bool.self) == false)

        // Subsequent relaunch must hydrate cleanly without lockout.
        let relaunched = try SettingsForm(schema: schema, storage: store)
        #expect(relaunched.values.gateA == false && relaunched.values.gateB == true)
        try relaunched.makeSurfacePayload().validate()

        // External storage tampering that produces > 128 AST nodes must not break reloadFromStorage or future launch.
        try store.set(true, forKey: "gateA")
        let reloadIssues = relaunched.reloadFromStorage()
        #expect(!reloadIssues.isEmpty)
        #expect(relaunched.values.gateA == false)
        try relaunched.makeSurfacePayload().validate()

        let recoveredOnLaunch = try SettingsForm(schema: schema, storage: store)
        #expect(recoveredOnLaunch.values == ConditionalGiant())
        #expect(!recoveredOnLaunch.loadIssues.isEmpty)
        try recoveredOnLaunch.makeSurfacePayload().validate()

    }

    @Test("Allows continuous slider and color ticks plus rapid multi-field controls while retaining real stale-action rejection")
    @MainActor
    func continuousDragTicksAndRapidMultiFieldControls() throws {

        // Part 1: Slider and ColorPicker consecutive ticks with same actionID on ExampleFocusPlugin (with validateState).
        let focusSchema  = try ExampleFocusPlugin.makeSchema()
        let focusStorage = InMemoryPluginStorage(pluginID: "dev.machoo.test.continuous")
        let focusForm    = try SettingsForm(schema: focusSchema, storage: focusStorage)

        let r1Focus = EmittedASTIndex(node: try focusForm.renderNode())
        for tick in ["0.40", "0.55", "0.40", "0.80"] {

            let action = try r1Focus.makeAction(
                pluginID: focusForm.pluginID,
                surfaceID: focusSchema.surfaceID,
                forKey: "dimOpacity",
                value: tick
            )
            guard case .applied = focusForm.apply(action) else {

                Issue.record("Expected continuous slider tick '\(tick)' to apply.")
                return

            }

        }
        #expect(focusForm.values.dimOpacity == 0.80)
        #expect(try focusStorage.value(forKey: "dimOpacity", as: Double.self) == 0.80)

        // Exact duplicate replay of the latest tick is still rejected as duplicateAction.
        let duplicateLastTick = try r1Focus.makeAction(
            pluginID: focusForm.pluginID,
            surfaceID: focusSchema.surfaceID,
            forKey: "dimOpacity",
            value: "0.80"
        )
        #expect(focusForm.apply(duplicateLastTick) == .rejected(.duplicateAction(actionID: duplicateLastTick.actionID)))

        // ColorPicker consecutive ticks with same actionID also apply cleanly, including dragging back.
        let colorIdx = EmittedASTIndex(node: try focusForm.renderNode())
        for hex in ["#112233", "#445566", "#112233", "#FF2D55"] {

            let action = try colorIdx.makeAction(
                pluginID: focusForm.pluginID,
                surfaceID: focusSchema.surfaceID,
                forKey: "accentColor",
                value: hex
            )
            guard case .applied = focusForm.apply(action) else {

                Issue.record("Expected continuous color tick '\(hex)' to apply.")
                return

            }

        }
        #expect(focusForm.values.accentColor.hexString == "#FF2D55")

        // Previous slider actionID from before switching to accentColor is now genuinely stale.
        let staleOldSlider = try r1Focus.makeAction(
            pluginID: focusForm.pluginID,
            surfaceID: focusSchema.surfaceID,
            forKey: "dimOpacity",
            value: "0.65"
        )
        guard case .rejected(.staleAction) = focusForm.apply(staleOldSlider) else {

            Issue.record("Expected old slider actionID after switching controls to be rejected as staleAction.")
            return

        }

        // Part 2: Rapid multi-field controls from one rendered snapshot on an independent schema (no cross-field validateState).
        struct IndependentSettings: Sendable, Equatable {

            var enabled: Bool        = true
            var title: String        = "Default"
            var minutes: Int         = 20
            var opacity: Double      = 0.5
            var tint: SettingsColor  = SettingsColor(red: 0x0A, green: 0x84, blue: 0xFF)
            var extraNote: String    = ""

        }

        let independentSchema = try SettingsFormSchema<IndependentSettings>(
            surfaceID: "independent.prefs",
            title: "Independent Prefs",
            defaults: IndependentSettings()
        ) {
            SettingsSection(id: "main", title: "Main") {
                SettingsField.toggle(key: "enabled", title: "Enabled", binding: \.enabled)
                SettingsField.text(key: "title", title: "Title", binding: \.title)
                SettingsField.stepper(key: "minutes", title: "Minutes", binding: \.minutes, in: 5...120, step: 5)
                SettingsField.slider(key: "opacity", title: "Opacity", binding: \.opacity, in: 0.0...1.0, step: 0.05)
                SettingsField.color(key: "tint", title: "Tint", binding: \.tint)
                SettingsField.text(key: "extraNote", title: "Extra", binding: \.extraNote)
                    .visibleWhen(\.enabled)
            }
        }

        let indStorage = InMemoryPluginStorage(pluginID: "dev.machoo.test.rapid")
        let indForm    = try SettingsForm(schema: independentSchema, storage: indStorage)
        let r1Ind      = EmittedASTIndex(node: try indForm.renderNode())

        // Rapidly apply distinct controls all emitted from the same r1 snapshot without re-rendering.
        let setTitle   = try r1Ind.makeAction(pluginID: indForm.pluginID, surfaceID: independentSchema.surfaceID, forKey: "title", value: "Updated")
        let setMinutes = try r1Ind.makeAction(pluginID: indForm.pluginID, surfaceID: independentSchema.surfaceID, forKey: "minutes", value: "45")
        let setOp1     = try r1Ind.makeAction(pluginID: indForm.pluginID, surfaceID: independentSchema.surfaceID, forKey: "opacity", value: "0.70")
        let setOp2     = try r1Ind.makeAction(pluginID: indForm.pluginID, surfaceID: independentSchema.surfaceID, forKey: "opacity", value: "0.85")
        let setTint1   = try r1Ind.makeAction(pluginID: indForm.pluginID, surfaceID: independentSchema.surfaceID, forKey: "tint", value: "#22AA44")
        let setTint2   = try r1Ind.makeAction(pluginID: indForm.pluginID, surfaceID: independentSchema.surfaceID, forKey: "tint", value: "#33BB55")

        for action in [setTitle, setMinutes, setOp1, setOp2, setTint1, setTint2] {

            guard case .applied = indForm.apply(action) else {

                Issue.record("Expected rapid multi-field action \(action.parameters) to apply.")
                return

            }

        }
        #expect(indForm.values.title == "Updated")
        #expect(indForm.values.minutes == 45)
        #expect(abs(indForm.values.opacity - 0.85) < 1e-9)
        #expect(indForm.values.tint.hexString == "#33BB55")

        // Real stale-action rejection retained: superseded discrete field, prior continuous field, visibility change, reset.
        let staleTitle = try r1Ind.makeAction(pluginID: indForm.pluginID, surfaceID: independentSchema.surfaceID, forKey: "title", value: "Older")
        guard case .rejected(.staleAction) = indForm.apply(staleTitle) else {

            Issue.record("Expected superseded r1 title action to reject as staleAction.")
            return

        }
        let staleOpacity = try r1Ind.makeAction(pluginID: indForm.pluginID, surfaceID: independentSchema.surfaceID, forKey: "opacity", value: "0.25")
        guard case .rejected(.staleAction) = indForm.apply(staleOpacity) else {

            Issue.record("Expected closed r1 opacity drag action to reject as staleAction.")
            return

        }

        // Visibility change invalidates previously captured actions globally.
        let disableAction = try r1Ind.makeAction(pluginID: indForm.pluginID, surfaceID: independentSchema.surfaceID, forKey: "enabled", value: "false")
        guard case .applied = indForm.apply(disableAction) else {

            Issue.record("Expected r1 enabled toggle to apply.")
            return

        }
        let staleAfterVisibility = try r1Ind.makeAction(pluginID: indForm.pluginID, surfaceID: independentSchema.surfaceID, forKey: "tint", value: "#998877")
        guard case .rejected(.staleAction) = indForm.apply(staleAfterVisibility) else {

            Issue.record("Expected pre-visibility-change action to reject as staleAction.")
            return

        }

    }

    @Test("Form commit near maxTotalPayloadBytes succeeds deterministically when one field grows while another shrinks")
    @MainActor
    func formCommitNearTotalPayloadLimitOrdersShrinkBeforeGrowth() throws {

        struct TwoBuffers: Sendable, Equatable {

            var first: String  = "a"
            var second: String = "b"

        }

        let schema = try SettingsFormSchema<TwoBuffers>(
            surfaceID: "buffers.swap",
            title: "Buffers",
            defaults: TwoBuffers()
        ) {
            SettingsSection(id: "s", title: "Buffers") {
                SettingsField.text(key: "first", title: "First", binding: \.first)
                SettingsField.text(key: "second", title: "Second", binding: \.second)
            }
        }

        let dir = FileManager.default.temporaryDirectory.appending(path: "machoo-form-swap-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }

        let limits = FilePluginStorageLimits(
            maxKeyBytes: 32,
            maxValueBytes: 96,
            maxKeyCount: 4,
            maxTotalPayloadBytes: 112,
            maxFileBytes: 1_024
        )
        let store = try FilePluginStorage(pluginID: "dev.machoo.test.swap", directory: dir, limits: limits)
        let form  = try SettingsForm(schema: schema, storage: store)

        let bigA  = String(repeating: "A", count: 80)
        let bigB  = String(repeating: "B", count: 80)
        let tiny  = "x"

        // Seed: first is tiny, second is big (total payload = (5+3) + (6+82) = 96 <= 112).
        _ = try form.commit { draft in
            draft.first  = tiny
            draft.second = bigA
        }

        // Swap: first grows (+79 bytes) before second shrinks (-79 bytes) in schema order.
        // Without shrink-first ordering, writing `first` first transiently hits 175 > 112 and fails!
        _ = try form.commit { draft in
            draft.first  = bigB
            draft.second = tiny
        }
        #expect(form.values.first == bigB)
        #expect(form.values.second == tiny)
        #expect(try store.readValue(forKey: "first", as: String.self) == bigB)
        #expect(try store.readValue(forKey: "second", as: String.self) == tiny)

        // Genuinely oversized commit (both big -> 175 > 112) must still fail eagerly and leave state intact.
        #expect(throws: SettingsFormError.self) {
            _ = try form.commit { draft in
                draft.first  = bigA
                draft.second = bigB
            }
        }
        #expect(form.values.first == bigB)
        #expect(form.values.second == tiny)

    }

    @Test("handleAction reconciles host surface on validation and persistence rejection without republishing stale or spoofed actions")
    @MainActor
    func handleActionReconcilesHostSurfaceOnValidationAndPersistenceRejectionOnly() async throws {

        struct ReconcilePrefs: Sendable, Equatable {

            var enabled: Bool = true
            var minutes: Int  = 15

        }

        let pluginID  = "dev.machoo.test.reconcile"
        let surfaceID = "settings.reconcile"
        let schema    = try SettingsFormSchema<ReconcilePrefs>(
            surfaceID: surfaceID,
            title: "Reconcile",
            defaults: ReconcilePrefs(),
            validateState: { $0.enabled && $0.minutes < 15 ? "Minimum 15 minutes when enabled." : nil }
        ) {
            SettingsSection(id: "main", title: "Main") {
                SettingsField.toggle(key: "enabled", title: "Enabled", binding: \.enabled)
                SettingsField.slider(key: "minutes", title: "Minutes", binding: \.minutes, in: 5...90, step: 5)
            }
        }

        let storage = ControlledPluginStorage(pluginID: pluginID)
        let form    = try SettingsForm(pluginID: pluginID, schema: schema, storage: storage)
        let context = MockHostContext(pluginID: pluginID)

        var publishCalls: [SurfaceUpsertPayload] = []
        let previousOnPublish = context.mockCapabilities.backing.onPublishSurface
        context.mockCapabilities.backing.onPublishSurface = { surface in

            publishCalls.append(surface)
            try await previousOnPublish?(surface)

        }

        try await form.publish(to: context)
        #expect(publishCalls.count == 1)

        func currentIndex() throws -> EmittedASTIndex {

            guard let surface = context.mockCapabilities.publishedSurfaces.last(where: { $0.kind == .settingsForm }) else {

                throw SettingsFormError.unknownField("settingsForm")

            }
            return EmittedASTIndex(node: surface.node)

        }

        // 1. Cross-field validation failure must republish committed surface (15) to snap optimistic host controls back.
        let invalidAction = try currentIndex().makeAction(
            pluginID: pluginID, surfaceID: surfaceID, forKey: "minutes", value: "10.0"
        )
        let invalidResult = try await form.handleAction(invalidAction, in: context)
        guard case .rejected(.validationFailed) = invalidResult else {

            Issue.record("Expected validationFailed, got \(invalidResult)")
            return

        }
        #expect(form.values.minutes == 15)
        #expect(publishCalls.count == 2)

        // 2. Persistence failure must roll back storage/state and republish committed surface (15).
        storage.setFailingKeys(["minutes"])
        let persistFailAction = try currentIndex().makeAction(
            pluginID: pluginID, surfaceID: surfaceID, forKey: "minutes", value: "20.0"
        )
        let persistFailResult = try await form.handleAction(persistFailAction, in: context)
        guard case .rejected(.persistenceFailed) = persistFailResult else {

            Issue.record("Expected persistenceFailed, got \(persistFailResult)")
            return

        }
        storage.setFailingKeys([])
        #expect(form.values.minutes == 15)
        #expect(publishCalls.count == 3)

        // 3. Valid retry after storage recovery commits (20) and publishes updated surface.
        let validAction = try currentIndex().makeAction(
            pluginID: pluginID, surfaceID: surfaceID, forKey: "minutes", value: "20.0"
        )
        guard case .applied = try await form.handleAction(validAction, in: context) else {

            Issue.record("Expected retry after storage recovery to apply.")
            return

        }
        #expect(form.values.minutes == 20)
        #expect(publishCalls.count == 4)

        // 4. Unrelated, spoofed, duplicate, stale, and unchanged actions must NOT trigger surface republishes.
        let publishCountBeforeNoise = publishCalls.count

        let ignored = PluginAction(pluginID: pluginID, actionID: "other.action", activityID: nil, parameters: [:])
        #expect(try await form.handleAction(ignored, in: context) == .ignored)

        let spoofed = PluginAction(
            pluginID: "dev.machoo.test.other",
            actionID: validAction.actionID,
            activityID: surfaceID,
            parameters: validAction.parameters
        )
        guard case .rejected(.pluginMismatch) = try await form.handleAction(spoofed, in: context) else {

            Issue.record("Expected pluginMismatch")
            return

        }

        guard case .rejected(.duplicateAction) = try await form.handleAction(validAction, in: context) else {

            Issue.record("Expected duplicateAction")
            return

        }

        let unchanged = try currentIndex().makeAction(
            pluginID: pluginID, surfaceID: surfaceID, forKey: "enabled", value: "true"
        )
        #expect(try await form.handleAction(unchanged, in: context) == .unchanged)

        let stale = PluginAction(
            pluginID: pluginID,
            actionID: validAction.actionID.replacingOccurrences(of: ".r1.", with: ".r999."),
            activityID: surfaceID,
            parameters: ["key": "minutes", "value": "25.0"]
        )
        guard case .rejected(.staleAction) = try await form.handleAction(stale, in: context) else {

            Issue.record("Expected staleAction")
            return

        }

        #expect(publishCalls.count == publishCountBeforeNoise)

    }

}
