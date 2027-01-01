import AppKit
import MacHooSDK
import MacHooSDKTesting
import MacHooSimulator
import MacHooUI
import SwiftUI
import Testing

@Suite("Simulator native presentation", .serialized)
@MainActor
struct SimulatorPresentationTests {

    private let id           = "com.example.simulator.presentation"
    private let long_title   = String(repeating: "Long title and metadata ", count: 8) + "end"
    private let media_labels = Set(["Midnight Groove", "Simulator Trio", "Play", "Pause"])
    private let grants: Set<PluginPermission> = [.ipc, .expandedPanel, .mediaRead, .mediaControl]

    private var player: SurfaceUpsertPayload {

        SurfaceUpsertPayload(
            pluginID: id, surfaceID: "player", kind: .expandedPanel, title: "Playback",
            cameraCutoutLayout: .flankCamera,
            node: MacHooCameraRow(
                leading: { MacHooText(.musicTitle, weight: .semibold) },
                centerBelowCamera: { MacHooText(.musicArtist) },
                trailing: { MacHooPlayPauseButton().enabled(when: .status(domain: .mediaRead, state: .available)) }
            )
        )

    }

    @Test("Mounted simulator buttons follow playback and disappear when authorization is revoked")
    func playback() async throws {

        let session = Session()
        defer { session.stop() }
        try await session.connect(id, grants: grants)
        let model = session.model
        try await session.send(.surfaceUpsert(player))
        #expect(model.runScenario(id: "media").succeeded)
        let pane = Pane(MacHooSimulatorView(model: model))
        defer { pane.close() }
        var caption_widths = [Int]()
        for (name, playing) in [("playing", true), ("paused", false), ("resumed", true)] {

            let label    = playing ? "Pause" : "Play"
            let control  = try await pane.wait_for_button(label)
            let image    = try pane.capture("window_\(name)")
            let expected = playing ? "pause.fill" : "play.fill"
            caption_widths.append(try pane.check_transport(control, in: image, playing: playing))
            #expect(model.bindings.symbolName(.playPause, for: id) == expected)
            let stale_button = pane.button(playing ? "Play" : "Pause") != nil
            #expect(!stale_button)
            if name != "resumed" {

                let pressed = control.accessibilityPerformPress?()
                try #require(pressed == true)

            }

        }
        // Detect a stale visible caption even when the symbol and accessibility label both update.
        #expect(caption_widths[0] > caption_widths[1])
        #expect(caption_widths[0] == caption_widths[2])
        try await wait_until { session.results.count >= 2 }
        #expect(session.results.map(\.status) == [.confirmed, .confirmed])
        #expect(session.results.compactMap { $0.confirmedSnapshot?.isPlaying } == [false, true])
        #expect(session.actions.isEmpty)
        #expect(model.server.setGrantedPermissions([.ipc, .expandedPanel], for: id))
        #expect(model.server.activeSurfaces.isEmpty)
        try await pane.wait_for_text { $0.isDisjoint(with: media_labels) }
        try pane.capture("window_revoked")
        #expect(model.server.activeSurfaces.isEmpty)
        let labels = pane.accessible_text
        #expect(labels.isDisjoint(with: media_labels))

    }

    @Test("Tinted bound checkboxes retain native accessibility and toggle the authorized value")
    func favorite() async throws {

        let session = Session()
        defer { session.stop() }
        try await session.connect(id, grants: grants)
        let model = session.model
        let node = MacHooViewNode.binding(spec: .toggle(control: .favorite, title: "Favorite"))
            .tint(when: .favorite, active: .positive, inactive: .secondary)
        let surface = SurfaceUpsertPayload(
            pluginID: id, surfaceID: "favorite", kind: .expandedPanel, title: "Playback", node: node
        )
        try await session.send(.surfaceUpsert(surface))
        #expect(model.runScenario(id: "media").succeeded)
        let pane = Pane(MacHooNodeRendererView(node: node, pluginID: id, bindings: model.bindings) { _, _ in
            Issue.record("A bound checkbox escaped to the extension")
        })
        defer { pane.close() }
        let initial = model.bindings.toggleValue(.favorite, for: id)
        let checkbox = try await pane.wait_for_button("Favorite", role: .checkBox)
        try #require(checkbox.accessibilityPerformPress?() == true)
        try await wait_until { session.results.count == 1 }
        #expect(session.results.first?.status == .confirmed)
        #expect(model.bindings.toggleValue(.favorite, for: id) == !initial)
        #expect(session.actions.isEmpty)

    }

