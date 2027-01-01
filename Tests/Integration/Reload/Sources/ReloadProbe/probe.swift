import Darwin
import Foundation
import MacHooSDK
import Shared

private let label = "initial"

@main
@MainActor
struct ProbeMain {

    static func main() async throws {

        if CommandLine.arguments.contains("--server") {

            let server = MacHooIPCServer(socketURL: MacHooSDK.defaultSocketURL)
            try server.start()
            defer { server.stop() }
            while !Task.isCancelled {

                try await Task.sleep(for: .seconds(60), tolerance: .seconds(6))

            }
            return

        }
        if CommandLine.arguments.contains("--sleep-service") {

            do {

                try await SleepServiceProbe.run()

            } catch {

                SleepServiceProbe.recordError("\(error)")
                exit(1)

            }
            return

        }
        if CommandLine.arguments.contains("--network-service") {

            do {

                try await NetworkServiceProbe.run()

            } catch {

                NetworkServiceProbe.recordError("\(error)")
                exit(1)

            }
            return

        }
        if CommandLine.arguments.contains("--settings-seed") {

            do {

                try SettingsWorkflowProbe.seedLegacyV0()

            } catch {

                SettingsWorkflowProbe.recordError("\(error)")
                exit(1)

            }
            return

        }
        if CommandLine.arguments.contains("--settings-workflow") {

            do {

                try await SettingsWorkflowProbe.run()

            } catch {

                SettingsWorkflowProbe.recordError("\(error)")
                exit(1)

            }
            return

        }
        if CommandLine.arguments.contains("--power") {

            let manifest = PluginManifest(
                id: "dev.machoo.test.power", name: "Power", version: "1.0.0", summary: "Live power probe",
                category: .system, symbolName: "battery.100", requiredPermissions: [.ipc, .systemEvents, .expandedPanel]
            )
            let feature = MacHooFeature(manifest: manifest) { services in

                let state = services.battery
                let reading: SystemBatterySnapshot
                if let initial = state.current { reading = initial }
                else { reading = try await state.changes.compactMap { $0 }.wait(timeout: .seconds(5)) }
                if let report = ProcessInfo.processInfo.environment["MACHOO_POWER_SNAPSHOT"] {

                    try JSONEncoder().encode(reading).write(to: URL(fileURLWithPath: report), options: .atomic)
                    try await services.show(
                        .expandedPanel, id: "live", title: "Power",
                        node: .binding(spec: .text(source: .batteryPercentage))
                    )

                }
                try await services.show(
                    .expandedPanel, id: "charge", title: "Battery", node: .text(value: "\(reading.percentage)%")
                )

            }
            try await MacHooOutOfProcessRunner(plugin: feature).runUntilStopped()
            return

        }
        if CommandLine.arguments.contains("--waiting") {

            let manifest = PluginManifest(
                id: "dev.machoo.test.waiting", name: "Waiting", version: "1.0.0", summary: "Pending activation",
                category: .system, symbolName: "bolt", requiredPermissions: [.ipc, .systemEvents]
            )
            let feature = MacHooFeature(manifest: manifest) { services in

                FileHandle.standardError.write(Data("waiting for power\n".utf8))
                _ = try await services.battery.changes.wait()

            }
            do {

                try await MacHooOutOfProcessRunner(plugin: feature).runUntilStopped()

            } catch is CancellationError {

                FileHandle.standardError.write(Data("activation cancelled\n".utf8))

            }
            return

        }
        let sibling            = CommandLine.arguments.contains("--sibling")
        let checkpointRecovery = CommandLine.arguments.contains("--checkpoint-recovery")
        let plugin             = ReloadProbe(sibling: sibling)
        if CommandLine.arguments.contains("--reject-ready") {

            let runner = MacHooOutOfProcessRunner(plugin: plugin, checkpointRecovery: true)
            do {

                try await runner.start()
                await runner.stop()
                throw MacHooServiceError.unavailable

            } catch let error as CocoaError where error.code == .fileWriteFileExists {

                return

            }

        }
        try await MacHooOutOfProcessRunner(
            plugin: plugin,
            checkpointRecovery: checkpointRecovery
        ).runUntilStopped()

    }

}

@MainActor
private final class ReloadProbe: MacHooPlugin {

    let manifest: PluginManifest
    var restored = false
    var value = 0

    init(sibling: Bool) {

        manifest = PluginManifest(
            id: sibling ? "dev.machoo.test.sibling" : "dev.machoo.test.reload",
            name: "Reload", version: "1.0.0", summary: "Reload probe",
            category: .utilities, symbolName: "bolt", requiredPermissions: [.ipc, .expandedPanel]
        )

    }

    func activate(in context: any MacHooHostContext) async throws {

        if label == "reject" { throw MacHooServiceError.unavailable }
        value = 41
        try await publish(in: context)
        record("activated")

    }

    func captureReloadState() -> Data? { Data([UInt8(value + 1)]) }

    func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

