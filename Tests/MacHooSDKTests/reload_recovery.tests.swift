import Foundation
import MacHooSDK
import MacHooSDKTesting
import Testing

/// Deterministic tests for opt-in development-only reload checkpoint recovery, legacy cold-crash
/// preservation, no-duplicate-restore guarantees, teardown cleanup, and strict checkpoint validation.
@Suite("Development Reload Checkpoint Recovery")
struct ReloadRecoveryTests {

    // MARK: - Legacy Default & Opt-In Recovery

    @Test("Preserves legacy cold restart by default when checkpoint recovery is not opted in")
    @MainActor
    func defaultNoCheckpointCrashStartsCold() async throws {

        let dir        = makeScratchDir()
        let socket     = dir.appending(path: "h.sock")
        let state      = dir.appending(path: "reload.json")
        let checkpoint = dir.appending(path: "checkpoint.json")
        let server     = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()

        let session = UUID()
        let v1      = CheckpointProbePlugin()
        let r1      = MacHooOutOfProcessRunner(
            plugin: v1,
            socketURL: socket,
            reloadStateURL: state,
            generation: 1,
            reloadEpoch: session,
            storage: InMemoryPluginStorage(pluginID: v1.manifest.id),
            checkpointStateURL: checkpoint,
            developmentSession: session,
            checkpointRecovery: false,
            replayCheckpointOnLaunch: false
        )
        try await r1.start()

        #expect(server.sendAction(PluginAction(pluginID: v1.manifest.id, actionID: "set", parameters: ["value": "45"])))
        try await waitUntil { v1.value == 45 }
        #expect(!FileManager.default.fileExists(atPath: checkpoint.path))

        // Simulate abrupt crash without SIGUSR1 handoff.
        r1.client.disconnect()
        try await waitUntil { server.connectedPlugins.isEmpty }

        let v2 = CheckpointProbePlugin()
        let r2 = MacHooOutOfProcessRunner(
            plugin: v2,
            socketURL: socket,
            reloadStateURL: state,
            generation: 2,
            reloadEpoch: session,
            predecessor: 1,
            storage: InMemoryPluginStorage(pluginID: v2.manifest.id),
            checkpointStateURL: checkpoint,
            developmentSession: session,
            checkpointRecovery: false,
            replayCheckpointOnLaunch: true
        )
        try await r2.start()
        defer { Task { @MainActor in await r2.stop() } }

        #expect(v2.restoreCount == 0)
        #expect(v2.value == 41)

    }

