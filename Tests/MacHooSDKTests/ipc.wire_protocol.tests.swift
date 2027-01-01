import Darwin
import Foundation
import MacHooSDK
import Testing

/// Verifies `MacHooProtocolVersion` checks, `MacHooWireMessage` NDJSON codecs, and `MacHooURLRoute` parsing.
@Suite("Out-of-Process IPC Wire Protocol & URL Routes")
struct WireProtocolTests {

    // MARK: - Tests

    @Test("MacHooProtocolVersion parses strings and evaluates compatibility rules")
    func protocolVersionCompatibility() {

        let host = MacHooProtocolVersion(major: 1, minor: 2, patch: 0)

        // Clients may lag on minor or lead on patch, but a higher minor or different major risks
        // wire cases this host cannot decode; leading zeros are rejected per strict SemVer.
        #expect(MacHooProtocolVersion("1.0.0")?.isCompatible(with: host) == true)
        #expect(MacHooProtocolVersion("1.2.9")?.isCompatible(with: host) == true)
        #expect(MacHooProtocolVersion("1.3.0")?.isCompatible(with: host) == false)
        #expect(MacHooProtocolVersion("2.0.0")?.isCompatible(with: host) == false)
        #expect(MacHooProtocolVersion("0.9.0")?.isCompatible(with: host) == false)

        #expect(MacHooProtocolVersion("01.0.0") == nil)
        #expect(MacHooProtocolVersion("1.0") == nil)
        #expect(MacHooProtocolVersion("invalid") == nil)
        #expect(MacHooProtocolVersion(major: 1, minor: 0, patch: 0) < host)

    }

    @Test("All wire message payload types round-trip cleanly as tagged JSON and NDJSON")
    func wireMessagesRoundTrip() throws {

        let codec     = MacHooWireCodec(hostVersion: .current)
        // WARNING: `MacHooWireCodec` encodes dates with `.iso8601`, which truncates fractional
        // seconds. Using `Date()` here fails round-trip equality by sub-second drift, so pin to
        // a whole-second Unix timestamp.
        let fixedDate = Date(timeIntervalSince1970: 1_760_000_000)

        let activity = NotchActivity(
            id: "build",
            pluginID: "dev.example.ci",
            priority: .high,
            style: .live,
            state: .active,
            cameraCutoutLayout: .belowCamera,
            content: NotchContent(
                title: "Building App",
                subtitle: "Step 3 of 5",
                symbolName: "hammer",
                badgeText: "60%",
                progress: 0.6,
                accentHex: "#0A84FF",
                actions: [NotchContentAction(id: "cancel", title: "Cancel", role: .destructive)]
            ),
            metadata: ["branch": "main"],
            updatedAt: fixedDate
        )
        let upsertPayload = try ActivityUpsertPayload(activity: activity)

        let messages: [MacHooWireMessage] = [
            MacHooWireMessage(
                requestID: "req-1",
                sentAt: fixedDate,
                payload: .handshake(
                    HandshakePayload(
                        pluginID: "dev.example.ci",
                        clientName: "ci-agent",
                        clientVersion: "0.2.0",
                        requestedPermissions: [.ipc, .notifications]
                    )
                )
            ),
            MacHooWireMessage(
                requestID: "req-2",
                sentAt: fixedDate,
                payload: .activityUpsert(upsertPayload)
            ),
            MacHooWireMessage(
                requestID: "req-3",
                sentAt: fixedDate,
                payload: .activityDismiss(ActivityDismissPayload(pluginID: "dev.example.ci", activityID: "build"))
            ),
            MacHooWireMessage(
                requestID: "req-4",
                sentAt: fixedDate,
                payload: .pluginAction(
                    PluginActionPayload(
                        pluginID: "dev.example.ci",
                        actionID: "cancel",
                        activityID: "build",
                        parameters: ["force": "true"]
                    )
                )
            ),
            MacHooWireMessage(
                requestID: "req-5",
                sentAt: fixedDate,
                payload: .ack(WireAckPayload(inReplyTo: "req-2", accepted: true, message: "ok"))
            ),
            MacHooWireMessage(
                requestID: "req-6",
                sentAt: fixedDate,
                payload: .error(WireErrorPayload(inReplyTo: "req-4", code: .notFound, message: "No active build"))
            )
        ]

        for message in messages {

            try message.validate()
            let line    = try codec.encodeLine(message)
            let decoded = try codec.decode(line)

            // NDJSON framing requires a trailing LF (`0x0A`) so the socket line reader can split
            // frames cleanly across arbitrary `read()` chunk boundaries.
            #expect(line.last == 0x0A)
            #expect(decoded == message)

        }

        let jsonString    = try #require(String(data: try codec.encode(messages[1]), encoding: .utf8))
        let reconstructed = try upsertPayload.makeActivity(updatedAt: fixedDate)

        #expect(jsonString.contains("\"type\":\"activity.upsert\""))
        #expect(jsonString.contains("\"protocolVersion\":\"\(MacHooProtocolVersion.current)\""))
        #expect(reconstructed.qualifiedID == "dev.example.ci.build")
        #expect(reconstructed.content == activity.content)
        #expect(reconstructed.cameraCutoutLayout == .belowCamera)

    }