        if restored { record("duplicate") }
        restored = true
        value = Int(data.first ?? 0)
        do {

            try await publish(in: context)

        } catch {

            record("publishFailed")
            return

        }
        record("restored")

    }

    func deactivate() async { record("stopped") }

    private func publish(in context: any MacHooHostContext) async throws {

        let panel = SurfaceUpsertPayload(
            pluginID: manifest.id, surfaceID: "value", kind: .expandedPanel, title: "Reload",
            node: .text(value: "\(label) · \(sharedValue) · \(value)")
        )
        try await context.capabilities.surfaces.publishSurface(panel)

    }

    private func record(_ name: String) {

        let pid = ProcessInfo.processInfo.processIdentifier
        let text = "\(name) \(pid) \(label) \(sharedValue) \(value) \(Date.now.timeIntervalSince1970)\n"
        FileHandle.standardError.write(Data(text.utf8))

    }

}

@MainActor
private enum SleepServiceProbe {

    private struct ProbeFailure: Error, CustomStringConvertible { let description: String }

    private static let pluginID = "dev.machoo.test.sleep"
    private static let waitTimeout: Duration = .seconds(10)

    static func run() async throws {

        let env = ProcessInfo.processInfo.environment
        guard let socketPath = env["MACHOO_IPC_SOCKET"], !socketPath.isEmpty else {

            throw ProbeFailure(description: "MACHOO_IPC_SOCKET is required for --sleep-service.")

        }
        let readyPath = env["MACHOO_READY_FILE"].flatMap { $0.isEmpty ? nil : $0 }
        guard let probeDirPath = env["MACHOO_SLEEP_PROBE_DIR"], !probeDirPath.isEmpty else {

            throw ProbeFailure(description: "MACHOO_SLEEP_PROBE_DIR is required for --sleep-service.")

        }
        let probeDir = try validateOwnedDirectory(probeDirPath)

        guard let reason = env["MACHOO_SLEEP_REASON"], isValidReasonToken(reason) else {

            throw ProbeFailure(
                description: "MACHOO_SLEEP_REASON must be 1...80 printable ASCII characters with no leading/trailing spaces."
            )

        }

        let manifest = PluginManifest(
            id: pluginID,
            name: "SleepServiceProbe",
            version: "1.0.0",
            summary: "Host-coordinated sleep assertion lifecycle probe",
            category: .system,
            symbolName: "bolt",
            requiredPermissions: [.ipc, .sleepAssertion]
        )
        let feature = MacHooFeature(manifest: manifest) { _ in }
        let runner  = MacHooOutOfProcessRunner(
            plugin: feature,
            socketURL: URL(fileURLWithPath: socketPath)
        )

        var cleanDisconnect = false
        defer {

            if !cleanDisconnect {

                runner.client.disconnect()

            }

        }

        try await runner.start()
        if let readyPath, !FileManager.default.isReadableFile(atPath: readyPath) {

            throw ProbeFailure(description: "MACHOO_READY_FILE was not written on start().")

        }
        guard let services = feature.services else {

            throw ProbeFailure(description: "MacHooServices unavailable after ready.")

        }

        // Wait for initial .sleepAssertion grant if the host applies it right after process launch.
        if services.status(for: .sleepAssertion) != .granted {

            _ = try await services.permission(.sleepAssertion).changes
                .filter { $0 == .granted }
                .wait(timeout: waitTimeout)

        }

        // Stage 1: Verify initial nil snapshot and subscribe BEFORE issuing any action.
        let initialState = services.power.sleepAssertion
        guard initialState.current == nil, services.power.activeSleepAssertion == nil else {

            throw ProbeFailure(description: "Expected initial sleepAssertion state to be nil.")

        }

        var events: [SleepAssertionState?] = []
        try writeJSON(
            ["initialActive": false, "eventCount": events.count, "permission": "granted"],
            to: probeDir.appending(path: "stage-1-ready.json")
        )
        try await waitForTrigger("go-scoped", in: probeDir)
        let scoped = Task { @MainActor in

            try await services.power.withSleepAssertion(id: "scoped", mode: .system, reason: reason) {

                try writeJSON(["held": initialState.current?.assertionID == "scoped"],
                              to: probeDir.appending(path: "stage-scoped.json"))
                try await Task.sleep(for: waitTimeout)

            }

        }
        defer { scoped.cancel() }
        try await waitForTrigger("go-cancel", in: probeDir)
        scoped.cancel()
        do {

            try await scoped.value
            throw ProbeFailure(description: "Scoped assertion did not propagate cancellation.")

        } catch is CancellationError {

            try writeJSON(["active": initialState.current != nil], to: probeDir.appending(path: "stage-cancelled.json"))

        }
        let sub1 = initialState.changes.connect { events.append($0) }
        defer { sub1.disconnect() }
        try await waitForTrigger("go-acquire-1", in: probeDir)

        // Stage 2: Acquire lease-1 (.system, expiresAt: nil) and require host-assigned future expiry.
        let before1 = Date()
        let countBefore1 = events.count
        try await services.power.preventSleep(id: "lease-1", mode: .system, reason: reason, expiresAt: nil)
        let acquired1: SleepAssertionState = try await waitForMatchingEvent(
            afterIndex: countBefore1, in: { events }
        ) { next in

            guard let next,
                  next.assertionID == "lease-1",
                  next.mode == .system,
                  next.reason == reason,
                  let expiry = next.expiresAt,
                  expiry > before1
            else { return nil }
            return next
        }
        guard services.power.sleepAssertion.current == acquired1 else {

            throw ProbeFailure(description: "sleepAssertion.current did not match authoritative lease-1.")

        }
        try writeJSON(
            [
                "assertionID": acquired1.assertionID,
                "mode": acquired1.mode.rawValue,
                "reason": acquired1.reason,
                "expiresAtEpoch": acquired1.expiresAt?.timeIntervalSince1970 ?? 0,
                "eventCount": events.count
            ],
            to: probeDir.appending(path: "stage-2-acquired.json")
        )
        try await waitForTrigger("go-release-1", in: probeDir)

        // Stage 3: Explicit allowSleep release and require host-pushed nil event.
        let countBeforeRelease = events.count
        try await services.power.allowSleep(id: "lease-1")
        _ = try await waitForMatchingEvent(afterIndex: countBeforeRelease, in: { events }) { next in
            next == nil ? true : nil
        }
        guard services.power.sleepAssertion.current == nil, services.power.activeSleepAssertion == nil else {

            throw ProbeFailure(description: "sleepAssertion.current remained non-nil after release.")

        }
        try writeJSON(
            ["active": false, "eventCount": events.count],
            to: probeDir.appending(path: "stage-3-released.json")
        )
        try await waitForTrigger("go-reacquire-2", in: probeDir)

        // Stage 4: Re-acquire lease-2 (.system, nil expiry), wait for host-assigned future expiry, then host revokes.
        let before2 = Date()
        let countBefore2 = events.count
        try await services.power.preventSleep(id: "lease-2", mode: .system, reason: reason, expiresAt: nil)
        let acquired2: SleepAssertionState = try await waitForMatchingEvent(
            afterIndex: countBefore2, in: { events }
        ) { next in

            guard let next,
                  next.assertionID == "lease-2",
                  next.mode == .system,
                  next.reason == reason,
                  let expiry = next.expiresAt,
                  expiry > before2
            else { return nil }
            return next
        }
        guard services.power.sleepAssertion.current == acquired2 else {

            throw ProbeFailure(description: "sleepAssertion.current did not match authoritative lease-2.")

        }
        let pending = Task { @MainActor in

            try await initialState.changes.wait(timeout: waitTimeout)

        }
        defer { pending.cancel() }
        await Task.yield()
        try writeJSON(
            [
                "assertionID": acquired2.assertionID,
                "mode": acquired2.mode.rawValue,
                "reason": acquired2.reason,
                "expiresAtEpoch": acquired2.expiresAt?.timeIntervalSince1970 ?? 0,
                "eventCount": events.count
            ],
            to: probeDir.appending(path: "stage-4-reacquired.json")
        )

        // Wait for host partial revocation of .sleepAssertion.
        if services.status(for: .sleepAssertion) != .denied {

            _ = try await services.permission(.sleepAssertion).changes
                .filter { $0 == .denied }
                .wait(timeout: waitTimeout)

        }
        guard services.power.sleepAssertion.current == nil,
              services.power.activeSleepAssertion == nil,
              initialState.current == nil
        else {

            throw ProbeFailure(description: "sleepAssertion state did not clear on revocation.")

        }
        do {

            _ = try await pending.value
            throw ProbeFailure(description: "Revocation delivered data to a pending service wait.")

        } catch is CancellationError {

            // The revoked permission domain must cancel its pending wait before re-grant.

        }
        var deniedPreventSleep = false
        do {

            try await services.power.preventSleep(id: "lease-denied", mode: .system, reason: reason, expiresAt: nil)

        } catch MacHooServiceError.denied(.sleepAssertion) {

            deniedPreventSleep = true

        }
        guard deniedPreventSleep else {

            throw ProbeFailure(description: "preventSleep did not fail with .denied(.sleepAssertion) after revocation.")

        }
        try writeJSON(
            ["status": "denied", "active": false, "deniedPreventSleep": true, "waitCancelled": true],
            to: probeDir.appending(path: "stage-5-revoked.json")
        )

        // Stage 5: Wait for host re-grant, bind fresh state in new domain lifetime, acquire lease-3, wait for disconnect.
        if services.status(for: .sleepAssertion) != .granted {

            _ = try await services.permission(.sleepAssertion).changes
                .filter { $0 == .granted }
                .wait(timeout: waitTimeout)

        }
        let regrantedState = services.power.sleepAssertion
        guard regrantedState.current == nil else {

            throw ProbeFailure(description: "Expected nil sleepAssertion state immediately after re-grant.")

        }
        var regrantedEvents: [SleepAssertionState?] = []
        let sub2 = regrantedState.changes.connect { regrantedEvents.append($0) }
        defer { sub2.disconnect() }

        let before3 = Date()
        let countBefore3 = regrantedEvents.count
        try await services.power.preventSleep(id: "lease-3", mode: .system, reason: reason, expiresAt: nil)
        let acquired3: SleepAssertionState = try await waitForMatchingEvent(
            afterIndex: countBefore3, in: { regrantedEvents }
        ) { next in

            guard let next,
                  next.assertionID == "lease-3",
                  next.mode == .system,
                  next.reason == reason,
                  let expiry = next.expiresAt,
                  expiry > before3
            else { return nil }
            return next
        }
        guard regrantedState.current == acquired3, events.count == 3, initialState.current == nil else {

            throw ProbeFailure(description: "Re-granted sleepAssertion.current did not match lease-3.")

        }
        try writeJSON(
            [
                "assertionID": acquired3.assertionID,
                "mode": acquired3.mode.rawValue,
                "reason": acquired3.reason,
                "expiresAtEpoch": acquired3.expiresAt?.timeIntervalSince1970 ?? 0,
                "eventCount": regrantedEvents.count
            ],
            to: probeDir.appending(path: "stage-6-regranted-acquired.json")
        )
        try await waitForTrigger("go-disconnect", in: probeDir)

        // Leave lease-3 active so the host must reclaim the assertion on disconnect.
        try writeJSON(["disconnecting": true], to: probeDir.appending(path: "stage-7-disconnecting.json"))
        cleanDisconnect = true
        await runner.stop()

    }