    @Test("Recovers confirmed checkpoint after unexpected exit, updates on explicit action, and preserves across next graceful reload")
    @MainActor
    func optInCheckpointRecoversAfterCrashAndCarriesAcrossNextReload() async throws {

        let dir        = makeScratchDir()
        let socket     = dir.appending(path: "h.sock")
        let state      = dir.appending(path: "reload.json")
        let checkpoint = dir.appending(path: "checkpoint.json")
        let server     = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()

        let session = UUID()
        let v1      = CheckpointProbePlugin()
        let r1      = MacHooOutOfProcessRunner(
            plugin: v1,
            socketURL: socket,
            reloadStateURL: state,
            generation: 1,
            reloadEpoch: session,
            storage: InMemoryPluginStorage(pluginID: v1.manifest.id),
            checkpointStateURL: checkpoint,
            developmentSession: session,
            checkpointRecovery: true,
            replayCheckpointOnLaunch: false
        )
        try await r1.start()

        // Confirmed activation wrote a generation-1 checkpoint with initial state (41).
        let afterActivation = try PluginReloadStateStore.readCheckpoint(
            from: checkpoint,
            expectedPluginID: v1.manifest.id,
            expectedGeneration: 1,
            expectedEpoch: session,
            expectedDevelopmentSession: session,
            consume: false
        )
        #expect(afterActivation?.payload == Data([41]))

        // Explicit action mutates ephemeral state and refreshes the generation-1 checkpoint (45).
        #expect(server.sendAction(PluginAction(pluginID: v1.manifest.id, actionID: "set", parameters: ["value": "45"])))
        try await waitUntil {
            (try? PluginReloadStateStore.readCheckpoint(
                from: checkpoint,
                expectedPluginID: v1.manifest.id,
                expectedGeneration: 1,
                expectedEpoch: session,
                expectedDevelopmentSession: session,
                consume: false
            )?.payload) == Data([45])
        }

        // Manual explicit checkpoint save also works without polling.
        v1.value = 46
        #expect(r1.saveReloadCheckpoint() == true)
        let afterManualSave = try PluginReloadStateStore.readCheckpoint(
            from: checkpoint,
            expectedPluginID: v1.manifest.id,
            expectedGeneration: 1,
            expectedEpoch: session,
            expectedDevelopmentSession: session,
            consume: false
        )
        #expect(afterManualSave?.payload == Data([46]))

        // Simulate abrupt worker crash (no graceful SIGUSR1 handoff written).
        r1.client.disconnect()
        try await waitUntil { server.connectedPlugins.isEmpty }
        #expect(!FileManager.default.fileExists(atPath: state.path))

        // Generation 2 restarts with replayCheckpointOnLaunch: true and recovers generation 1's checkpoint once.
        let v2 = CheckpointProbePlugin()
        let r2 = MacHooOutOfProcessRunner(
            plugin: v2,
            socketURL: socket,
            reloadStateURL: state,
            generation: 2,
            reloadEpoch: session,
            predecessor: 1,
            storage: InMemoryPluginStorage(pluginID: v2.manifest.id),
            checkpointStateURL: checkpoint,
            developmentSession: session,
            checkpointRecovery: true,
            replayCheckpointOnLaunch: true
        )
        try await r2.start()

        #expect(v2.restoreCount == 1)
        #expect(v2.value == 46)
        // Generation 2 replaced the consumed generation-1 checkpoint with a fresh generation-2 checkpoint.
        let gen2Checkpoint = try PluginReloadStateStore.readCheckpoint(
            from: checkpoint,
            expectedPluginID: v2.manifest.id,
            expectedGeneration: 2,
            expectedEpoch: session,
            expectedDevelopmentSession: session,
            consume: false
        )
        #expect(gen2Checkpoint?.payload == Data([46]))

        // Next graceful reload (SIGUSR1) hands off state into generation 3 and clears the old checkpoint.
        await r2.stop(preparingForReload: true)
        try await waitUntil { server.connectedPlugins.isEmpty }
        #expect(!FileManager.default.fileExists(atPath: checkpoint.path))
        #expect(FileManager.default.fileExists(atPath: state.path))

        let v3 = CheckpointProbePlugin()
        let r3 = MacHooOutOfProcessRunner(
            plugin: v3,
            socketURL: socket,
            reloadStateURL: state,
            generation: 3,
            reloadEpoch: session,
            predecessor: 2,
            storage: InMemoryPluginStorage(pluginID: v3.manifest.id),
            checkpointStateURL: checkpoint,
            developmentSession: session,
            checkpointRecovery: true,
            replayCheckpointOnLaunch: false
        )
        try await r3.start()
        #expect(v3.restoreCount == 1)
        #expect(v3.value == 46)

        // Clean non-reload teardown cleans up generation 3's checkpoint file.
        await r3.stop(preparingForReload: false)
        #expect(!FileManager.default.fileExists(atPath: checkpoint.path))

    }

    @Test("Prevents duplicate restore when both graceful handoff and checkpoint exist, and ignores checkpoint without replay flag")
    @MainActor
    func handoffTakesPrecedenceWithZeroDuplicateRestore() async throws {

        let dir        = makeScratchDir()
        let socket     = dir.appending(path: "h.sock")
        let state      = dir.appending(path: "reload.json")
        let checkpoint = dir.appending(path: "checkpoint.json")
        let server     = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()

        let session = UUID()
        let plugin  = CheckpointProbePlugin()

        // Write both a valid graceful handoff (50) and a valid checkpoint (44) for generation 2.
        try PluginReloadStateStore.write(
            PluginReloadEnvelope(
                pluginID: plugin.manifest.id,
                generation: 2,
                epoch: session,
                payload: Data([50]),
                developmentSession: session,
                kind: .handoff
            ),
            to: state
        )
        try PluginReloadStateStore.write(
            PluginReloadEnvelope(
                pluginID: plugin.manifest.id,
                generation: 2,
                epoch: session,
                payload: Data([44]),
                developmentSession: session,
                kind: .checkpoint
            ),
            to: checkpoint
        )

        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socket,
            reloadStateURL: state,
            generation: 3,
            reloadEpoch: session,
            predecessor: 2,
            storage: InMemoryPluginStorage(pluginID: plugin.manifest.id),
            checkpointStateURL: checkpoint,
            developmentSession: session,
            checkpointRecovery: true,
            replayCheckpointOnLaunch: true
        )
        try await runner.start()
        #expect(plugin.restoreCount == 1)
        #expect(plugin.value == 50)
        await runner.stop(preparingForReload: false)
        try await waitUntil { server.connectedPlugins.isEmpty }

