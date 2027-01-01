import Foundation
@testable import MacHooSDK
import MacHooSDKTesting
import Testing

@MainActor
@Suite("Overlay lifecycle semantics")
struct OverlayLifecycleTests {

    private enum HookFailure: Error, Equatable {

        case rejected
        case staleFailure

    }

    private func descriptor(
        id: String = "overlay-primary",
        pluginID: String = "dev.machoo.test.overlay-lifecycle",
        title: String = "Primary Overlay",
        level: OverlaySurfaceLevel = .floating
    ) -> OverlaySurfaceDescriptor {

        OverlaySurfaceDescriptor(
            id: id,
            pluginID: pluginID,
            title: title,
            level: level,
            spansAllDisplays: level == .lockOverlay
        )

    }

    @Test("No-hook and mock semantics remain intact for present, replace, and dismiss")
    func noHookSemanticsPreserved() async throws {

        let caps = DefaultHostCapabilities()
        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let v1 = descriptor(title: "First")
        let v2 = descriptor(title: "Second")
        let other = descriptor(id: "overlay-secondary", title: "Secondary", level: .statusHUD)

        try await caps.presentOverlay(v1, metadata: ["phase": "1"])
        #expect(caps.activeOverlays == [v1])
        #expect(events == [OverlaySurfaceUpdate(descriptor: v1, action: .present, metadata: ["phase": "1"])])

        try await caps.presentOverlay(other, metadata: ["phase": "other"])
        #expect(caps.activeOverlays == [v1, other])

        // Same-ID replacement without a hook replaces in place without leaving duplicates.
        try await caps.presentOverlay(v2, metadata: ["phase": "2"])
        #expect(caps.activeOverlays == [other, v2])
        #expect(events.last == OverlaySurfaceUpdate(descriptor: v2, action: .present, metadata: ["phase": "2"]))

        let countBeforeMissingDismiss = events.count
        try await caps.dismissOverlay(id: "missing")
        #expect(caps.activeOverlays == [other, v2])
        #expect(events.count == countBeforeMissingDismiss)

        try await caps.dismissOverlay(id: v2.id)
        #expect(caps.activeOverlays == [other])
        #expect(events.last == OverlaySurfaceUpdate(descriptor: v2, action: .dismiss))

        let countBeforeRepeatDismiss = events.count
        try await caps.dismissOverlay(id: v2.id)
        #expect(events.count == countBeforeRepeatDismiss)

        // MockHostCapabilities installs recording hooks and should continue to record and emit normally.
        let mock = MockHostCapabilities()
        var mockEvents: [OverlaySurfaceUpdate] = []
        let mockSub = mock.overlay.onOverlayChanged.connect { mockEvents.append($0) }
        defer { mockSub.disconnect() }

        try await mock.overlay.presentOverlay(v1, metadata: ["mock": "yes"])
        #expect(mock.presentedOverlays.count == 1)
        #expect(mock.overlay.activeOverlays == [v1])
        #expect(mockEvents == [OverlaySurfaceUpdate(descriptor: v1, action: .present, metadata: ["mock": "yes"])])

        try await mock.overlay.dismissOverlay(id: v1.id)
        #expect(mock.dismissedOverlayIDs == [v1.id])
        #expect(mock.overlay.activeOverlays.isEmpty)
        #expect(mockEvents.last == OverlaySurfaceUpdate(descriptor: v1, action: .dismiss))

    }