    static func recordError(_ message: String) {

        FileHandle.standardError.write(Data("SleepServiceProbe failed: \(message)\n".utf8))
        if let dir = ProcessInfo.processInfo.environment["MACHOO_SLEEP_PROBE_DIR"],
           let validated = try? validateOwnedDirectory(dir)
        {

            try? Data(message.utf8).write(to: validated.appending(path: "error.txt"), options: .atomic)

        }

    }

    private static func validateOwnedDirectory(_ path: String) throws -> URL {

        var trimmed = path
        while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
        var info = stat()
        guard lstat(trimmed, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == geteuid()
        else {

            throw ProbeFailure(description: "MACHOO_SLEEP_PROBE_DIR must be an existing user-owned non-symlink directory.")

        }
        return URL(fileURLWithPath: trimmed, isDirectory: true)

    }

    private static func isValidReasonToken(_ reason: String) -> Bool {

        guard !reason.isEmpty,
              reason.count <= 80,
              reason == reason.trimmingCharacters(in: .whitespacesAndNewlines)
        else { return false }
        return reason.utf8.allSatisfy { $0 >= 0x20 && $0 <= 0x7E }

    }

    private static func writeJSON(_ object: [String: Any], to url: URL) throws {

        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        try data.write(to: url, options: .atomic)

    }

    private static func waitForTrigger(_ name: String, in directory: URL) async throws {

        let trigger = directory.appending(path: name)
        let deadline = ContinuousClock.now + waitTimeout
        while !FileManager.default.fileExists(atPath: trigger.path) {

            if ContinuousClock.now >= deadline {

                throw ProbeFailure(description: "Timed out waiting for host trigger '\(name)'.")

            }
            try await Task.sleep(for: .milliseconds(20), tolerance: .milliseconds(5))

        }

    }

    private static func waitForMatchingEvent<T>(
        afterIndex index: Int,
        in source: @MainActor () -> [SleepAssertionState?],
        match: (SleepAssertionState?) -> T?
    ) async throws -> T {

        let deadline = ContinuousClock.now + waitTimeout
        while ContinuousClock.now < deadline {

            let snapshot = source()
            if snapshot.count > index {

                for entry in snapshot[index...] {

                    if let matched = match(entry) { return matched }

                }

            }
            try await Task.sleep(for: .milliseconds(10), tolerance: .milliseconds(2))

        }
        throw ProbeFailure(description: "Timed out waiting for matching authoritative sleepAssertionChanged event.")

    }

}

@MainActor
private enum NetworkServiceProbe {