    @Test("Incompatible wire protocol version is rejected during decoding")
    func incompatibleWireVersionRejected() throws {

        let futureCodec = MacHooWireCodec(hostVersion: MacHooProtocolVersion(major: 2, minor: 0, patch: 0))
        let hostCodec   = MacHooWireCodec(hostVersion: MacHooProtocolVersion(major: 1, minor: 0, patch: 0))

        let futureMessage = MacHooWireMessage(
            protocolVersion: MacHooProtocolVersion(major: 2, minor: 0, patch: 0),
            requestID: "future-1",
            sentAt: Date(timeIntervalSince1970: 1_760_000_000),
            payload: .activityDismiss(ActivityDismissPayload(pluginID: "dev.example.cli"))
        )
        let data = try futureCodec.encode(futureMessage)

        #expect(
            throws: MacHooError.unsupportedProtocolVersion(
                received: MacHooProtocolVersion(major: 2, minor: 0, patch: 0),
                supported: MacHooProtocolVersion(major: 1, minor: 0, patch: 0)
            )
        ) {
            _ = try hostCodec.decode(data)
        }

        // Diagnostic escape hatch: bypassing version gating lets callers pull `requestID` off
        // an incompatible frame to send a correlated `.unsupportedVersion` error reply.
        let inspected = try hostCodec.decode(data, validateVersion: false)
        #expect(inspected.requestID == "future-1")

    }

    @Test("MacHooURLRoute builds and parses action and dismiss URLs cleanly")
    func urlRouteRoundTrip() throws {

        let actionRoute = MacHooURLRoute.action(
            PluginAction(
                pluginID: "dev.machoo.example.pomodoro",
                actionID: "setDuration",
                activityID: "session",
                parameters: ["minutes": "45"]
            )
        )

        let url = try actionRoute.makeURL()
        #expect(url.scheme == "machoo")
        #expect(try MacHooURLRoute.parse(url) == actionRoute)

        let customDismiss = MacHooURLRoute.dismiss(
            ActivityDismissPayload(pluginID: "dev.machoo.example.pomodoro", activityID: "session")
        )
        let customURL = try customDismiss.makeURL(scheme: "customhost")
        #expect(try MacHooURLRoute.parse(customURL, expectedScheme: "customhost") == customDismiss)

        #expect(throws: MacHooError.self) {
            _ = try MacHooURLRoute.parse(customURL, expectedScheme: "machoo")
        }

        // SAFETY: `?activity=` is reserved on the wire for `activityID`; letting arbitrary action
        // parameters reuse that key would silently spoof or collide with the target activity.
        let reservedParamRoute = MacHooURLRoute.action(
            PluginAction(
                pluginID: "dev.machoo.example.pomodoro",
                actionID: "toggle",
                parameters: ["activity": "conflict"]
            )
        )

        #expect(throws: MacHooError.self) {
            _ = try reservedParamRoute.makeURL()
        }

    }

    @Test("External client JSON payload matches documented wire schema")
    func externalClientJSONDecodesAndValidates() throws {

        // Hand-written JSON pins the cross-language wire contract (`type` tag, numeric priority,
        // ISO-8601 timestamp) so Swift-only `Codable` refactors cannot quietly break external clients.
        let json = """
        {
          "protocolVersion": "1.0.0",
          "requestID": "req-42",
          "sentAt": "2026-01-01T12:00:00Z",
          "type": "activity.upsert",
          "payload": {
            "activityID": "build",
            "pluginID": "dev.example.ci",
            "priority": 75,
            "style": "live",
            "state": "active",
            "cameraCutoutLayout": "belowCamera",
            "supportedTiers": ["compact", "banner", "expanded"],
            "metadata": { "branch": "main" },
            "content": {
              "title": "Building Project",
              "subtitle": "Step 3 of 5",
              "symbolName": "hammer",
              "badgeText": "60%",
              "progress": 0.6,
              "actions": [
                { "id": "cancel", "title": "Cancel", "role": "destructive" }
              ]
            }
          }
        }
        """

        let codec   = MacHooWireCodec()
        let message = try codec.decode(Data(json.utf8))
        try message.validate()

        guard case .activityUpsert(let upsert) = message.payload else {

            Issue.record("Expected activity.upsert payload.")

            return

        }

        let activity = try upsert.makeActivity()
        #expect(activity.priority == .high)
        #expect(activity.cameraCutoutLayout == .belowCamera)
        #expect(activity.content?.progress == 0.6)

    }

    @Test("MacHooIPCClient surfaces legacy uncorrelated unsupportedVersion errors immediately without timing out")
    @MainActor
    func clientSurfacesUncorrelatedUnsupportedVersionImmediately() async throws {

        let socketURL = URL(fileURLWithPath: "/tmp/mh-uncorr-\(UUID().uuidString.prefix(8)).sock")
        defer { try? FileManager.default.removeItem(at: socketURL) }

        let listenFD = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        try #require(listenFD >= 0)
        defer { Darwin.close(listenFD) }

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let pathBytes = socketURL.path.utf8CString
        try #require(pathBytes.count <= MemoryLayout.size(ofValue: addr.sun_path))
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            for i in 0..<pathBytes.count {
                raw[i] = UInt8(bitPattern: pathBytes[i])
            }
        }
        let bindRC = withUnsafePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listenFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        try #require(bindRC == 0)
        try #require(Darwin.listen(listenFD, 4) == 0)

        let legacy16 = MacHooProtocolVersion(major: 1, minor: 6, patch: 0)
        let legacyCodec = MacHooWireCodec(hostVersion: legacy16)

        // Minimal legacy host peer: responds to the first request with an uncorrelated
        // `.invalidPayload` warning followed by a real `.ack` (negative control), then responds
        // to the second request with a legacy uncorrelated `.unsupportedVersion` error.
        let serverTask = Task.detached { () throws -> Void in

            let clientFD = Darwin.accept(listenFD, nil, nil)
            guard clientFD >= 0 else { return }
            defer { Darwin.close(clientFD) }
            var noSigPipe: Int32 = 1
            _ = Darwin.setsockopt(
                clientFD,
                SOL_SOCKET,
                SO_NOSIGPIPE,
                &noSigPipe,
                socklen_t(MemoryLayout<Int32>.size)
            )

            func readLine() -> Data? {
                var acc = Data()
                var byte: UInt8 = 0
                while true {
                    let n = Darwin.read(clientFD, &byte, 1)
                    if n <= 0 { return acc.isEmpty ? nil : acc }
                    if byte == 0x0A { return acc }
                    acc.append(byte)
                }
            }

            func writeLine(_ data: Data) {
                data.withUnsafeBytes { raw in
                    guard let base = raw.baseAddress else { return }
                    var sent = 0
                    while sent < raw.count {
                        let n = Darwin.write(clientFD, base.advanced(by: sent), raw.count - sent)
                        if n <= 0 { break }
                        sent += n
                    }
                }
            }

            // 1. Negative control: uncorrelated `.invalidPayload` must NOT abort pending request;
            //    correlated `.ack` resolves it.
            if let firstLine = readLine(),
               let req1 = try? legacyCodec.decode(firstLine, validateVersion: false)
            {
                let strayInvalid = MacHooWireMessage(
                    protocolVersion: legacy16,
                    payload: .error(WireErrorPayload(inReplyTo: nil, code: .invalidPayload, message: "stray warning"))
                )
                let okAck = MacHooWireMessage(
                    protocolVersion: legacy16,
                    payload: .ack(WireAckPayload(inReplyTo: req1.requestID, accepted: true))
                )
                if let d1 = try? legacyCodec.encodeLine(strayInvalid) { writeLine(d1) }
                if let d2 = try? legacyCodec.encodeLine(okAck) { writeLine(d2) }
            }

            // 2. Positive check: uncorrelated `.unsupportedVersion` resolves pending request immediately.
            if readLine() != nil {
                let unsupported = MacHooWireMessage(
                    protocolVersion: legacy16,
                    payload: .error(
                        WireErrorPayload(
                            inReplyTo: nil,
                            code: .unsupportedVersion,
                            message: "Unsupported wire protocol version 1.8.0 (host supports 1.6.0)."
                        )
                    )
                )
                if let d = try? legacyCodec.encodeLine(unsupported) { writeLine(d) }
            }

        }

        let client = MacHooIPCClient(socketURL: socketURL)
        try client.connect()
        defer { client.disconnect() }

        // 1. Stray uncorrelated `.invalidPayload` leaves request waiting for its correlated `.ack`.
        let ackReply = try await client.sendRequest(
            MacHooWireMessage(payload: .activityDismiss(ActivityDismissPayload(pluginID: "dev.example.compat"))),
            timeoutSeconds: 2
        )
        guard case .ack(let ack) = ackReply.payload else {
            Issue.record("Expected correlated ack after stray invalidPayload, got \(ackReply.payload)")
            return
        }
        #expect(ack.accepted)

        // 2. Uncorrelated `.unsupportedVersion` resolves immediately (well under timeout) with diagnostic.
        let started = ContinuousClock.now
        let handshake = HandshakePayload(
            pluginID: "dev.example.compat",
            clientName: "Compat",
            clientVersion: "2.2.0",
            requestedPermissions: []
        )
        let versionReply = try await client.sendRequest(
            MacHooWireMessage(payload: .handshake(handshake)),
            timeoutSeconds: 5
        )
        let elapsed = ContinuousClock.now - started
        guard case .error(let err) = versionReply.payload else {
            Issue.record("Expected unsupportedVersion error, got \(versionReply.payload)")
            return
        }
        #expect(err.inReplyTo == nil)
        #expect(err.code == .unsupportedVersion)
        #expect(err.message.contains("1.8.0"))
        #expect(err.message.contains("1.6.0"))
        #expect(elapsed < .seconds(2))

        _ = try? await serverTask.value

    }

}