    @Test(
        "Denied events cannot reveal a track before authorization or after regrant",
        arguments: [NotchSurfaceKind.dynamicIsland, .hardwareNotch]
    )
    func permissions(_ kind: NotchSurfaceKind) async throws {

        let session = Session()
        defer { session.stop() }
        try await session.connect(id, grants: grants, allowing: [.ipc, .expandedPanel])
        let model   = session.model
        let surface = player
        try await session.send(.surfaceUpsert(surface), denied: true)
        #expect(model.server.activeSurfaces.isEmpty)
        let row = MacHooNodeRendererView(node: surface.node, pluginID: id, bindings: model.bindings) { _, _ in

            Issue.record("A simulator media command escaped to the extension")

        }
        .padding(.horizontal, 18)
        let size    = banner_size(kind)
        let preview = MacHooNotchPreview(surfaceKind: kind, tier: .banner) { row }
        let pane    = Pane(preview, size: .init(width: size.width + 48, height: size.height + 48))
        let prefix  = "player_\(kind.rawValue)"
        defer { pane.close() }
        #expect(model.runScenario(id: "media").succeeded)
        let denied = try pane.capture("\(prefix)_denied")
        try check_row(row, kind: kind, size: size)
        #expect(model.bindings.text(.musicTitle, for: id) == nil)
        let denied_labels = pane.accessible_text
        #expect(denied_labels.isDisjoint(with: media_labels))
        #expect(denied_labels.contains("Bound Surface Locked"))

        #expect(model.server.setGrantedPermissions(grants, for: id))
        try await session.send(.surfaceUpsert(surface))
        #expect(model.bindings.text(.musicTitle, for: id) == nil)
        let idle    = try await pane.wait_for_button("Play")
        let waiting = try pane.capture("\(prefix)_waiting")
        #expect(idle.isAccessibilityEnabled?() == false)
        let waiting_labels = pane.accessible_text
        #expect(model.runScenario(id: "media").succeeded)
        let pause  = try await pane.wait_for_button("Pause")
        let active = try pane.capture("\(prefix)_authorized")
        try pane.check_transport(pause, in: active, playing: true)
        #expect(model.bindings.text(.musicTitle, for: id) == "Midnight Groove")
        let active_labels = pane.accessible_text
        #expect(active_labels.contains("Midnight Groove"))
        #expect(active_labels.contains("Simulator Trio"))

        model.broadcastHostEvent(try .encode(
            kind: .mediaPlayback,
            value: MediaPlaybackSnapshot(isPlaying: true, title: long_title, artist: long_title)
        ))
        #expect(model.bindings.text(.musicTitle, for: id) == long_title)
        try await pane.wait_for_text { $0.contains(long_title) }
        try pane.capture("\(prefix)_long")
        let long_labels = pane.accessible_text
        #expect(long_labels.contains(long_title))
        try check_row(row, kind: kind, size: size)
        #expect(model.server.setGrantedPermissions([.ipc, .expandedPanel], for: id))
        #expect(model.runScenario(id: "media").succeeded)
        #expect(model.bindings.text(.musicTitle, for: id) == nil)
        try await pane.wait_for_text { $0 == denied_labels }
        let revoked = try pane.capture("\(prefix)_revoked")
        let revoked_labels = pane.accessible_text
        #expect(revoked_labels == denied_labels)
        #expect(!revoked_labels.contains(long_title))

        #expect(model.server.setGrantedPermissions(grants, for: id))
        try await session.send(.surfaceUpsert(surface))
        let reset     = try await pane.wait_for_button("Play")
        let regranted = try pane.capture("\(prefix)_regranted")
        #expect(model.bindings.text(.musicTitle, for: id) == nil)
        #expect(reset.isAccessibilityEnabled?() == false)
        let reset_labels = pane.accessible_text
        #expect(reset_labels == waiting_labels)
        #expect(!reset_labels.contains(long_title))

        // Compare like-for-like renders on this OS. A cached title or old control changes these pixels.
        let locked    = try #require(denied.representation(using: .png, properties: [:]))
        let empty     = try #require(waiting.representation(using: .png, properties: [:]))
        let populated = try #require(active.representation(using: .png, properties: [:]))
        #expect(locked != populated && empty != populated && empty != locked)
        #expect(revoked.representation(using: .png, properties: [:]) == locked)
        #expect(regranted.representation(using: .png, properties: [:]) == empty)

    }