    private struct ProbeFailure: Error, CustomStringConvertible {

        let description: String

    }

    private static let waitTimeout: Duration = .seconds(10)

    static func run() async throws {

        let env = ProcessInfo.processInfo.environment
        guard let socketPath = env["MACHOO_IPC_SOCKET"], !socketPath.isEmpty else {

            throw ProbeFailure(description: "MACHOO_IPC_SOCKET is required.")

        }
        guard let rawDir = env["MACHOO_DATA_DIR"] ?? env["MACHOO_NETWORK_PROBE_DIR"], !rawDir.isEmpty else {

            throw ProbeFailure(description: "MACHOO_DATA_DIR or MACHOO_NETWORK_PROBE_DIR is required.")

        }
        let probeDir = try validateOwnedDirectory(rawDir)
        let port = try parseLoopbackPort(from: CommandLine.arguments)
        let manifest = PluginManifest(
            id: "dev.machoo.test.network-service",
            name: "Network Service Probe",
            version: "1.0.0",
            summary: "Verifies live network snapshots, Seatbelt enforcement, display sleep/wake, and reconnect",
            category: .system,
            symbolName: "network",
            requiredPermissions: [.ipc, .network, .systemEvents]
        )

        let feature1 = MacHooFeature(manifest: manifest) { _ in }
        let runner1  = MacHooOutOfProcessRunner(plugin: feature1, socketURL: URL(fileURLWithPath: socketPath))
        var cleanStop1 = false
        defer {

            if !cleanStop1 { runner1.client.disconnect() }

        }

        try await runner1.start()
        guard let services1 = feature1.services else {

            throw ProbeFailure(description: "MacHooServices unavailable after ready.")

        }

        let networkStatus = services1.status(for: .network)
        if networkStatus == .denied {

            // Offline respawn path after live `.network` revocation: confirm zero network snapshot and kernel EPERM.
            try await Task.sleep(for: .milliseconds(150), tolerance: .milliseconds(25))
            let tcp = probeLoopbackTCP(port: port)
            try writeSandboxJSON(
                [
                    "pid": Int(getpid()),
                    "networkPermission": "denied",
                    "networkCurrentNil": services1.connectivity.current == nil,
                    "inetConnect": tcp.connected,
                    "inetErrno": Int(tcp.errorCode),
                ],
                to: probeDir.appending(path: "stage-4-offline.json")
            )
            try await waitForTrigger("go-teardown", in: probeDir)
            cleanStop1 = true
            await runner1.stop()
            return

        }

        if networkStatus != .granted {

            _ = try await services1.permission(.network).changes
                .filter { $0 == .granted }
                .wait(timeout: waitTimeout)

        }

        let initialSnapshot = try await awaitNetworkSnapshot(services: services1)
        let tcp1            = probeLoopbackTCP(port: port)

        var sleepEvents: [Bool] = []
        let sleepSub = services1.power.displayAsleep.changes.compactMap { $0 }.connect { sleepEvents.append($0) }
        defer { sleepSub.disconnect() }

        var networkEvents: [NetworkStatusSnapshot] = []
        // Observe the raw capability signal so an unchanged post-wake NWPathMonitor reading is still counted.
        let netSub = runner1.capabilities.onNetworkChanged.connect { networkEvents.append($0) }
        defer { netSub.disconnect() }
        let netBeforeWake = networkEvents.count

        try writeSandboxJSON(
            [
                "pid": Int(getpid()),
                "networkPermission": "granted",
                "inetConnect": tcp1.connected,
                "inetErrno": Int(tcp1.errorCode),
                "isOnline": initialSnapshot.isOnline,
                "interfaceKind": initialSnapshot.interfaceKind.rawValue,
                "hasInternetReachability": initialSnapshot.hasInternetReachability,
                "isExpensive": initialSnapshot.isExpensive,
            ],
            to: probeDir.appending(path: "stage-1-online.json")
        )

        try await waitForTrigger("go-sleep-wake", in: probeDir)
        try await waitUntil { sleepEvents.contains(true) && sleepEvents.last == false }
        try await waitUntil { networkEvents.count > netBeforeWake }
        let wakeSnapshot = try requireSnapshot(networkEvents.last)
        guard services1.connectivity.current == wakeSnapshot else {

            throw ProbeFailure(description: "services.connectivity.current diverged from post-wake snapshot.")

        }
        try writeSandboxJSON(
            [
                "pid": Int(getpid()),
                "observedSleep": sleepEvents.contains(true),
                "finalAsleep": sleepEvents.last ?? true,
                "wakeInterfaceKind": wakeSnapshot.interfaceKind.rawValue,
                "wakeIsOnline": wakeSnapshot.isOnline,
            ],
            to: probeDir.appending(path: "stage-2-sleep-wake.json")
        )

        try await waitForTrigger("go-reconnect", in: probeDir)
        sleepSub.disconnect()
        netSub.disconnect()
        cleanStop1 = true
        await runner1.stop()

        let feature2 = MacHooFeature(manifest: manifest) { _ in }
        let runner2  = MacHooOutOfProcessRunner(plugin: feature2, socketURL: URL(fileURLWithPath: socketPath))
        var cleanStop2 = false
        defer {

            if !cleanStop2 { runner2.client.disconnect() }

        }

        try await runner2.start()
        guard let services2 = feature2.services else {

            throw ProbeFailure(description: "MacHooServices unavailable after reconnect.")

        }
        let reconnectedSnapshot = try await awaitNetworkSnapshot(services: services2)
        let tcp2                = probeLoopbackTCP(port: port)
        try writeSandboxJSON(
            [
                "pid": Int(getpid()),
                "reconnected": true,
                "inetConnect": tcp2.connected,
                "inetErrno": Int(tcp2.errorCode),
                "isOnline": reconnectedSnapshot.isOnline,
                "interfaceKind": reconnectedSnapshot.interfaceKind.rawValue,
            ],
            to: probeDir.appending(path: "stage-3-reconnected.json")
        )

        // Remain alive cleanly until the host revokes `.network` and respawns under an offline sandbox.
        while !Task.isCancelled {

            try await Task.sleep(for: .seconds(1), tolerance: .milliseconds(100))

        }
        cleanStop2 = true
        await runner2.stop()

    }

