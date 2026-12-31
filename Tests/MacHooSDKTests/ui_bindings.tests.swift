import Foundation
import MacHooUI
import Testing

@Suite("Typed host UI selectors")
struct MacHooBindingTests {

    @Test("Playback labels follow the current action and preserve localized titles on the wire")
    func playbackButton() throws {

        let control = MacHooPlayPauseButton(playTitle: "Resume", pauseTitle: "Pause playback")
        let encoded = try JSONEncoder().encode(control)
        let decoded = try JSONDecoder().decode(MacHooViewNode.self, from: encoded)
        let requirements = try decoded.validatedBindingRequirements()
        #expect(requirements.domains == [.mediaRead])
        #expect(requirements.requiresMediaControl)
        #expect(decoded == .binding(
            spec: .when(condition: .playing),
            content: .binding(spec: .action(command: .playPause, title: "Pause playback")),
            alternate: .binding(spec: .action(command: .playPause, title: "Resume"))
        ))
        #expect(throws: MacHooUIValidationError.self) {

            try MacHooPlayPauseButton(pauseTitle: " ").validatedBindingRequirements()

        }

    }

    @Test("Hidden branches, native actions and keys share the same permission and structure checks")
    func requirements() throws {

        let song = MacHooVStack {
            MacHooImage(.musicArtwork)
            MacHooText(.musicTitle, style: .headline)
            MacHooProgress(.playback)
            MacHooViewNode.binding(spec: .action(command: .playPause, title: "Play or pause"))
                .enabled(when: .playing)
                .tint(when: .favorite, active: .positive)
        }
        let tree = MacHooWhen(.charging, otherwise: song.keyed("transport")) {
            MacHooText(.weatherLocation).keyed("location")
        }
        let requirements = try tree.validatedBindingRequirements()
        #expect(requirements.domains == [.systemEvents, .mediaRead, .weather])
        #expect(requirements.requiresMediaControl)
        let data = try JSONEncoder().encode(tree)
        #expect(try JSONDecoder().decode(MacHooViewNode.self, from: data) == tree)
        let replaced = try tree.applying(patches: [
            .init(targetNodeID: "location", replacement: MacHooText(.cpuPercentage)),
            .init(targetNodeID: "transport", replacement: MacHooImage(.activeAppIcon))
        ])
        let updated = try replaced.validatedBindingRequirements()
        #expect(updated.domains == [.systemEvents, .systemStats, .activeApp])
        #expect(!updated.requiresMediaControl)
        #expect(throws: MacHooUIValidationError.self) {

            try tree.applying(patches: [.init(targetNodeID: "transport", replacement: song.keyed("location"))])

        }

    }

    @Test("Every provider selector round-trips with closed status and action vocabulary")
    func roundTrip() throws {

        var nodes = MacHooTextSource.allCases.map { MacHooText($0) }
        nodes += MacHooImageSource.allCases.map { MacHooImage($0) }
        nodes += MacHooProgressSource.allCases.map { MacHooProgress($0) }
        nodes += MacHooSymbolSource.allCases.map { .binding(spec: .symbol(source: $0)) }
        nodes += MacHooNativeAction.allCases.map { .binding(spec: .action(command: $0, title: "Control")) }
        nodes += MacHooNativeToggle.allCases.map { .binding(spec: .toggle(control: $0, title: "Toggle")) }
        nodes += MacHooListSource.allCases.map { .binding(spec: .list(source: $0)) }
        for domain in MacHooBindingDomain.allCases {

            for state in MacHooBindingStatus.allCases {

                nodes.append(.divider.visible(when: .status(domain: domain, state: state)))

            }

        }
        for node in nodes {

            let bytes = try JSONEncoder().encode(node)
            let decoded = try JSONDecoder().decode(MacHooViewNode.self, from: bytes)
            #expect(decoded == node)
            #expect(try decoded.validatedBindingRequirements().domains.count == 1)

        }

        let arbitrary = Data(#"{"binding":{"spec":{"action":{"command":"openURL","title":"Open"}}}}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(MacHooViewNode.self, from: arbitrary) }

    }

    @Test("Rejects invalid shapes, invalid tokens, malformed values and virtual rows exceeding the shared budget")
    func invalidBindings() throws {

        let row = MacHooViewNode.binding(spec: .list(source: .devices, limit: 16))
        let invalid: [MacHooViewNode] = [
            .binding(spec: .when(condition: .charging)),
            .binding(spec: .enabled(condition: .playing), content: .divider, alternate: .divider),
            .binding(spec: .list(source: .calendar, limit: 0)),
            .binding(spec: .list(source: .queue, limit: 17)),
            .binding(spec: .action(command: .playPause, title: "  ")),
            .binding(spec: .toggle(control: .shuffle, title: String(repeating: "é", count: 65))),
            .binding(spec: .progress(source: .cpu), content: .divider),
            .binding(spec: .symbol(source: .weather, size: .nan)),
            .binding(spec: .symbol(source: .battery, color: .custom(hex: "yellow"))),
            MacHooImage(.activeAppIcon, size: .infinity),
            MacHooImage(.musicArtwork, cornerRadius: -1),
            MacHooText(.musicTitle, lineLimit: 0),
            MacHooText(.musicArtist, lineLimit: 21),
            .divider.tint(when: .playing, active: .custom(hex: "red")),
            .vstack(children: Array(repeating: row, count: 8)),
            .binding(spec: .when(condition: .favorite), content: .divider.keyed("k"), alternate: .divider.keyed("k"))
        ]
        for node in invalid {

            #expect(throws: MacHooUIValidationError.self) { try node.validateTree() }

        }
        try MacHooViewNode.vstack(children: Array(repeating: row, count: 7)).validateTree()

    }

}