    @Test("Unbalanced camera rows keep long labels out of both cutouts")
    func camera_rows() throws {

        for kind in [NotchSurfaceKind.dynamicIsland, .hardwareNotch] {

            let size = banner_size(kind)
            let node = MacHooCameraRow(
                leading: { MacHooText(long_title, lineLimit: 1) },
                centerBelowCamera: { MacHooText("Centered content below the camera") },
                trailing: { MacHooText("42") }
            )
            let row = MacHooNodeRendererView(node: node, pluginID: id) { _, _ in }
                .padding(.horizontal, 18)
            let shell = MacHooNotchPreview(surfaceKind: kind, tier: .banner) { row }
            let pane  = Pane(shell, size: .init(width: size.width + 48, height: size.height + 48))
            defer { pane.close() }
            try pane.capture("row_\(kind.rawValue)")
            let labels = pane.accessible_text
            #expect(labels.contains(long_title))
            #expect(labels.contains("42"))
            #expect(labels.contains("Centered content below the camera"))
            try check_row(row, kind: kind, size: size)

            let title = MacHooCameraRow(centerBelowCamera: { MacHooText("Centered") })
            try check_row(MacHooNodeRendererView(node: title, pluginID: id) { _, _ in }, kind: kind, size: size)
            let trailing = MacHooCameraRow(trailing: { MacHooText(long_title) })
            try check_row(MacHooNodeRendererView(node: trailing, pluginID: id) { _, _ in }, kind: kind, size: size)
            // A minimum frame can refuse the width proposed by the camera row.
            let wide = MacHooText("Status").frame(minWidth: 350, minHeight: 24).background(.positive)
            for node in [MacHooCameraRow(leading: { wide }), MacHooCameraRow(trailing: { wide })] {

                try check_row(MacHooNodeRendererView(node: node, pluginID: id) { _, _ in }, kind: kind, size: size)

            }
            let no_store = MacHooNodeRendererView(node: player.node, pluginID: id) { _, _ in }
            try check_row(no_store, kind: kind, size: size)

        }

    }

    private func banner_size(_ kind: NotchSurfaceKind) -> CGSize {

        kind == .dynamicIsland ? CGSize(width: 408, height: 84) : CGSize(width: 432, height: 96)

    }

    private func check_row(_ row: some View, kind: NotchSurfaceKind, size: CGSize) throws {

        let cutout   = camera_guide(kind)
        let artifact = try MacHooSnapshotRenderer.render(
            row, size: size,
            environment: HostEnvironmentInfo(surfaceKind: kind, cameraCutout: kind == .dynamicIsland ? cutout : .none)
        )
        let clear = MacHooSnapshotRenderer.isCameraKeepoutClear(
            in: artifact, surfaceWidth: size.width, cutout: cutout
        )
        #expect(clear, "\(kind.rawValue)")

    }