    static func recordError(_ message: String) {

        FileHandle.standardError.write(Data("NetworkServiceProbe failed: \(message)\n".utf8))
        let env = ProcessInfo.processInfo.environment
        if let dir = env["MACHOO_DATA_DIR"] ?? env["MACHOO_NETWORK_PROBE_DIR"],
           let validated = try? validateOwnedDirectory(dir)
        {

            let url = validated.appending(path: "network-error.txt")
            try? Data(message.utf8).write(to: url)

        }

    }

    private static func parseLoopbackPort(from arguments: [String]) throws -> UInt16 {

        guard let idx = arguments.firstIndex(of: "--network-service"),
              idx + 1 < arguments.count,
              let port = UInt16(arguments[idx + 1]),
              port > 0
        else {

            throw ProbeFailure(description: "Expected a valid port argument after --network-service.")

        }
        return port

    }

    private static func awaitNetworkSnapshot(services: MacHooServices) async throws -> NetworkStatusSnapshot {

        if let current = services.connectivity.current { return current }
        return try await services.connectivity.changes.wait(timeout: waitTimeout)

    }

    private static func requireSnapshot(_ snapshot: NetworkStatusSnapshot?) throws -> NetworkStatusSnapshot {

        guard let snapshot else { throw ProbeFailure(description: "Missing network snapshot after wake.") }
        return snapshot

    }

