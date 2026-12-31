import SwiftUI
import MacHooSDK

// MARK: - Opt-In Development Inspector Panel

/// Presents a native macOS developer inspector panel bound to `SimulatorInspectorStore`.
///
/// Displays only reliably measured host/session metadata, redacted structural surface trees,
/// bounded timelines, and explicit unavailability disclosures without fabricated metrics or
/// unimplemented permission-approval controls.
public struct SimulatorInspectorView: View {

    // MARK: - Properties

    @Bindable private var model: MacHooSimulatorModel
    @Bindable private var inspector: SimulatorInspectorStore
    private let scrollable: Bool

    // MARK: - Lifecycle

    /// Creates an opt-in inspector sidebar view for `model`.
    ///
    /// - Parameters:
    ///   - model: Owning simulator model.
    ///   - inspector: Observable inspector state attached to `model`.
    ///   - scrollable: Pass `true` (default) for live scrollable windows, or `false` for non-AppKit offscreen rasterization.
    public init(
        model: MacHooSimulatorModel,
        inspector: SimulatorInspectorStore,
        scrollable: Bool = true
    ) {

        self.model      = model
        self.inspector  = inspector
        self.scrollable = scrollable

    }

    // MARK: - View Body

    /// Renders the inspector header, section tabs, and active telemetry pane.
    public var body: some View {

        VStack(spacing: 0) {

            headerBar

            Divider()

            tabSelector

            Divider()

            Group {

                switch inspector.selectedTab {
                case .session:
                    sessionTab
                case .surfaces:
                    surfacesTab
                case .events:
                    eventsTab
                case .errors:
                    errorsTab
                }

            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

        }
        .frame(width: 420)
        .background(Color(nsColor: .windowBackgroundColor))

    }

    // MARK: - Header & Tabs

    private var headerBar: some View {

        HStack(spacing: 8) {

            Image(systemName: "sidebar.right")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)

            Text("Development Inspector")
                .font(.system(size: 12, weight: .semibold))

            Spacer()

            Text("Gen #\(inspector.sessionIdentity.reloadGeneration)")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(.secondary)

            Button {
                inspector.refreshNow()
                _ = inspector.sampleResourcesNow()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Refresh Inspector")
            .accessibilityLabel("Refresh Inspector")

            Button {
                model.isInspectorVisible = false
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Close Inspector")
            .accessibilityLabel("Close Inspector")

        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)

    }

    private var tabSelector: some View {

        HStack(spacing: 4) {

            ForEach(SimulatorInspectorTab.allCases) { tab in

                let isSelected = inspector.selectedTab == tab
                Button {
                    inspector.selectedTab = tab
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 10, weight: .semibold))
                        Text(tabTitle(tab))
                            .font(.system(size: 11, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(isSelected ? Color.accentColor.opacity(0.2) : Color.clear)
                    )
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)

            }

        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)

    }

    private func tabTitle(_ tab: SimulatorInspectorTab) -> String {

        switch tab {
        case .session:  "Session"
        case .surfaces: "Surfaces"
        case .events:   "Events (\(inspector.events.count))"
        case .errors:   "Errors (\(inspector.errors.count))"
        }

    }

    // MARK: - Session Tab

    private var sessionTab: some View {

        optionalScrollContainer {

            VStack(alignment: .leading, spacing: 14) {

                inspectorSection("Host Session") {

                    keyValueRow("Status", inspector.sessionIdentity.isServerRunning ? "Listening" : "Stopped", valueColor: inspector.sessionIdentity.isServerRunning ? .green : .secondary)
                    keyValueRow("Simulator PID", "\(inspector.sessionIdentity.simulatorPID)", monospaced: true)
                    keyValueRow("SDK / Host Wire", "\(inspector.sessionIdentity.sdkVersion) / \(inspector.sessionIdentity.hostWireVersion.description)", monospaced: true)
                    keyValueRow("Generation", "#\(inspector.sessionIdentity.reloadGeneration)", monospaced: true)
                    keyValueRow("Socket", inspector.sessionIdentity.socketPath, monospaced: true)

                }

                inspectorSection("Connected Sessions (\(inspector.pluginSessions.count))") {

                    if inspector.pluginSessions.isEmpty {

                        Text("No plugin sessions observed.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                    } else {

                        ForEach(inspector.pluginSessions) { session in

                            pluginSessionBlock(session)

                        }

                    }

                }

                inspectorSection("Observed Throughput (\(Int(inspector.throughput.windowSeconds))s Window)") {

                    keyValueRow(
                        "Outbound Events",
                        "\(formatRate(inspector.throughput.outboundEventsPerSecond)) · \(inspector.throughput.totalOutboundEvents) total",
                        monospaced: true
                    )
                    keyValueRow(
                        "Outbound Actions",
                        "\(formatRate(inspector.throughput.outboundActionsPerSecond)) · \(inspector.throughput.totalOutboundActions) total",
                        monospaced: true
                    )
                    keyValueRow(
                        "Inbound Callbacks",
                        "\(formatRate(inspector.throughput.inboundCallbacksPerSecond)) · \(inspector.throughput.totalInboundCallbacks) total",
                        monospaced: true
                    )
                    keyValueRow(
                        "Generation Bumps",
                        "\(formatRate(inspector.throughput.generationChangesPerSecond)) · \(inspector.throughput.totalGenerationChanges) total",
                        monospaced: true
                    )
                    unavailableRow("Raw Wire Frames", availability: inspector.throughput.rawWireFrameRate)

                }

                inspectorSection("Process State & Resources") {

                    if let res = inspector.processResources {

                        keyValueRow("Simulator PID", "\(res.processID)", monospaced: true)
                        memoryRow("Simulator Footprint", availability: res.physicalFootprintBytes)
                        memoryRow("Simulator RSS", availability: res.residentBytes)
                        cpuRow("Simulator CPU", availability: res.cpuPercent)
                        keyValueRow("Thermal State", res.thermalStateLabel, monospaced: true)
                        keyValueRow("Low Power Mode", res.isLowPowerModeEnabled ? "Enabled" : "Off")
                        unavailableRow("Plugin Child Metrics", availability: res.pluginChildTelemetry)

                    } else {

                        Text("Sampling starts only when the inspector is open.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                    }

                }

            }
            .padding(12)

        }

    }

    private func pluginSessionBlock(_ session: SimulatorPluginSessionRecord) -> some View {

        VStack(alignment: .leading, spacing: 6) {

            HStack(spacing: 6) {

                Circle()
                    .fill(session.connectionState == .connected ? Color.green : Color.secondary)
                    .frame(width: 7, height: 7)

                Text(session.pluginID)
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .lineLimit(1)

                Spacer()

                Text(session.connectionState == .connected ? "Connected" : "Disconnected")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(session.connectionState == .connected ? .green : .secondary)

            }

            keyValueRow("Client", "\(session.clientName) (\(session.clientVersion))")
            unavailableRow("Negotiated Wire", availability: session.negotiatedWireVersion)
            unavailableRow("Peer PID", availability: session.peerProcessID)
            if let launch = session.launchGeneration {

                keyValueRow("Generation", String(launch))
                keyValueRow("Activation", session.isReady ? "Ready" : "Inactive")

            }
            keyValueRow("Permissions Policy", session.permissionGrantStatus)
            if let grants = session.grantedPermissions {

                keyValueRow("Granted", grants.isEmpty ? "None" : grants.map(\.rawValue).joined(separator: ", "))

            }

            if !session.requestedPermissions.isEmpty {

                Text("Requested (\(session.requestedPermissions.count)): \(session.requestedPermissions.map(\.rawValue).joined(separator: ", "))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

            }

            if !session.observedCapabilityActions.isEmpty {

                Text("Observed Capabilities: \(session.observedCapabilityActions.joined(separator: ", "))")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

            }

            unavailableRow("Child Telemetry", availability: session.pluginResourceTelemetry)

        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )

    }

    // MARK: - Surfaces & Node Tree Tab

    private var surfacesTab: some View {

        optionalScrollContainer {

            VStack(alignment: .leading, spacing: 14) {

                if model.hasCameraCutoutCollisionWarning {

                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text("Active compact activity uses .automatic layout on Dynamic Island.")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.red.opacity(0.14))
                    )

                }

                inspectorSection("Declarative Surfaces (\(inspector.surfaces.count))") {

                    if inspector.surfaces.isEmpty {

                        Text("No declarative MacHooUI surfaces published.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                    } else {

                        ForEach(inspector.surfaces) { surface in

                            surfaceBlock(surface)

                        }

                    }

                }

                inspectorSection("Notch Activities (\(inspector.activities.count))") {

                    if inspector.activities.isEmpty {

                        Text("No active NotchActivity descriptors.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                    } else {

                        ForEach(inspector.activities) { activity in

                            VStack(alignment: .leading, spacing: 3) {
                                Text("\(activity.pluginID) · \(activity.activityID)")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                Text("state=\(activity.state.rawValue) priority=\(activity.priority.rawValue) cutout=\(activity.cameraCutoutLayout.rawValue) actions=\(activity.actionIDs.count)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )

                        }

                    }

                }

                inspectorSection("Contributions (\(inspector.contributions.count))") {

                    if inspector.contributions.isEmpty {

                        Text("No Launcher, Action Ring, MCP, or Intent contributions synced.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                    } else {

                        ForEach(inspector.contributions) { item in

                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.pluginID)
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                Text("launcher=\(item.launcherItemCount) ring=\(item.actionRingItemCount) mcp=\(item.mcpToolNames.count) drops=\(item.notchDropActionCount) intents=\(item.extensionIntentIDs.count)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                if !item.mcpToolNames.isEmpty {
                                    Text("MCP tools: \(item.mcpToolNames.joined(separator: ", "))")
                                        .font(.system(size: 10, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )

                        }

                    }

                }

            }
            .padding(12)

        }

    }

    private func surfaceBlock(_ surface: SimulatorSurfaceInspection) -> some View {

        VStack(alignment: .leading, spacing: 6) {

            HStack {
                Text("\(surface.surfaceID) (\(surface.kind.rawValue))")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .lineLimit(1)
                Spacer()
                Text("\(surface.nodeTree.totalNodes)/\(MacHooUIValidationLimits.maxNodes) nodes · d\(surface.nodeTree.maxDepth)/\(MacHooUIValidationLimits.maxDepth)")
                    .font(.system(size: 10, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }

            Text("plugin=\(surface.pluginID) cutout=\(surface.cameraCutoutLayout.rawValue) drops=\(surface.acceptsFileDrops ? "yes" : "no") metaKeys=\(surface.metadataKeyCount)")
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)

            if let domain = surface.handoffDomain {

                Text("handoffDomain=\(domain) (claim only; not enforced in simulator)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)

            }

            if !surface.bindingDomains.isEmpty || surface.requiresMediaControl || surface.hasInvalidBindings {

                let domainsText = surface.bindingDomains.map(\.rawValue).joined(separator: ",")
                let controlNote = surface.requiresMediaControl ? " +mediaControl" : ""
                let statusText  = surface.hasInvalidBindings ? "invalid" : "\(domainsText)\(controlNote)"
                Text("bindings=\(statusText)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(surface.hasInvalidBindings ? Color.orange : Color.secondary)

            }

            VStack(alignment: .leading, spacing: 2) {

                ForEach(surface.nodeTree.nodes) { node in

                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(String(repeating: "  ", count: max(0, node.depth - 1)) + node.kind)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(.primary)
                        if !node.structuralBadges.isEmpty {
                            Text(node.structuralBadges.joined(separator: " "))
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                }

            }
            .padding(6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Color.black.opacity(0.22))
            )

        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
        )

    }

    // MARK: - Events Tab

    private var eventsTab: some View {

        let filtered = filteredEvents

        return VStack(spacing: 0) {

            HStack(spacing: 4) {

                ForEach(SimulatorInspectorEventFilter.allCases) { filter in

                    let active = inspector.eventFilter == filter
                    Button(filter.title) {
                        inspector.eventFilter = filter
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: active ? .semibold : .medium))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(active ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06))
                    )
                    .foregroundStyle(active ? Color.primary : Color.secondary)

                }

                Spacer()

                Button("Clear") { inspector.clearEvents() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)

            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)

            Divider()

            optionalScrollContainer {

                VStack(alignment: .leading, spacing: 6) {

                    if filtered.isEmpty {

                        Text("No events recorded in this filter while inspector was open.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                    } else {

                        ForEach(filtered) { event in

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(formatTimestamp(event.timestamp))
                                        .font(.system(size: 9, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                    Text(event.direction.rawValue)
                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(colorForDirection(event.direction))
                                    Text(event.name)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .lineLimit(1)
                                    Spacer()
                                }
                                Text(event.redactedSummary)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.04))
                            )

                        }

                    }

                    Text("Retention cap: \(inspector.events.count)/\(SimulatorInspectorLimits.maxEvents) (dropped: \(inspector.droppedEventCount)). Payloads are redacted by construction. Server-internal reloadNotice and raw wire frames are unavailable without a MacHooIPCServer wire-tap hook.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)

                }
                .padding(10)

            }

        }

    }

    private var filteredEvents: [SimulatorInspectorEvent] {

        switch inspector.eventFilter {
        case .all:       inspector.events
        case .lifecycle: inspector.events.filter { $0.direction == .lifecycle }
        case .outbound:  inspector.events.filter { $0.direction == .outbound }
        case .inbound:   inspector.events.filter { $0.direction == .inbound }
        case .scenario:  inspector.events.filter { $0.direction == .scenario }
        }

    }

    // MARK: - Errors Tab

    private var errorsTab: some View {

        VStack(spacing: 0) {

            HStack {

                Text("Observed Errors (\(inspector.errors.count)/\(SimulatorInspectorLimits.maxErrors))")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)

                Spacer()

                Button("Clear") { inspector.clearErrors() }
                    .buttonStyle(.plain)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)

            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)

            Divider()

            optionalScrollContainer {

                VStack(alignment: .leading, spacing: 6) {

                    if inspector.errors.isEmpty {

                        Text("No errors observed while inspector was open.")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)

                    } else {

                        ForEach(inspector.errors) { error in

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(formatTimestamp(error.timestamp))
                                        .font(.system(size: 9, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                    Text(error.source.rawValue)
                                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.orange)
                                    Text(error.code)
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .lineLimit(1)
                                    Spacer()
                                }
                                Text(error.redactedMessage)
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.orange.opacity(0.08))
                            )

                        }

                    }

                    Text("Unavailable: server-internal malformed-frame and unauthorizedPlugin WireErrorPayload rejections are not exposed by MacHooIPCServer.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)

                }
                .padding(10)

            }

        }

    }

    // MARK: - Formatting & Row Helpers

    @ViewBuilder
    private func optionalScrollContainer<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {

        if scrollable {

            ScrollView { content() }

        } else {

            VStack(alignment: .leading, spacing: 0) {
                content()
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()

        }

    }

    private func inspectorSection<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {

        VStack(alignment: .leading, spacing: 6) {

            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)

            VStack(alignment: .leading, spacing: 5) {

                content()

            }

        }

    }

    private func keyValueRow(
        _ key: String,
        _ value: String,
        monospaced: Bool = false,
        valueColor: Color = .primary
    ) -> some View {

        HStack(alignment: .firstTextBaseline, spacing: 8) {

            Text(key)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 118, alignment: .leading)

            Text(value)
                .font(monospaced ? .system(size: 10, design: .monospaced) : .system(size: 10))
                .monospacedDigit()
                .foregroundStyle(valueColor)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)

        }

    }

    private func unavailableRow<Value: Sendable & Hashable>(
        _ key: String,
        availability: SimulatorFieldAvailability<Value>
    ) -> some View {

        let text: String = switch availability {
        case .measured(let value): "\(value)"
        case .unavailable(let reason): "Unavailable (\(reason))"
        }
        return keyValueRow(key, text, valueColor: availability.measuredValue == nil ? .secondary : .primary)

    }

    private func memoryRow(_ key: String, availability: SimulatorFieldAvailability<UInt64>) -> some View {

        switch availability {
        case .measured(let bytes):
            let mb = Double(bytes) / (1_024.0 * 1_024.0)
            return keyValueRow(key, String(format: "%.1f MiB", mb), monospaced: true)
        case .unavailable(let reason):
            return keyValueRow(key, "Unavailable (\(reason))", valueColor: .secondary)
        }

    }

    private func cpuRow(_ key: String, availability: SimulatorFieldAvailability<Double>) -> some View {

        switch availability {
        case .measured(let percent):
            return keyValueRow(key, String(format: "%.1f%%", percent), monospaced: true)
        case .unavailable(let reason):
            return keyValueRow(key, "Unavailable (\(reason))", valueColor: .secondary)
        }

    }

    private func formatRate(_ perSecond: Double) -> String {

        String(format: "%.2f/s", perSecond)

    }

    private func formatTimestamp(_ date: Date) -> String {

        let epoch   = max(0, date.timeIntervalSince1970)
        let seconds = Int(epoch) % 86_400
        let hours   = (seconds / 3_600) % 24
        let minutes = (seconds / 60) % 60
        let secs    = seconds % 60
        let millis  = Int((epoch.truncatingRemainder(dividingBy: 1.0)) * 1_000)
        return String(format: "%02d:%02d:%02d.%03d", hours, minutes, secs, millis)

    }

    private func colorForDirection(_ direction: SimulatorInspectorEvent.Direction) -> Color {

        switch direction {
        case .outbound:  .blue
        case .inbound:   .green
        case .lifecycle: .purple
        case .scenario:  .orange
        }

    }

}