    @Test("Actual activity previews handle long metadata on either display")
    func activities() async throws {

        let session = Session()
        defer { session.stop() }
        try await session.connect(id, grants: grants)
        let model = session.model
        try await session.send(.activityUpsert(.init(
            activityID: "example", pluginID: id, cameraCutoutLayout: .flankCamera,
            content: NotchContent(
                title: long_title, subtitle: "Artist", symbolName: "music.note", badgeText: long_title,
                actions: [.init(id: "details", title: "Details")]
            )
        )))
        let pane = Pane(MacHooSimulatorView(model: model))
        defer { pane.close() }
        for kind in [NotchSurfaceKind.dynamicIsland, .hardwareNotch] {

            model.surfaceKind          = kind
            model.prefersReducedMotion = kind == .hardwareNotch
            for tier in [NotchPresentationTier.banner, .compact, .expanded] {

                model.tier            = tier
                model.showCameraGuide = true
                let guided = try await pane.capture_guide(true, name: "activity_\(kind.rawValue)_\(tier.rawValue)")
                model.showCameraGuide = false
                let clean = try await pane.capture_guide(false)
                try pane.check_camera(guided: guided, clean: clean, kind: kind, tier: tier)

            }

        }
        let details = try await pane.wait_for_button("Details")
        let pressed = details.accessibilityPerformPress?()
        try #require(pressed == true)
        try await wait_until { !session.actions.isEmpty }
        #expect(session.actions == [.init(pluginID: id, actionID: "details", activityID: "example")])

    }

}

// The preview draws a hardware housing even though the public environment reports no pill for that display.
private func camera_guide(_ kind: NotchSurfaceKind) -> CameraCutoutMetrics {

    kind == .dynamicIsland ? .standardPill : CameraCutoutMetrics(width: 185, height: 32, horizontalClearance: 0)

}

@MainActor
private func wait_until(_ ready: () -> Bool) async throws {

    let deadline = ContinuousClock.now + .seconds(2)
    while !ready() {

        try #require(ContinuousClock.now < deadline, "Timed out waiting for the simulator")
        try await Task.sleep(for: .milliseconds(10), tolerance: .milliseconds(2))

    }

}

@MainActor
private final class Session {

    let model: MacHooSimulatorModel
    private let client: MacHooIPCClient
    private(set) var actions = [PluginActionPayload]()
    private(set) var results = [MediaCommandResult]()

    init() {

        let url = URL(fileURLWithPath: "/tmp/mh-\(UUID().uuidString)/ui.sock")
        model   = MacHooSimulatorModel(socketURL: url)
        client  = MacHooIPCClient(socketURL: url)

    }

    func connect(
        _ id: String, grants: Set<PluginPermission>, allowing: Set<PluginPermission>? = nil
    ) async throws {

        model.useLocalFixturePermissionProvider(allowing: allowing ?? grants)
        try model.start()
        client.onMessage = { [weak self] message in

            switch message.payload {
            case .pluginAction(let action):
                self?.actions.append(action)
            case .hostEvent(let event) where event.kind == .mediaCommandResult:
                do {

                    self?.results.append(try event.decode(MediaCommandResult.self))

                } catch {

                    Issue.record(error)

                }
            default:
                break
            }

        }
        try client.connect()
        try await send(.handshake(.init(
            pluginID: id, clientName: "Presentation", clientVersion: "1.0.0",
            requestedPermissions: Array(grants), additionalEvents: [.permissionsChanged]
        )))

    }

    func send(_ payload: MacHooWireMessage.Payload, denied: Bool = false) async throws {

        let reply = try await client.sendRequest(.init(payload: payload), timeoutSeconds: 2)
        switch reply.payload {
        case .ack(let ack) where ack.accepted && !denied: return
        case .error(let error) where denied && error.code == .unauthorizedCapability: return
        default: throw MacHooError.invalidWirePayload(reason: "Unexpected simulator response")
        }

    }

    func stop() {

        client.disconnect()
        model.stop()
        try? FileManager.default.removeItem(at: client.socketURL.deletingLastPathComponent())

    }

}

@MainActor
final class PresentationOffscreenKeyWindow: NSWindow {

    // The fixture measures Retina strokes even when the build agent's virtual display is 1x.
    override var backingScaleFactor: CGFloat { 2 }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override var isKeyWindow: Bool { true }
    override var isMainWindow: Bool { true }

}