    private static func probeLoopbackTCP(port: UInt16) -> (connected: Bool, errorCode: Int32) {

        let fd = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        guard fd >= 0 else { return (false, errno) }
        defer { Darwin.close(fd) }

        var addr = sockaddr_in()
        addr.sin_len    = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port   = port.bigEndian
        _ = "127.0.0.1".withCString { inet_pton(AF_INET, $0, &addr.sin_addr) }

        let rc = withUnsafePointer(to: &addr) { ptr in

            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {

                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))

            }

        }
        return rc == 0 ? (true, 0) : (false, errno)

    }

    private static func validateOwnedDirectory(_ path: String) throws -> URL {

        var trimmed = path
        while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
        var info = stat()
        guard lstat(trimmed, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == geteuid()
        else {

            throw ProbeFailure(description: "Probe directory must be an existing user-owned non-symlink directory.")

        }
        return URL(fileURLWithPath: trimmed, isDirectory: true)

    }

    // Write via a same-directory temporary file and rename(2) so Seatbelt never blocks item-replacement temp paths.
    private static func writeSandboxJSON(_ object: [String: Any], to url: URL) throws {

        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let tmp  = url.appendingPathExtension("tmp.\(getpid())")
        try data.write(to: tmp)
        guard Darwin.rename(tmp.path, url.path) == 0 else {

            let code = errno
            try? FileManager.default.removeItem(at: tmp)
            throw ProbeFailure(description: "rename failed with errno \(code).")

        }

    }

    private static func waitForTrigger(_ name: String, in directory: URL) async throws {

        let trigger  = directory.appending(path: name)
        let deadline = ContinuousClock.now + waitTimeout
        while !FileManager.default.fileExists(atPath: trigger.path) {

            if ContinuousClock.now >= deadline {

                throw ProbeFailure(description: "Timed out waiting for host trigger '\(name)'.")

            }
            try await Task.sleep(for: .milliseconds(20), tolerance: .milliseconds(5))

        }

    }

    private static func waitUntil(_ condition: @MainActor () -> Bool) async throws {

        let deadline = ContinuousClock.now + waitTimeout
        while !condition() {

            if ContinuousClock.now >= deadline {

                throw ProbeFailure(description: "Timed out waiting for expected runtime transition.")

            }
            try await Task.sleep(for: .milliseconds(10), tolerance: .milliseconds(2))

        }

    }

}

@MainActor
private enum SettingsWorkflowProbe {

    private struct ProbeFailure: Error, CustomStringConvertible {

        let description: String

    }

    private enum InjectedAbort: Error {

        case migrationFailed

    }

    private struct WorkflowPrefs: Sendable, Equatable {

        var enabled: Bool = true
        var label: String = "Default"
        var minutes: Int  = 25

    }

    nonisolated private static let pluginID = "dev.machoo.test.settings-workflow"
    nonisolated private static let localKey = "local_note"

    private static func makeSchema() throws -> SettingsFormSchema<WorkflowPrefs> {

        try SettingsFormSchema<WorkflowPrefs>(
            surfaceID: "settings.workflow",
            title: "Workflow Settings",
            defaults: WorkflowPrefs(),
            validateState: { prefs in

                if prefs.enabled && prefs.minutes < 15 {

                    return "Enabled sessions need at least 15 minutes."

                }
                return nil

            }
        ) {

            SettingsSection(id: "general", title: "General") {

                SettingsField.toggle(key: "enabled", title: "Workflow Enabled", binding: \.enabled)
                SettingsField.text(
                    key: "label",
                    title: "Workflow Label",
                    binding: \.label,
                    validation: .nonEmpty(maxLength: 64)
                )
                SettingsField.slider(
                    key: "minutes",
                    title: "Workflow Minutes",
                    binding: \.minutes,
                    in: 5...90,
                    step: 5
                )

            }

        }

    }

    private static func v1Migrations() -> [PluginStorageMigration] {

        [
            PluginStorageMigration(targetVersion: 1, summary: "Upgrade legacy v0 settings keys") { tx in

                if let label: String = try tx.value(forKey: "legacy_label") {

                    try tx.set(label, forKey: "label")
                    try tx.removeValue(forKey: "legacy_label")

                }
                if let legacyMinutes: Int = try tx.value(forKey: "legacy_minutes") {

                    let clamped = min(max(legacyMinutes, 5), 90)
                    let snapped = ((clamped + 4) / 5) * 5
                    try tx.set(snapped, forKey: "minutes")
                    try tx.removeValue(forKey: "legacy_minutes")

                }

            },
        ]

    }

    @MainActor
    private final class WorkflowPlugin: MacHooPlugin {

        let manifest = PluginManifest(
            id: SettingsWorkflowProbe.pluginID,
            name: "Settings Workflow Probe",
            version: "1.0.0",
            summary: "Verifies host SettingsForm UI, migration, validation, failed write rollback, and restart",
            category: .system,
            symbolName: "slider.horizontal.3",
            requiredPermissions: [.ipc, .settingsForm]
        )

        let form: SettingsForm<WorkflowPrefs>
        private let probeDir: URL
        private let migrationReport: PluginStorageMigrationReport
        private let schemaVersion: Int
        private let localNote: String?
        private var events: [[String: Any]] = []