    @Test("Hook failures leave activeOverlays and onOverlayChanged unchanged")
    func hookFailureLeavesStateAndSignalUnchanged() async throws {

        let caps = DefaultHostCapabilities()
        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let v1 = descriptor(title: "Initial")
        let v2 = descriptor(title: "Replacement")

        caps.onPresentOverlay = { _, _ in throw HookFailure.rejected }
        await #expect(throws: HookFailure.rejected) {

            try await caps.presentOverlay(v1, metadata: ["attempt": "1"])

        }
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.isEmpty)

        // Establish an active overlay, then fail a same-ID replacement and a dismissal.
        caps.onPresentOverlay = { _, _ in }
        try await caps.presentOverlay(v1, metadata: ["attempt": "2"])
        #expect(caps.activeOverlays == [v1])
        #expect(events == [OverlaySurfaceUpdate(descriptor: v1, action: .present, metadata: ["attempt": "2"])])

        caps.onPresentOverlay = { _, _ in throw HookFailure.rejected }
        await #expect(throws: HookFailure.rejected) {

            try await caps.presentOverlay(v2, metadata: ["attempt": "3"])

        }
        #expect(caps.activeOverlays == [v1])
        #expect(events.count == 1)

        caps.onDismissOverlay = { _ in throw HookFailure.rejected }
        await #expect(throws: HookFailure.rejected) {

            try await caps.dismissOverlay(id: v1.id)

        }
        #expect(caps.activeOverlays == [v1])
        #expect(events.count == 1)

    }

    @Test("Same-ID replacements and late completions preserve latest state without affecting unrelated IDs")
    func sameIDReplacementsAndLateCompletions() async throws {

        let caps = DefaultHostCapabilities()
        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let v1 = descriptor(title: "V1")
        let v2 = descriptor(title: "V2")
        let v3 = descriptor(title: "V3")
        let hud = descriptor(id: "overlay-hud", title: "HUD", level: .statusHUD)

        // Case A: older present completes after a newer same-ID present already committed.
        let presentGate1 = Gate()
        let presentGate2 = Gate()
        var presentCall = 0
        caps.onPresentOverlay = { _, _ in

            presentCall += 1
            if presentCall == 1 {

                try await presentGate1.wait()

            } else {

                try await presentGate2.wait()

            }

        }

        let stalePresent = Task { try await caps.presentOverlay(v1, metadata: ["v": "1"]) }
        await presentGate1.waitUntilEntered()
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.isEmpty)

        let newerPresent = Task { try await caps.presentOverlay(v2, metadata: ["v": "2"]) }
        await presentGate2.waitUntilEntered()
        presentGate2.succeed()
        try await newerPresent.value
        #expect(caps.activeOverlays == [v2])
        #expect(events == [OverlaySurfaceUpdate(descriptor: v2, action: .present, metadata: ["v": "2"])])

        presentGate1.succeed()
        try await stalePresent.value
        #expect(caps.activeOverlays == [v2])
        #expect(events == [OverlaySurfaceUpdate(descriptor: v2, action: .present, metadata: ["v": "2"])])

        // Case B: older dismiss completes after a newer same-ID present already committed.
        let dismissGate = Gate()
        caps.onDismissOverlay = { _ in try await dismissGate.wait() }
        caps.onPresentOverlay = { _, _ in }

        let staleDismiss = Task { try await caps.dismissOverlay(id: v2.id) }
        await dismissGate.waitUntilEntered()
        #expect(caps.activeOverlays == [v2])
        #expect(events.count == 1)

        try await caps.presentOverlay(v3, metadata: ["v": "3"])
        #expect(caps.activeOverlays == [v3])
        #expect(events.last == OverlaySurfaceUpdate(descriptor: v3, action: .present, metadata: ["v": "3"]))

        dismissGate.succeed()
        try await staleDismiss.value
        #expect(caps.activeOverlays == [v3])
        #expect(events.count == 2)

        // Case C: older present completes after a newer same-ID dismiss already cleared the surface.
        let resurrectGate = Gate()
        caps.onPresentOverlay = { _, _ in try await resurrectGate.wait() }
        caps.onDismissOverlay = { _ in }

        let staleResurrect = Task { try await caps.presentOverlay(v1, metadata: ["v": "resurrect"]) }
        await resurrectGate.waitUntilEntered()
        try await caps.dismissOverlay(id: v1.id)
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.last == OverlaySurfaceUpdate(descriptor: v3, action: .dismiss))

        resurrectGate.succeed()
        try await staleResurrect.value
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.count == 3)

        // Case D: superseded older present still cannot commit if the newer replacement fails.
        caps.onPresentOverlay = { _, _ in }
        try await caps.presentOverlay(v1, metadata: ["v": "base"])
        let eventsBeforeRace = events.count

        let raceOldGate = Gate()
        let raceNewGate = Gate()
        var raceCall = 0
        caps.onPresentOverlay = { _, _ in

            raceCall += 1
            if raceCall == 1 {

                try await raceOldGate.wait()

            } else {

                try await raceNewGate.wait()

            }

        }

        let raceOld = Task { try await caps.presentOverlay(v2, metadata: ["v": "old"]) }
        await raceOldGate.waitUntilEntered()
        let raceNew = Task { try await caps.presentOverlay(v3, metadata: ["v": "new-fail"]) }
        await raceNewGate.waitUntilEntered()

        raceNewGate.fail(HookFailure.rejected)
        await #expect(throws: HookFailure.rejected) { try await raceNew.value }
        #expect(caps.activeOverlays == [v1])

        raceOldGate.succeed()
        try await raceOld.value
        #expect(caps.activeOverlays == [v1])
        #expect(events.count == eventsBeforeRace)

        // Case E: failure of an older superseded call does not block the newer replacement.
        let failOldGate = Gate()
        let passNewGate = Gate()
        var failOldCall = 0
        caps.onPresentOverlay = { _, _ in

            failOldCall += 1
            if failOldCall == 1 {

                try await failOldGate.wait()

            } else {

                try await passNewGate.wait()

            }

        }

        let oldFailing = Task { try await caps.presentOverlay(v2, metadata: ["v": "old-fail"]) }
        await failOldGate.waitUntilEntered()
        let newPassing = Task { try await caps.presentOverlay(v3, metadata: ["v": "new-pass"]) }
        await passNewGate.waitUntilEntered()

        failOldGate.fail(HookFailure.staleFailure)
        await #expect(throws: HookFailure.staleFailure) { try await oldFailing.value }

        passNewGate.succeed()
        try await newPassing.value
        #expect(caps.activeOverlays == [v3])
        #expect(events.last == OverlaySurfaceUpdate(descriptor: v3, action: .present, metadata: ["v": "new-pass"]))

        // Case F: concurrent operations for different IDs commit independently.
        let lockGate = Gate()
        caps.onPresentOverlay = { target, _ in

            if target.id == v1.id { try await lockGate.wait() }

        }

        let lockTask = Task { try await caps.presentOverlay(v1, metadata: ["id": "primary"]) }
        await lockGate.waitUntilEntered()
        try await caps.presentOverlay(hud, metadata: ["id": "hud"])
        #expect(caps.activeOverlays == [v3, hud])

        lockGate.succeed()
        try await lockTask.value
        #expect(caps.activeOverlays == [hud, v1])

        // Case G: a subsequent no-hook present or dismiss supersedes an older suspended hooked present.
        let mixedGate = Gate()
        caps.onPresentOverlay = { _, _ in try await mixedGate.wait() }
        let hookedPending = Task { try await caps.presentOverlay(v2, metadata: ["mixed": "hooked"]) }
        await mixedGate.waitUntilEntered()

        caps.onPresentOverlay = nil
        try await caps.presentOverlay(v3, metadata: ["mixed": "no-hook"])
        #expect(caps.activeOverlays == [hud, v3])

        let eventsBeforeMixedLate = events.count
        mixedGate.succeed()
        try await hookedPending.value
        #expect(caps.activeOverlays == [hud, v3])
        #expect(events.count == eventsBeforeMixedLate)

    }

    @Test("Authoritative pushed changes supersede in-flight calls and suppress duplicate hook commits")
    func authoritativePushSupersedesInFlightCalls() async throws {

        let caps = DefaultHostCapabilities()
        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let requested = descriptor(title: "Requested")
        let hostUpdated = descriptor(title: "Host Updated")
        let hostPresented = descriptor(title: "Host Presented")
        let unrelated = descriptor(id: "overlay-unrelated", title: "Unrelated")

        // Push .update during suspended presentOverlay supersedes the late local commit.
        let presentGate = Gate()
        caps.onPresentOverlay = { _, _ in try await presentGate.wait() }

        let pendingPresent = Task { try await caps.presentOverlay(requested, metadata: ["src": "plugin"]) }
        await presentGate.waitUntilEntered()

        let pushedUpdate = OverlaySurfaceUpdate(descriptor: hostUpdated, action: .update, metadata: ["src": "host"])
        caps.pushOverlayUpdate(pushedUpdate)
        #expect(caps.activeOverlays == [hostUpdated])
        #expect(events == [pushedUpdate])

        presentGate.succeed()
        try await pendingPresent.value
        #expect(caps.activeOverlays == [hostUpdated])
        #expect(events == [pushedUpdate])

        // Push .present during suspended dismissOverlay supersedes the late local dismissal.
        let dismissGate = Gate()
        caps.onDismissOverlay = { _ in try await dismissGate.wait() }

        let pendingDismiss = Task { try await caps.dismissOverlay(id: hostUpdated.id) }
        await dismissGate.waitUntilEntered()

        let pushedPresent = OverlaySurfaceUpdate(descriptor: hostPresented, action: .present, metadata: ["src": "host"])
        caps.pushOverlayUpdate(pushedPresent)
        #expect(caps.activeOverlays == [hostPresented])
        #expect(events == [pushedUpdate, pushedPresent])

        dismissGate.succeed()
        try await pendingDismiss.value
        #expect(caps.activeOverlays == [hostPresented])
        #expect(events == [pushedUpdate, pushedPresent])

        // Push .dismiss during suspended presentOverlay prevents resurrection.
        let resurrectGate = Gate()
        caps.onPresentOverlay = { _, _ in try await resurrectGate.wait() }

        let pendingResurrect = Task { try await caps.presentOverlay(requested, metadata: ["src": "late"]) }
        await resurrectGate.waitUntilEntered()

        let pushedDismiss = OverlaySurfaceUpdate(descriptor: hostPresented, action: .dismiss)
        caps.pushOverlayUpdate(pushedDismiss)
        #expect(caps.activeOverlays.isEmpty)

        resurrectGate.succeed()
        try await pendingResurrect.value
        #expect(caps.activeOverlays.isEmpty)
        #expect(events == [pushedUpdate, pushedPresent, pushedDismiss])

        // Synchronous authoritative push inside the hook itself must not duplicate or overwrite.
        let eventsBeforeSyncHook = events.count
        let canonical = descriptor(title: "Canonical Host")
        let canonicalUpdate = OverlaySurfaceUpdate(descriptor: canonical, action: .present, metadata: ["canonical": "1"])
        caps.onPresentOverlay = { _, _ in caps.pushOverlayUpdate(canonicalUpdate) }

        try await caps.presentOverlay(requested, metadata: ["canonical": "0"])
        #expect(caps.activeOverlays == [canonical])
        #expect(Array(events.dropFirst(eventsBeforeSyncHook)) == [canonicalUpdate])

        let eventsBeforeSyncDismiss = events.count
        let canonicalDismiss = OverlaySurfaceUpdate(descriptor: canonical, action: .dismiss)
        caps.onDismissOverlay = { _ in caps.pushOverlayUpdate(canonicalDismiss) }

        try await caps.dismissOverlay(id: canonical.id)
        #expect(caps.activeOverlays.isEmpty)
        #expect(Array(events.dropFirst(eventsBeforeSyncDismiss)) == [canonicalDismiss])

        // Authoritative push for an unrelated ID does not invalidate an in-flight present for another ID.
        let otherGate = Gate()
        caps.onPresentOverlay = { _, _ in try await otherGate.wait() }

        let primaryTask = Task { try await caps.presentOverlay(requested, metadata: ["primary": "1"]) }
        await otherGate.waitUntilEntered()
        caps.pushOverlayUpdate(OverlaySurfaceUpdate(descriptor: unrelated, action: .present))
        #expect(caps.activeOverlays == [unrelated])

        otherGate.succeed()
        try await primaryTask.value
        #expect(caps.activeOverlays == [unrelated, requested])

    }

    @Test("Cancelled overlay calls never commit state or emit signals")
    func cancellationPreventsLocalCommitAndSignal() async throws {

        let caps = DefaultHostCapabilities()
        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let v1 = descriptor(title: "Cancelled")
        var hookCalls = 0
        caps.onPresentOverlay = { _, _ in hookCalls += 1 }
        caps.onDismissOverlay = { _ in hookCalls += 1 }

        // Pre-cancelled presentOverlay skips the hook and leaves state untouched.
        let preCancelledPresent = Task {

            withUnsafeCurrentTask { $0?.cancel() }
            try await caps.presentOverlay(v1, metadata: ["c": "1"])

        }
        await #expect(throws: CancellationError.self) { try await preCancelledPresent.value }
        #expect(hookCalls == 0)
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.isEmpty)

        // Mid-flight cancellation when hook ignores cancellation and returns normally.
        let uncancellablePresentGate = Gate()
        caps.onPresentOverlay = { _, _ in try await uncancellablePresentGate.wait() }

        let midCancelledPresent = Task { try await caps.presentOverlay(v1, metadata: ["c": "2"]) }
        await uncancellablePresentGate.waitUntilEntered()
        midCancelledPresent.cancel()
        uncancellablePresentGate.succeed()
        await #expect(throws: CancellationError.self) { try await midCancelledPresent.value }
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.isEmpty)

        // Establish an active overlay so we can verify both pre-cancelled and mid-flight cancelled dismiss.
        caps.onPresentOverlay = nil
        try await caps.presentOverlay(v1, metadata: ["active": "1"])
        #expect(caps.activeOverlays == [v1])
        #expect(events.count == 1)

        hookCalls = 0
        caps.onDismissOverlay = { _ in hookCalls += 1 }
        let preCancelledDismiss = Task {

            withUnsafeCurrentTask { $0?.cancel() }
            try await caps.dismissOverlay(id: v1.id)

        }
        await #expect(throws: CancellationError.self) { try await preCancelledDismiss.value }
        #expect(hookCalls == 0)
        #expect(caps.activeOverlays == [v1])
        #expect(events.count == 1)

        let uncancellableDismissGate = Gate()
        caps.onDismissOverlay = { _ in try await uncancellableDismissGate.wait() }

        let midCancelledDismiss = Task { try await caps.dismissOverlay(id: v1.id) }
        await uncancellableDismissGate.waitUntilEntered()
        midCancelledDismiss.cancel()
        uncancellableDismissGate.succeed()
        await #expect(throws: CancellationError.self) { try await midCancelledDismiss.value }
        #expect(caps.activeOverlays == [v1])
        #expect(events.count == 1)

        // Mid-flight cancellation when hook itself throws CancellationError.
        let throwingGate = Gate()
        caps.onDismissOverlay = { _ in try await throwingGate.wait() }

        let cancelledThrowingDismiss = Task { try await caps.dismissOverlay(id: v1.id) }
        await throwingGate.waitUntilEntered()
        cancelledThrowingDismiss.cancel()
        throwingGate.fail(CancellationError())
        await #expect(throws: CancellationError.self) { try await cancelledThrowingDismiss.value }
        #expect(caps.activeOverlays == [v1])
        #expect(events.count == 1)

    }

    @Test("Permission revocation clears overlays, halts in-flight commits across regrants, and stops reentrant delivery")
    func permissionRevocationInvalidatesOverlaysAndInFlightWork() async throws {

        let caps = DefaultHostCapabilities()
        caps.pushPermissions([.overlay])
        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let v1 = descriptor(title: "Before Revoke")
        let v2 = descriptor(title: "After Regrant")

        // Revocation during suspended presentOverlay prevents commit when access stays revoked.
        let revokeOnlyGate = Gate()
        caps.onPresentOverlay = { _, _ in try await revokeOnlyGate.wait() }

        let revokedPresent = Task { try await caps.presentOverlay(v1, metadata: ["gen": "0"]) }
        await revokeOnlyGate.waitUntilEntered()

        caps.pushPermissions([])
        revokeOnlyGate.succeed()
        try await revokedPresent.value
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.isEmpty)

        // Revocation during suspended presentOverlay prevents commit even if .overlay is immediately regranted.
        caps.pushPermissions([.overlay])
        let presentGate = Gate()
        caps.onPresentOverlay = { _, _ in try await presentGate.wait() }

        let pendingPresent = Task { try await caps.presentOverlay(v1, metadata: ["gen": "1"]) }
        await presentGate.waitUntilEntered()

        caps.pushPermissions([])
        caps.pushPermissions([.overlay])
        presentGate.succeed()
        try await pendingPresent.value
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.isEmpty)

        // A new present after regrant commits normally.
        caps.onPresentOverlay = { _, _ in }
        try await caps.presentOverlay(v1, metadata: ["gen": "2"])
        #expect(caps.activeOverlays == [v1])
        #expect(events.count == 1)

        // Revocation + regrant + fresh present during a suspended dismiss stops the old dismiss from deleting v2.
        let dismissGate = Gate()
        caps.onDismissOverlay = { _ in try await dismissGate.wait() }

        let staleDismiss = Task { try await caps.dismissOverlay(id: v1.id) }
        await dismissGate.waitUntilEntered()

        caps.pushPermissions([])
        #expect(caps.activeOverlays.isEmpty)

        caps.pushPermissions([.overlay])
        try await caps.presentOverlay(v2, metadata: ["gen": "3"])
        #expect(caps.activeOverlays == [v2])

        let eventsBeforeStaleDismiss = events.count
        dismissGate.succeed()
        try await staleDismiss.value
        #expect(caps.activeOverlays == [v2])
        #expect(events.count == eventsBeforeStaleDismiss)

        // Reentrant revocation during onOverlayChanged delivery stops downstream listeners from seeing the revoked event.
        sub.disconnect()
        var firstSeen = 0
        var secondSeen = 0
        let first = caps.onOverlayChanged.connect { _ in

            firstSeen += 1
            caps.pushPermissions([])

        }
        let second = caps.onOverlayChanged.connect { _ in secondSeen += 1 }
        defer { first.disconnect(); second.disconnect() }

        caps.pushOverlayUpdate(OverlaySurfaceUpdate(descriptor: v1, action: .update))
        #expect(firstSeen == 1)
        #expect(secondSeen == 0)
        #expect(caps.activeOverlays.isEmpty)

    }

    @Test("Session teardown invalidates in-flight overlay calls, delivery, and live IPC sessions")
    func sessionTeardownAndIPCLifecycle() async throws {

        let caps = DefaultHostCapabilities()
        var events: [OverlaySurfaceUpdate] = []
        let sub = caps.onOverlayChanged.connect { events.append($0) }
        defer { sub.disconnect() }

        let v1 = descriptor(title: "Session 1")
        let v2 = descriptor(title: "Session 2")

        // Teardown during suspended presentOverlay prevents stale commit.
        let presentGate = Gate()
        caps.onPresentOverlay = { _, _ in try await presentGate.wait() }

        let pendingPresent = Task { try await caps.presentOverlay(v1, metadata: ["session": "1"]) }
        await presentGate.waitUntilEntered()
        caps.invalidateSession()
        presentGate.succeed()
        try await pendingPresent.value
        #expect(caps.activeOverlays.isEmpty)
        #expect(events.isEmpty)

        // Teardown during suspended dismissOverlay does not delete a new session's same-ID overlay.
        caps.onPresentOverlay = { _, _ in }
        try await caps.presentOverlay(v1, metadata: ["session": "1"])
        #expect(caps.activeOverlays == [v1])

        let dismissGate = Gate()
        caps.onDismissOverlay = { _ in try await dismissGate.wait() }
        let pendingDismiss = Task { try await caps.dismissOverlay(id: v1.id) }
        await dismissGate.waitUntilEntered()

        caps.invalidateSession()
        #expect(caps.activeOverlays.isEmpty)

        try await caps.presentOverlay(v2, metadata: ["session": "2"])
        #expect(caps.activeOverlays == [v2])
        let eventsBeforeStaleDismiss = events.count

        dismissGate.succeed()
        try await pendingDismiss.value
        #expect(caps.activeOverlays == [v2])
        #expect(events.count == eventsBeforeStaleDismiss)

        // Reentrant invalidateSession() stops remaining listeners in the same emission.
        sub.disconnect()
        var firstSeen = 0
        var secondSeen = 0
        let first = caps.onOverlayChanged.connect { _ in

            firstSeen += 1
            caps.invalidateSession()

        }
        let second = caps.onOverlayChanged.connect { _ in secondSeen += 1 }
        defer { first.disconnect(); second.disconnect() }

        caps.pushOverlayUpdate(OverlaySurfaceUpdate(descriptor: v2, action: .update))
        #expect(firstSeen == 1)
        #expect(secondSeen == 0)
        #expect(caps.activeOverlays.isEmpty)

        // End-to-end out-of-process runner: authoritative push, revocation, teardown, and post-teardown hook failure.
        let shortID = String(UUID().uuidString.prefix(8))
        let directory = URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appending(path: "mh-\(shortID)", directoryHint: .isDirectory)
        let socket = directory.appending(path: "overlay.sock")
        let server = MacHooIPCServer(socketURL: socket)
        defer { server.stop(); try? FileManager.default.removeItem(at: directory) }
        try server.start()

        let manifest = PluginManifest(
            id: "dev.machoo.test.overlay-runner",
            name: "Overlay Runner Probe",
            version: "1.0.0",
            summary: "Verifies overlay revocation and disconnect teardown",
            requiredPermissions: [.ipc, .overlay]
        )
        let plugin = MacHooFeature(manifest: manifest) { _ in }
        let runner = MacHooOutOfProcessRunner(
            plugin: plugin,
            socketURL: socket,
            storage: InMemoryPluginStorage(pluginID: manifest.id)
        )
        server.resolvePermissions = { [weak server] _ in

            server?.setGrantedPermissions([.ipc, .overlay], for: manifest.id)
            return nil

        }

        try await runner.start()
        try await until { runner.capabilities.permissionReport?.granted == [.ipc, .overlay] }

        var runnerEvents: [OverlaySurfaceUpdate] = []
        let runnerSub = runner.capabilities.onOverlayChanged.connect { runnerEvents.append($0) }
        defer { runnerSub.disconnect() }

        let liveV1 = descriptor(id: "live-lock", pluginID: manifest.id, title: "Live Lock", level: .lockOverlay)
        let liveV2 = descriptor(id: "live-lock", pluginID: manifest.id, title: "Host Updated Lock", level: .lockOverlay)

        let sibling = descriptor(id: liveV1.id, pluginID: "dev.machoo.test.sibling", title: "Other")
        server.broadcastEvent(try HostEventPayload.encode(
            kind: .overlayChanged, value: OverlaySurfaceUpdate(descriptor: sibling, action: .present)
        ))
        _ = try await runner.client.sendRequest(.init(payload: .activityDismiss(.init(pluginID: manifest.id))))
        #expect(runner.capabilities.activeOverlays.isEmpty)
        #expect(runnerEvents.isEmpty)
        await #expect(throws: MacHooError.self) {

            try await runner.capabilities.presentOverlay(sibling, metadata: [:])

        }
        #expect(runner.capabilities.activeOverlays.isEmpty)

        server.onCapabilityRequestWithResponse = { requestID, request in

            CapabilityResponsePayload(
                inReplyTo: requestID, pluginID: request.pluginID, accepted: false,
                errorCode: .unauthorizedCapability, errorMessage: "Overlay request rejected."
            )

        }
        await #expect(throws: MacHooError.self) {

            try await runner.capabilities.presentOverlay(liveV1, metadata: [:])

        }
        #expect(runner.capabilities.activeOverlays.isEmpty)
        #expect(runnerEvents.isEmpty)
        server.onCapabilityRequestWithResponse = nil
        try await runner.capabilities.presentOverlay(liveV1, metadata: ["mode": "initial"])
        #expect(runner.capabilities.activeOverlays == [liveV1])

        server.broadcastEvent(try HostEventPayload.encode(
            kind: .overlayChanged,
            value: OverlaySurfaceUpdate(descriptor: liveV2, action: .update, metadata: ["mode": "host"])
        ))
        try await until { runner.capabilities.activeOverlays == [liveV2] }

        // Host revokes .overlay: runner clears activeOverlays and drops subsequent .overlayChanged events.
        #expect(server.setGrantedPermissions([.ipc], for: manifest.id))
        try await until { runner.capabilities.activeOverlays.isEmpty }
        server.broadcastEvent(try HostEventPayload.encode(
            kind: .overlayChanged,
            value: OverlaySurfaceUpdate(descriptor: liveV1, action: .present)
        ))
        _ = try await runner.client.sendRequest(.init(payload: .activityDismiss(.init(pluginID: manifest.id))))
        #expect(runner.capabilities.activeOverlays.isEmpty)

        // Re-grant, present again, then tear down the runner and verify disconnect clears overlays and fails new calls cleanly.
        #expect(server.setGrantedPermissions([.ipc, .overlay], for: manifest.id))
        try await until { runner.capabilities.permissionReport?.granted == [.ipc, .overlay] }
        try await runner.capabilities.presentOverlay(liveV2, metadata: ["mode": "regranted"])
        #expect(runner.capabilities.activeOverlays == [liveV2])

        await runner.stop()
        #expect(runner.capabilities.activeOverlays.isEmpty)

        let eventsAfterStop = runnerEvents.count
        await #expect(throws: MacHooError.self) {

            try await runner.capabilities.presentOverlay(liveV1, metadata: ["mode": "after-stop"])

        }
        #expect(runner.capabilities.activeOverlays.isEmpty)
        #expect(runnerEvents.count == eventsAfterStop)

    }

    private func until(_ condition: @MainActor () -> Bool) async throws {

        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {

            if ContinuousClock.now > deadline { throw MacHooEventError.timeout }
            try await Task.sleep(for: .milliseconds(2))

        }

    }

    @MainActor
    private final class Gate {

        private var arrived: CheckedContinuation<Void, Never>?
        private var release: CheckedContinuation<Void, Error>?
        private var hasArrived = false
        private var outcome: Result<Void, Error>?

        func wait() async throws {

            hasArrived = true
            if let arrived {

                self.arrived = nil
                arrived.resume()

            }
            if let outcome {

                self.outcome = nil
                return try outcome.get()

            }
            try await withCheckedThrowingContinuation { continuation in

                release = continuation

            }

        }

        func waitUntilEntered(sourceLocation: SourceLocation = #_sourceLocation) async {

            guard !hasArrived else { return }
            let timeout = Task { @MainActor [weak self] in

                do {

                    try await Task.sleep(for: .seconds(3), tolerance: .milliseconds(100))

                } catch { return }
                guard let self, let waiter = self.arrived else { return }
                self.arrived = nil
                Issue.record("The overlay hook never started.", sourceLocation: sourceLocation)
                waiter.resume()

            }
            defer { timeout.cancel() }
            await withCheckedContinuation { continuation in

                arrived = continuation

            }

        }

        func succeed() {

            if let release {

                self.release = nil
                release.resume()

            } else {

                outcome = .success(())

            }

        }

        func fail(_ error: any Error) {

            if let release {

                self.release = nil
                release.resume(throwing: error)

            } else {

                outcome = .failure(error)

            }

        }

    }

}