@MainActor
private final class Pane {

    private let window: NSWindow
    private let host: NSView

    init(_ view: some View, size: CGSize = .init(width: 800, height: 510)) {

        _ = NSApplication.shared
        let bounds = NSRect(origin: .zero, size: size)
        window = PresentationOffscreenKeyWindow(
            contentRect: bounds, styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.appearance           = NSAppearance(named: .darkAqua)
        let hosting = NSHostingView(rootView: view
            .frame(width: size.width, height: size.height)
            .environment(\.displayScale, window.backingScaleFactor)
            .environment(\.accessibilityEnabled, true)
            .environment(\.controlActiveState, .key)
            .environment(\.colorScheme, .dark))
        hosting.sizingOptions = []
        host                  = hosting
        window.contentView    = host
        host.frame            = bounds

    }

    func close() {

        #expect(!window.isVisible)
        window.contentView = nil
        window.close()

    }

    private var elements: [AnyObject] {

        var pending = host.accessibilityChildren() ?? []
        var result  = [AnyObject]()
        var seen    = Set<ObjectIdentifier>()
        while let value = pending.popLast() {

            let element = value as AnyObject
            guard seen.insert(ObjectIdentifier(element)).inserted else { continue }
            result.append(element)
            pending += element.accessibilityChildren?() ?? []

        }
        return result

    }

    var accessible_text: Set<String> {

        var labels = Set<String>()
        for node in elements {

            if let title = node.accessibilityTitle?() { labels.insert(title) }
            if let label = node.accessibilityLabel?() { labels.insert(label) }
            // SwiftUI exposes static text through AXValue even on proxies without full protocol conformance.
            if node.accessibilityRole?() == .staticText {

                let value: String? = node.accessibilityValue?()
                if let value { labels.insert(value) }

            }

        }
        return labels

    }

    func button(_ label: String, role: NSAccessibility.Role = .button) -> AnyObject? {

        elements.first {

            $0.accessibilityRole?() == role &&
                ($0.accessibilityLabel?() == label || $0.accessibilityTitle?() == label)

        }

    }

    func wait_for_text(_ matches: (Set<String>) -> Bool) async throws {

        try await wait_until {

            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            return matches(accessible_text)

        }

    }

    func wait_for_button(_ name: String, role: NSAccessibility.Role = .button) async throws -> AnyObject {

        var control: AnyObject?
        try await wait_until {

            host.layoutSubtreeIfNeeded()
            host.displayIfNeeded()
            control = button(name, role: role)
            return control != nil

        }
        return try #require(control, "Missing \(name) button")

    }

    @discardableResult
    func check_transport(_ button: AnyObject, in bitmap: NSBitmapImageRep, playing: Bool) throws -> Int {

        let enabled = button.isAccessibilityEnabled?()
        try #require(enabled == true)
        let bounds = try #require(button.accessibilityFrame?())
        let frame  = host.convert(window.convertFromScreen(bounds), from: nil)
        try #require(host.bounds.contains(frame) && !frame.isEmpty)
        // Guard against container-level hit shapes inflating a compact transport button across its flank.
        #expect(frame.width < 100)
        let empty_flank = NSPoint(x: bounds.minX - 8, y: bounds.midY)
        let neighbor    = host.accessibilityHitTest(empty_flank) as AnyObject?
        #expect(neighbor !== button)
        let scale   = CGFloat(bitmap.pixelsWide) / host.bounds.width
        let x_range = Int(frame.minX * scale)..<Int(frame.maxX * scale)
        let y_range = Int(frame.minY * scale)..<Int(frame.maxY * scale)
        let peaks   = x_range.map { x in

            y_range.map { y in bitmap.colorAt(x: x, y: y)?.redComponent ?? 0 }.max() ?? 0

        }
        // The older bordered style draws a continuous highlight (105/255) under the 227/255 glyphs.
        // Require foreground contrast in addition to the absolute brightness floor.
        let threshold = max(0.4, (peaks.max() ?? 0) * 0.6)
        let ink = peaks.indices.filter { peaks[$0] > threshold }
        // The native label separates its symbol from its caption. Pause has two vertical strokes.
        let gaps    = zip(ink, ink.dropFirst()).map { $1 - $0 - 1 }
        let split   = try #require(
            gaps.firstIndex { CGFloat($0) >= 4 * scale },
            "Missing symbol gap at \(scale)x in frame \(frame), column peaks \(peaks.map { Int($0 * 255) })"
        )
        let strokes = gaps[..<split].filter { $0 > 0 }.count + 1
        #expect(strokes == (playing ? 2 : 1))
        let width = try #require(ink.last) - ink[split + 1] + 1
        #expect(width > Int(8 * scale))
        return width

    }