        init(
            form: SettingsForm<WorkflowPrefs>,
            probeDir: URL,
            migrationReport: PluginStorageMigrationReport,
            schemaVersion: Int,
            localNote: String?
        ) {

            self.form            = form
            self.probeDir        = probeDir
            self.migrationReport = migrationReport
            self.schemaVersion   = schemaVersion
            self.localNote       = localNote

        }

        func activate(in context: any MacHooHostContext) async throws {

            try await form.publish(to: context)
            try writeJSON(
                [
                    "pid": Int(getpid()),
                    "didMigrate": migrationReport.didMigrate,
                    "appliedVersions": migrationReport.appliedVersions,
                    "schemaVersion": schemaVersion,
                    "enabled": form.values.enabled,
                    "label": form.values.label,
                    "minutes": form.values.minutes,
                    "localNote": localNote ?? "",
                    "loadIssuesCount": form.loadIssues.count,
                    "revision": Int(form.revision),
                ],
                to: probeDir.appending(path: "ready-\(getpid()).json")
            )

        }

        func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

            do {

                let result = try await form.handleAction(action, in: context)
                let outcome: String
                let reason: String
                switch result {
                case .applied:
                    outcome = "applied"
                    reason  = ""
                case .reset:
                    outcome = "reset"
                    reason  = ""
                case .unchanged:
                    outcome = "unchanged"
                    reason  = ""
                case .ignored:
                    outcome = "ignored"
                    reason  = ""
                case .rejected(let rejection):
                    switch rejection {
                    case .validationFailed(_, let message):
                        outcome = "rejected.validationFailed"
                        reason  = message
                    case .persistenceFailed(_, let message):
                        outcome = "rejected.persistenceFailed"
                        reason  = message
                    default:
                        outcome = "rejected.other"
                        reason  = "\(rejection)"
                    }
                    // Republish committed values so the host Settings control snaps back cleanly after rejection.
                    try await form.publish(to: context)
                }

                events.append([
                    "index": events.count + 1,
                    "actionID": action.actionID,
                    "outcome": outcome,
                    "reason": reason,
                    "enabled": form.values.enabled,
                    "label": form.values.label,
                    "minutes": form.values.minutes,
                    "revision": Int(form.revision),
                ])
                try writeJSON(
                    ["pid": Int(getpid()), "events": events],
                    to: probeDir.appending(path: "events-\(getpid()).json")
                )

            } catch {

                SettingsWorkflowProbe.recordError("handleAction(\(action.actionID)) failed: \(error)")
                throw error

            }

        }

    }

    private static func validatedStoreDir(in probeDir: URL, createIfMissing: Bool) throws -> URL {

        let storeDir = probeDir.appending(path: "store", directoryHint: .isDirectory)
        var info = stat()
        if lstat(storeDir.path, &info) == 0 {

            guard (info.st_mode & S_IFMT) == S_IFDIR, info.st_uid == geteuid() else {

                throw ProbeFailure(description: "Store directory must be a user-owned non-symlink directory.")

            }
            return storeDir

        }
        guard createIfMissing else {

            throw ProbeFailure(description: "Expected pre-seeded store directory.")

        }
        try FileManager.default.createDirectory(
            at: storeDir,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        return storeDir

    }

    static func seedLegacyV0() throws {

        let probeDir = try requireOwnedDataDir()
        let storeDir = try validatedStoreDir(in: probeDir, createIfMissing: true)

        let storage = try FilePluginStorage(pluginID: pluginID, directory: storeDir)
        try storage.transaction { tx in

            try tx.set("Focus", forKey: "legacy_label")
            try tx.set(12, forKey: "legacy_minutes")
            try tx.set(true, forKey: "enabled")
            try tx.set("keep-local", forKey: localKey)

        }
        let status = try storage.verifyIntegrity()
        guard status.existsOnDisk, status.schemaVersion == 0, status.keyCount == 4 else {

            throw ProbeFailure(description: "Seeded v0 store status mismatch.")

        }
        try writeJSON(
            ["schemaVersion": status.schemaVersion, "keyCount": status.keyCount],
            to: probeDir.appending(path: "seeded.json")
        )

    }

    static func run() async throws {

        let env = ProcessInfo.processInfo.environment
        guard let socketPath = env["MACHOO_IPC_SOCKET"], !socketPath.isEmpty else {

            throw ProbeFailure(description: "MACHOO_IPC_SOCKET is required.")

        }
        let probeDir = try requireOwnedDataDir()
        let storeDir = try validatedStoreDir(in: probeDir, createIfMissing: false)

        let storage = try FilePluginStorage(pluginID: pluginID, directory: storeDir)
        let first   = try storage.migrate(using: v1Migrations())
        let again   = try storage.migrate(using: v1Migrations())
        guard !again.didMigrate, again.finalVersion == 1 else {

            throw ProbeFailure(description: "Repeat v1 migration was not idempotent.")

        }
        let keys = try storage.readAllKeys()
        guard !keys.contains("legacy_label"), !keys.contains("legacy_minutes") else {

            throw ProbeFailure(description: "Legacy v0 keys remained after migration.")

        }
        let status    = try storage.verifyIntegrity()
        let localNote = try storage.readValue(forKey: localKey, as: String.self)
        let schema    = try makeSchema()
        let form      = try SettingsForm(pluginID: pluginID, schema: schema, storage: storage)
        let plugin    = WorkflowPlugin(
            form: form,
            probeDir: probeDir,
            migrationReport: first,
            schemaVersion: status.schemaVersion,
            localNote: localNote
        )

        let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: URL(fileURLWithPath: socketPath))
        var cleanStop = false
        defer {

            if !cleanStop { runner.client.disconnect() }

        }

        try await runner.start()

        let pid          = getpid()
        let failV2Trigger = probeDir.appending(path: "go-fail-v2-\(pid)")
        let stopTrigger   = probeDir.appending(path: "go-stop-\(pid)")
        var didRunFailV2  = false
        let deadline      = ContinuousClock.now + .seconds(30)

        while !Task.isCancelled && ContinuousClock.now < deadline {

            if !didRunFailV2 && FileManager.default.fileExists(atPath: failV2Trigger.path) {

                didRunFailV2 = true
                let failing = v1Migrations() + [
                    PluginStorageMigration(targetVersion: 2, summary: "Abort v2 migration") { tx in

                        try tx.set("BROKEN", forKey: "label")
                        try tx.removeValue(forKey: localKey)
                        throw InjectedAbort.migrationFailed

                    },
                ]
                var threwAbort = false
                do {

                    _ = try storage.migrate(using: failing)

                } catch InjectedAbort.migrationFailed {

                    threwAbort = true

                }
                let postVersion = try storage.schemaVersion()
                let postLocal   = try storage.readValue(forKey: localKey, as: String.self) ?? ""
                try writeJSON(
                    [
                        "pid": Int(pid),
                        "threwAbort": threwAbort,
                        "schemaVersion": postVersion,
                        "localNote": postLocal,
                    ],
                    to: probeDir.appending(path: "fail-v2-\(pid).json")
                )

            }
            if FileManager.default.fileExists(atPath: stopTrigger.path) {

                cleanStop = true
                await runner.stop()
                return

            }
            try await Task.sleep(for: .milliseconds(20), tolerance: .milliseconds(5))

        }
        throw ProbeFailure(description: "Timed out waiting for settings workflow stop trigger.")

    }

    static func recordError(_ message: String) {

        FileHandle.standardError.write(Data("SettingsWorkflowProbe failed: \(message)\n".utf8))
        if let dir = try? requireOwnedDataDir() {

            try? Data(message.utf8).write(to: dir.appending(path: "settings-error.txt"))

        }

    }

    private static func requireOwnedDataDir() throws -> URL {

        guard let rawDir = ProcessInfo.processInfo.environment["MACHOO_DATA_DIR"], !rawDir.isEmpty else {

            throw ProbeFailure(description: "MACHOO_DATA_DIR is required.")

        }
        var trimmed = rawDir
        while trimmed.count > 1 && trimmed.hasSuffix("/") { trimmed.removeLast() }
        var info = stat()
        guard lstat(trimmed, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFDIR,
              info.st_uid == geteuid()
        else {

            throw ProbeFailure(description: "MACHOO_DATA_DIR must be an existing user-owned non-symlink directory.")

        }
        return URL(fileURLWithPath: trimmed, isDirectory: true)

    }

    private static func writeJSON(_ object: [String: Any], to url: URL) throws {

        let data     = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        let dirURL   = url.deletingLastPathComponent()
        let finalName = url.lastPathComponent
        let tempName  = ".\(finalName).tmp.\(getpid()).\(UUID().uuidString)"

        let dirFD = Darwin.open(dirURL.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard dirFD >= 0 else {

            throw ProbeFailure(description: "open directory failed with errno \(errno).")

        }
        defer { _ = Darwin.close(dirFD) }

        var dirStat = stat()
        guard Darwin.fstat(dirFD, &dirStat) == 0,
              (dirStat.st_mode & S_IFMT) == S_IFDIR,
              dirStat.st_uid == geteuid()
        else {

            throw ProbeFailure(description: "Target directory ownership changed before write.")

        }

        let fd = Darwin.openat(
            dirFD,
            tempName,
            O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW | O_CLOEXEC,
            mode_t(0o600)
        )
        guard fd >= 0 else {

            throw ProbeFailure(description: "openat staging file failed with errno \(errno).")

        }

        var committed = false
        var fdClosed  = false
        defer {

            if !fdClosed { _ = Darwin.close(fd) }
            if !committed { _ = Darwin.unlinkat(dirFD, tempName, 0) }

        }

        try data.withUnsafeBytes { raw in

            guard let base = raw.baseAddress else { return }
            var offset = 0
            while offset < raw.count {

                let written = Darwin.write(fd, base.advanced(by: offset), raw.count - offset)
                if written < 0 {

                    if errno == EINTR { continue }
                    throw ProbeFailure(description: "write failed with errno \(errno).")

                }
                offset += written

            }

        }

        fdClosed = true
        guard Darwin.close(fd) == 0 else {

            throw ProbeFailure(description: "close staging file failed with errno \(errno).")

        }
        guard Darwin.renameat(dirFD, tempName, dirFD, finalName) == 0 else {

            throw ProbeFailure(description: "renameat failed with errno \(errno).")

        }
        committed = true

    }

}