        // With replayCheckpointOnLaunch == false (normal non-crash launch), checkpoint is NOT replayed.
        try PluginReloadStateStore.write(
            PluginReloadEnvelope(
                pluginID: plugin.manifest.id,
                generation: 3,
                epoch: session,
                payload: Data([77]),
                developmentSession: session,
                kind: .checkpoint
            ),
            to: checkpoint
        )
        let coldPlugin = CheckpointProbePlugin()
        let coldRunner = MacHooOutOfProcessRunner(
            plugin: coldPlugin,
            socketURL: socket,
            reloadStateURL: state,
            generation: 4,
            reloadEpoch: session,
            predecessor: 3,
            storage: InMemoryPluginStorage(pluginID: coldPlugin.manifest.id),
            checkpointStateURL: checkpoint,
            developmentSession: session,
            checkpointRecovery: true,
            replayCheckpointOnLaunch: false
        )
        try await coldRunner.start()
        #expect(coldPlugin.restoreCount == 0)
        #expect(coldPlugin.value == 41)
        await coldRunner.stop(preparingForReload: false)

    }

    // MARK: - Strict Validation & Rejection Negative Controls

    @Test("Rejects stale, malformed, oversized, symlinked, wrong-kind, wrong-plugin, and wrong-session checkpoints without unlinking")
    @MainActor
    func rejectsInvalidAndMismatchedCheckpoints() async throws {

        let dir        = makeScratchDir()
        let socket     = dir.appending(path: "h.sock")
        let checkpoint = dir.appending(path: "checkpoint.json")
        let server     = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()

        let session    = UUID()
        let otherSess  = UUID()
        let plugin     = CheckpointProbePlugin()
        let pluginID   = plugin.manifest.id

        func makeReplayRunner() -> MacHooOutOfProcessRunner {
            MacHooOutOfProcessRunner(
                plugin: plugin,
                socketURL: socket,
                reloadStateURL: nil,
                generation: 5,
                reloadEpoch: session,
                predecessor: 4,
                storage: InMemoryPluginStorage(pluginID: pluginID),
                checkpointStateURL: checkpoint,
                developmentSession: session,
                checkpointRecovery: true,
                replayCheckpointOnLaunch: true
            )
        }

        // 1. Stale (gen 3) and future/same (gen 5, 6) generations are rejected and preserved.
        for badGen: UInt64 in [3, 5, 6] {

            try PluginReloadStateStore.write(
                PluginReloadEnvelope(
                    pluginID: pluginID,
                    generation: badGen,
                    epoch: session,
                    payload: Data([99]),
                    developmentSession: session,
                    kind: .checkpoint
                ),
                to: checkpoint
            )
            let runner = makeReplayRunner()
            await #expect(throws: MacHooError.self) { try await runner.start() }
            #expect(!runner.client.isConnected)
            #expect(plugin.restoreCount == 0)
            #expect(FileManager.default.fileExists(atPath: checkpoint.path))

        }

        // 2. Wrong kind (legacy nil and explicit .handoff) cannot be replayed as a checkpoint.
        for badKind: PluginReloadSnapshotKind? in [nil, .handoff] {

            try PluginReloadStateStore.write(
                PluginReloadEnvelope(
                    pluginID: pluginID,
                    generation: 4,
                    epoch: session,
                    payload: Data([88]),
                    developmentSession: session,
                    kind: badKind
                ),
                to: checkpoint
            )
            let runner = makeReplayRunner()
            await #expect(throws: MacHooError.self) { try await runner.start() }
            #expect(plugin.restoreCount == 0)
            #expect(FileManager.default.fileExists(atPath: checkpoint.path))

        }

        // 3. Mismatched developmentSession inside the same epoch is rejected and preserved.
        try PluginReloadStateStore.write(
            PluginReloadEnvelope(
                pluginID: pluginID,
                generation: 4,
                epoch: session,
                payload: Data([77]),
                developmentSession: otherSess,
                kind: .checkpoint
            ),
            to: checkpoint
        )
        let badSessionRunner = makeReplayRunner()
        await #expect(throws: MacHooError.self) { try await badSessionRunner.start() }
        #expect(plugin.restoreCount == 0)
        #expect(FileManager.default.fileExists(atPath: checkpoint.path))

        // 4. Wrong pluginID is rejected and preserved untouched.
        try PluginReloadStateStore.write(
            PluginReloadEnvelope(
                pluginID: "dev.machoo.test.other-plugin",
                generation: 4,
                epoch: session,
                payload: Data([66]),
                developmentSession: session,
                kind: .checkpoint
            ),
            to: checkpoint
        )
        let badPluginRunner = makeReplayRunner()
        await #expect(throws: MacHooError.self) { try await badPluginRunner.start() }
        #expect(plugin.restoreCount == 0)
        #expect(try PluginReloadStateStore.read(from: checkpoint, expectedPluginID: "dev.machoo.test.other-plugin", consume: false)?.payload == Data([66]))

        // 5. Malformed JSON is rejected and preserved.
        try Data("{corrupt json".utf8).write(to: checkpoint, options: .atomic)
        let corruptRunner = makeReplayRunner()
        await #expect(throws: MacHooError.self) { try await corruptRunner.start() }
        #expect(plugin.restoreCount == 0)
        #expect(FileManager.default.fileExists(atPath: checkpoint.path))

        // 6. Oversized payload (> 64 KiB) is rejected by store and runner.
        let oversized = PluginReloadEnvelope(
            pluginID: pluginID,
            generation: 4,
            epoch: session,
            payload: Data(repeating: 0xAA, count: ReloadStatePayload.maxStateBytes + 1),
            developmentSession: session,
            kind: .checkpoint
        )
        #expect(throws: MacHooError.self) { try PluginReloadStateStore.write(oversized, to: checkpoint) }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(oversized).write(to: checkpoint, options: .atomic)
        let oversizedRunner = makeReplayRunner()
        await #expect(throws: MacHooError.self) { try await oversizedRunner.start() }
        #expect(plugin.restoreCount == 0)

        // 7. Symlinked checkpoint path is refused (O_NOFOLLOW).
        let validTarget = dir.appending(path: "real.json")
        try PluginReloadStateStore.write(
            PluginReloadEnvelope(
                pluginID: pluginID,
                generation: 4,
                epoch: session,
                payload: Data([55]),
                developmentSession: session,
                kind: .checkpoint
            ),
            to: validTarget
        )
        try FileManager.default.removeItem(at: checkpoint)
        try FileManager.default.createSymbolicLink(at: checkpoint, withDestinationURL: validTarget)
        let symlinkRunner = makeReplayRunner()
        await #expect(throws: MacHooError.self) { try await symlinkRunner.start() }
        #expect(plugin.restoreCount == 0)
        try FileManager.default.removeItem(at: checkpoint)

        // 8. Foreign supervisor epoch checkpoint is ignored without mutating or deleting the foreign file.
        let foreignEpoch = UUID()
        try PluginReloadStateStore.write(
            PluginReloadEnvelope(
                pluginID: pluginID,
                generation: 4,
                epoch: foreignEpoch,
                payload: Data([49]),
                developmentSession: foreignEpoch,
                kind: .checkpoint
            ),
            to: checkpoint
        )
        #expect(throws: MacHooError.self) {
            try PluginReloadStateStore.readCheckpoint(
                from: checkpoint,
                expectedPluginID: pluginID,
                expectedGeneration: 4,
                expectedEpoch: session,
                expectedDevelopmentSession: session,
                consume: false
            )
        }
        let foreignStartPlugin = CheckpointProbePlugin()
        let foreignStartRunner = MacHooOutOfProcessRunner(
            plugin: foreignStartPlugin,
            socketURL: socket,
            reloadStateURL: nil,
            generation: 5,
            reloadEpoch: session,
            predecessor: 4,
            storage: InMemoryPluginStorage(pluginID: pluginID),
            checkpointStateURL: checkpoint,
            developmentSession: session,
            checkpointRecovery: true,
            replayCheckpointOnLaunch: true
        )
        try await foreignStartRunner.start()
        #expect(foreignStartPlugin.restoreCount == 0)
        #expect(foreignStartPlugin.value == 41)
        #expect(!foreignStartRunner.saveReloadCheckpoint())
        await foreignStartRunner.stop(preparingForReload: false)
        // Foreign checkpoint must remain intact on disk.
        let foreignStillPresent = try PluginReloadStateStore.readCheckpoint(
            from: checkpoint,
            expectedPluginID: pluginID,
            expectedGeneration: 4,
            expectedEpoch: foreignEpoch,
            expectedDevelopmentSession: foreignEpoch,
            consume: false
        )
        #expect(foreignStillPresent?.payload == Data([49]))

    }

    @Test("A checkpoint exposed to other users is never accepted or consumed")
    @MainActor
    func rejectsNonPrivateCheckpoint() throws {

        let dir = makeScratchDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "checkpoint.json")
        let id = CheckpointProbePlugin().manifest.id
        let session = UUID()
        try PluginReloadStateStore.write(.init(
            pluginID: id, generation: 1, epoch: session, payload: Data([42]),
            developmentSession: session, kind: .checkpoint
        ), to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        #expect(throws: MacHooError.self) {

            try PluginReloadStateStore.readCheckpoint(
                from: url, expectedPluginID: id, expectedGeneration: 1,
                expectedEpoch: session, expectedDevelopmentSession: session
            )

        }
        #expect(FileManager.default.fileExists(atPath: url.path))

    }

    @Test("Never writes or replays checkpoints outside a development session and refuses checkpoint disguised as reload.json")
    @MainActor
    func requiresDevelopmentSessionAndSeparatesSnapshotKinds() async throws {

        let dir        = makeScratchDir()
        let socket     = dir.appending(path: "h.sock")
        let state      = dir.appending(path: "reload.json")
        let checkpoint = dir.appending(path: "checkpoint.json")
        let server     = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()

        // Without developmentSession (production-like run), checkpointRecovery writes nothing.
        let prodPlugin = CheckpointProbePlugin()
        let prodRunner = MacHooOutOfProcessRunner(
            plugin: prodPlugin,
            socketURL: socket,
            reloadStateURL: state,
            generation: 1,
            reloadEpoch: UUID(),
            storage: InMemoryPluginStorage(pluginID: prodPlugin.manifest.id),
            checkpointStateURL: checkpoint,
            developmentSession: nil,
            checkpointRecovery: true,
            replayCheckpointOnLaunch: true
        )
        try await prodRunner.start()
        #expect(prodRunner.saveReloadCheckpoint() == false)
        #expect(!FileManager.default.fileExists(atPath: checkpoint.path))
        await prodRunner.stop(preparingForReload: false)
        try await waitUntil { server.connectedPlugins.isEmpty }

        // A `.checkpoint` envelope copied into `reload.json` must NOT pass graceful handoff validation.
        let session = UUID()
        try PluginReloadStateStore.write(
            PluginReloadEnvelope(
                pluginID: prodPlugin.manifest.id,
                generation: 1,
                epoch: session,
                payload: Data([60]),
                developmentSession: session,
                kind: .checkpoint
            ),
            to: state
        )
        let disguisedRunner = MacHooOutOfProcessRunner(
            plugin: CheckpointProbePlugin(),
            socketURL: socket,
            reloadStateURL: state,
            generation: 2,
            reloadEpoch: session,
            predecessor: 1,
            storage: InMemoryPluginStorage(pluginID: prodPlugin.manifest.id),
            developmentSession: session
        )
        await #expect(throws: MacHooError.self) { try await disguisedRunner.start() }
        #expect(FileManager.default.fileExists(atPath: state.path))

    }

    @Test("Does not write or overwrite a checkpoint when activation or action handling fails")
    @MainActor
    func failedActivationOrActionDoesNotOverwriteGoodCheckpoint() async throws {

        let dir        = makeScratchDir()
        let socket     = dir.appending(path: "h.sock")
        let checkpoint = dir.appending(path: "checkpoint.json")
        let server     = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: dir) }
        try server.start()

        let session = UUID()

        // 1. Failing activation must never write a checkpoint.
        let failingPlugin = CheckpointProbePlugin()
        failingPlugin.failActivation = true
        let failingRunner = MacHooOutOfProcessRunner(
            plugin: failingPlugin,
            socketURL: socket,
            reloadStateURL: nil,
            generation: 1,
            reloadEpoch: session,
            storage: InMemoryPluginStorage(pluginID: failingPlugin.manifest.id),
            checkpointStateURL: checkpoint,
            developmentSession: session,
            checkpointRecovery: true,
            replayCheckpointOnLaunch: false
        )
        await #expect(throws: MacHooServiceError.unavailable) { try await failingRunner.start() }
        #expect(!FileManager.default.fileExists(atPath: checkpoint.path))

        // 2. Confirmed activation writes checkpoint (41), explicit action updates it (45),
        //    then a failing action must leave the last confirmed checkpoint (45) intact.
        let healthy = CheckpointProbePlugin()
        let runner  = MacHooOutOfProcessRunner(
            plugin: healthy,
            socketURL: socket,
            reloadStateURL: nil,
            generation: 2,
            reloadEpoch: session,
            storage: InMemoryPluginStorage(pluginID: healthy.manifest.id),
            checkpointStateURL: checkpoint,
            developmentSession: session,
            checkpointRecovery: true,
            replayCheckpointOnLaunch: false
        )
        try await runner.start()
        #expect(server.sendAction(PluginAction(pluginID: healthy.manifest.id, actionID: "set", parameters: ["value": "45"])))
        try await waitUntil {
            (try? PluginReloadStateStore.readCheckpoint(
                from: checkpoint,
                expectedPluginID: healthy.manifest.id,
                expectedGeneration: 2,
                expectedEpoch: session,
                expectedDevelopmentSession: session,
                consume: false
            )?.payload) == Data([45])
        }

        // Trigger a failing action that mutates in-memory value before throwing.
        #expect(server.sendAction(PluginAction(pluginID: healthy.manifest.id, actionID: "failSet", parameters: ["value": "99"])))
        try await waitUntil { healthy.failedActionCount == 1 }
        try await Task.sleep(for: .milliseconds(30))

        let preserved = try PluginReloadStateStore.readCheckpoint(
            from: checkpoint,
            expectedPluginID: healthy.manifest.id,
            expectedGeneration: 2,
            expectedEpoch: session,
            expectedDevelopmentSession: session,
            consume: false
        )
        #expect(preserved?.payload == Data([45]))
        await runner.stop(preparingForReload: false)

    }

    // MARK: - Helpers

    private func makeScratchDir() -> URL {

        URL(fileURLWithPath: "/tmp/mh-rr-\(String(UUID().uuidString.prefix(8)))", isDirectory: true)

    }

    @MainActor
    private func waitUntil(
        timeout: Duration = .seconds(3),
        condition: @MainActor () -> Bool
    ) async throws {

        let deadline = ContinuousClock.now + timeout
        while !condition() {

            if ContinuousClock.now >= deadline { throw MacHooEventError.timeout }
            try await Task.sleep(for: .milliseconds(10))

        }

    }

}

@MainActor
private final class CheckpointProbePlugin: MacHooPlugin {

    let manifest = PluginManifest(
        id: "dev.machoo.test.checkpoint-probe",
        name: "Checkpoint Probe",
        version: "1.0.0",
        summary: "Verifies opt-in development checkpoint recovery.",
        category: .utilities,
        symbolName: "bolt",
        requiredPermissions: [.ipc]
    )

    var value = 41
    var restoreCount = 0
    var failActivation = false
    var failedActionCount = 0

    func activate(in context: any MacHooHostContext) async throws {

        if failActivation { throw MacHooServiceError.unavailable }
        value = 41

    }

    func handleAction(_ action: PluginAction, in context: any MacHooHostContext) async throws {

        if action.actionID == "set", let raw = action.parameters["value"], let parsed = Int(raw) {

            value = parsed

        } else if action.actionID == "failSet", let raw = action.parameters["value"], let parsed = Int(raw) {

            value = parsed
            failedActionCount += 1
            throw MacHooServiceError.unavailable

        }

    }

    func captureReloadState() -> Data? {

        Data([UInt8(min(max(value, 0), 255))])

    }

    func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

        restoreCount += 1
        if let byte = data.first { value = Int(byte) }

    }

}