    private func guide_top(_ guided: NSBitmapImageRep) -> Int? {

        let cx    = guided.pixelsWide / 2
        // Locate the top of the public guide instead of assuming a toolbar height or window position.
        return (0..<guided.pixelsHigh / 2).first { y in

            (cx - 4...cx + 4).contains { x in

                guard let color = guided.colorAt(x: x, y: y) else { return false }
                return color.redComponent > 0.4 && color.redComponent > 1.3 * color.greenComponent

            }

        }

    }

    func capture_guide(_ visible: Bool, name: String? = nil) async throws -> NSBitmapImageRep {

        // Observation invalidation can precede the hosting view's next display pass on macOS 15.
        let deadline = ContinuousClock.now + .seconds(2)
        while true {

            let image = try capture(name)
            if (guide_top(image) != nil) == visible { return image }
            try #require(ContinuousClock.now < deadline, "Camera guide did not update")
            try await Task.sleep(for: .milliseconds(10), tolerance: .milliseconds(2))

        }

    }

    func check_camera(
        guided: NSBitmapImageRep, clean: NSBitmapImageRep, kind: NotchSurfaceKind, tier: NotchPresentationTier
    ) throws {

        let scale   = CGFloat(guided.pixelsWide) / host.bounds.width
        let cx      = guided.pixelsWide / 2
        let top     = try #require(guide_top(guided))
        let metrics = camera_guide(kind)
        let half    = Int(metrics.keepoutWidth * scale / 2)
        let bottom  = top + Int(scale * metrics.height)
        let center  = (cx - half)..<(cx + half)
        // Skip only the antialiased top border. The guide is disabled in the measured frame.
        var count = 0
        for y in (top + Int(scale) + 1)..<bottom {

            for x in center {

                if let c = clean.colorAt(x: x, y: y), c.redComponent > 0.12 { count += 1 }

            }

        }
        #expect(count == 0, "\(kind.rawValue) \(tier.rawValue)")

        // A blank shell must fail, even though its keepout is perfectly black.
        func visible(_ columns: Range<Int>, rows: Range<Int>) -> Bool {

            columns.contains { x in

                rows.contains { y in (clean.colorAt(x: x, y: y)?.redComponent ?? 0) > 0.45 }

            }

        }
        let rows = top..<(tier == .compact ? bottom : bottom + Int(30 * scale))
        #expect(visible(0..<center.lowerBound, rows: rows))
        #expect(visible(center.upperBound..<clean.pixelsWide, rows: rows))
        if tier != .compact {

            #expect(visible(center, rows: bottom..<rows.upperBound))

        }

    }

    @discardableResult
    func capture(_ name: String? = nil) throws -> NSBitmapImageRep {

        host.layoutSubtreeIfNeeded()
        let rep = try capture_retina_view(host, scale: window.backingScaleFactor)
        if let name, let directory = ProcessInfo.processInfo.environment["MACHOO_SIM_CAPTURE_DIR"], !directory.isEmpty {

            let url = URL(fileURLWithPath: directory, isDirectory: true)
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try #require(rep.representation(using: .png, properties: [:]))
                .write(to: url.appending(path: "\(name).png"), options: .atomic)

        }
        return rep

    }

}
