import Foundation
import MacHooSDK
import MacHooSDKTesting
import Testing

@MainActor
@Suite("Typed system and workspace SDK services")
struct SystemServicesTests {

    private enum SampleActionError: Error, Equatable {

        case hostRejected
        case transportDown

    }

    private final class MinimalSleepCapability: SleepAssertionCapability {

        var activeAssertion: SleepAssertionState?
        func acquireAssertion(_ state: SleepAssertionState) async throws { activeAssertion = state }
        func releaseAssertion(id assertionID: String) async throws {

            if activeAssertion?.assertionID == assertionID { activeAssertion = nil }

        }

    }

    private static let allSystemAndWorkspacePermissions: Set<PluginPermission> = [
        .ipc,
        .systemEvents,
        .sleepAssertion,
        .systemStats,
        .devices,
        .network,
        .weather,
        .vpn,
        .drives,
        .activeApp,
        .clipboard,
        .focus,
        .calendar,
        .openURL,
        .windowControl,
        .runShortcuts,
        .haptics,
        .audioCue,
        .notifications,
        .transfer,
    ]

    private func makeServices(
        permissions: Set<PluginPermission> = allSystemAndWorkspacePermissions,
        pluginID: String = "dev.machoo.test.system-services"
    ) -> (MockHostContext, MacHooServices) {

        let context  = MockHostContext(pluginID: pluginID)
        let services = MacHooServices(context: context, permissions: permissions)
        return (context, services)

    }

    // MARK: - Dynamic Member Non-Shadowing & Raw Token Semantics

    @Test func dynamicMemberAccessTypesRemainUnshadowedAndRawTokensKeepLifetime() {

        let (context, services) = makeServices()

        let systemCap: any SystemEventsCapability = services.system
        let devicesCap: any DevicesCapability = services.devices
        let statsCap: any SystemStatsCapability = services.systemStats
        let networkCap: any NetworkCapability = services.network
        let vpnCap: any VPNCapability = services.vpn
        let drivesCap: any DriveCapability = services.drives
        let sleepCap: any SleepAssertionCapability = services.sleepAssertion
        let activeAppCap: any ActiveAppCapability = services.activeApp
        let clipboardCap: any ClipboardCapability = services.clipboard
        let focusCap: any FocusCapability = services.focus
        let weatherCap: any WeatherCapability = services.weather
        let calendarCap: any CalendarCapability = services.calendar
        let windowCap: any WindowControlCapability = services.windowControl
        let shortcutsCap: any ShortcutsCapability = services.shortcuts
        let hapticsCap: any HapticsCapability = services.haptics
        let notificationsCap: any NotificationBridgeCapability = services.notifications
        let transferCap: any TransferCapability = services.transfer
        let mediaCap: any MediaCapability = services.media

        #expect(systemCap === context.mockCapabilities.system)
        #expect(devicesCap === context.mockCapabilities.devices)
        #expect(statsCap === context.mockCapabilities.systemStats)
        #expect(networkCap === context.mockCapabilities.network)
        #expect(vpnCap === context.mockCapabilities.vpn)
        #expect(drivesCap === context.mockCapabilities.drives)
        #expect(sleepCap === context.mockCapabilities.sleepAssertion)
        #expect(activeAppCap === context.mockCapabilities.activeApp)
        #expect(clipboardCap === context.mockCapabilities.clipboard)
        #expect(focusCap === context.mockCapabilities.focus)
        #expect(weatherCap === context.mockCapabilities.weather)
        #expect(calendarCap === context.mockCapabilities.calendar)
        #expect(windowCap === context.mockCapabilities.windowControl)
        #expect(shortcutsCap === context.mockCapabilities.shortcuts)
        #expect(hapticsCap === context.mockCapabilities.haptics)
        #expect(notificationsCap === context.mockCapabilities.notifications)
        #expect(transferCap === context.mockCapabilities.transfer)
        #expect(mediaCap === context.mockCapabilities.media)

        // Raw MacHooSignal tokens keep their independent lifetime even when MacHooServices disconnects.
        var rawSeen: [Int] = []
        var scopedSeen: [Int] = []
        let rawToken = services.system.onBatteryChanged.connect { rawSeen.append($0.percentage) }
        services.power.battery.changes.connect { if let value = $0 { scopedSeen.append(value.percentage) } }

        context.mockCapabilities.simulateBattery(.init(percentage: 42, isCharging: false))
        services.lifetime.disconnect()
        context.mockCapabilities.simulateBattery(.init(percentage: 31, isCharging: false))

        #expect(scopedSeen == [42])
        #expect(rawSeen == [42, 31])
        #expect(services.system.onBatteryChanged.listenerCount == 1)
        rawToken.disconnect()
        #expect(services.system.onBatteryChanged.listenerCount == 0)

    }

    // MARK: - Zero Idle Subscriptions & Shared Single Upstream Listener

    @Test func lazyProjectionsAttachZeroListenersUntilObservedAndShareSingleRelay() {

        let (context, services) = makeServices()

        // Building every typed facade and event projection must allocate zero upstream listeners.
        let low20        = services.battery.below(20)
        let low10        = services.power.battery.below(10)
        let chargeEvents = services.power.chargingChanged
        let statsCPU     = services.stats.cpuAbove(80)
        let statsMem     = services.stats.memoryUsageAbove(0.8)
        let statsTherm   = services.stats.thermalStateChanged
        let devConn      = services.accessories.connected(kind: "headphones")
        let devDisc      = services.accessories.disconnected
        let devLow       = services.accessories.batteryBelow(15)
        let appTrans     = services.workspace.activeApp.transitions
        let appEntered   = services.frontmostApp.entered(bundleID: "com.apple.Safari")
        let clipUpdates  = services.workspace.clipboard.updates
        let clipText     = services.pasteboard.textChanges
        let focusOn      = services.workspace.focus.activated
        let focusOff     = services.focusMode.deactivated
        let netOn        = services.connectivity.becameOnline
        let netOff       = services.connectivity.becameOffline
        let vpnOn        = services.vpnConnection.connected
        let vpnDrop      = services.vpnConnection.dropped
        let driveMount   = services.volumes.mounted
        let driveFail    = services.volumes.ejectFailed
        let weatherCold  = services.workspace.weather.temperatureBelow(5)
        let calNext      = services.workspace.calendar.nextEventChanged()

        #expect(services.system.onBatteryChanged.listenerCount == 0)
        #expect(services.systemStats.onStatsChanged.listenerCount == 0)
        #expect(services.devices.onDevicesChanged.listenerCount == 0)
        #expect(services.activeApp.onActiveAppChanged.listenerCount == 0)
        #expect(services.clipboard.onClipboardChanged.listenerCount == 0)
        #expect(services.focus.onFocusChanged.listenerCount == 0)
        #expect(services.network.onNetworkChanged.listenerCount == 0)
        #expect(services.vpn.onVPNChanged.listenerCount == 0)
        #expect(services.drives.onDriveEvent.listenerCount == 0)
        #expect(services.weather.onWeatherChanged.listenerCount == 0)
        #expect(services.calendar.onEventsChanged.listenerCount == 0)

        let tokens: [MacHooSubscription] = [
            low20.connect { _ in },
            low10.connect { _ in },
            chargeEvents.connect { _ in },
            statsCPU.connect { _ in },
            statsMem.connect { _ in },
            statsTherm.connect { _ in },
            devConn.connect { _ in },
            devDisc.connect { _ in },
            devLow.connect { _ in },
            appTrans.connect { _ in },
            appEntered.connect { _ in },
            clipUpdates.connect { _ in },
            clipText.connect { _ in },
            focusOn.connect { _ in },
            focusOff.connect { _ in },
            netOn.connect { _ in },
            netOff.connect { _ in },
            vpnOn.connect { _ in },
            vpnDrop.connect { _ in },
            driveMount.connect { _ in },
            driveFail.connect { _ in },
            weatherCold.connect { _ in },
            calNext.connect { _ in },
        ]

        // Every underlying host signal must hold exactly one shared relay listener.
        #expect(services.system.onBatteryChanged.listenerCount == 1)
        #expect(services.systemStats.onStatsChanged.listenerCount == 1)
        #expect(services.devices.onDevicesChanged.listenerCount == 1)
        #expect(services.activeApp.onActiveAppChanged.listenerCount == 1)
        #expect(services.clipboard.onClipboardChanged.listenerCount == 1)
        #expect(services.focus.onFocusChanged.listenerCount == 1)
        #expect(services.network.onNetworkChanged.listenerCount == 1)
        #expect(services.vpn.onVPNChanged.listenerCount == 1)
        #expect(services.drives.onDriveEvent.listenerCount == 1)
        #expect(services.weather.onWeatherChanged.listenerCount == 1)
        #expect(services.calendar.onEventsChanged.listenerCount == 1)

        // Disconnecting all derived tokens releases every shared relay back to zero.
        for token in tokens { token.disconnect() }

        #expect(services.lifetime.subscriptionCount == 0)
        #expect(services.system.onBatteryChanged.listenerCount == 0)
        #expect(services.systemStats.onStatsChanged.listenerCount == 0)
        #expect(services.devices.onDevicesChanged.listenerCount == 0)
        #expect(services.activeApp.onActiveAppChanged.listenerCount == 0)
        #expect(services.clipboard.onClipboardChanged.listenerCount == 0)
        #expect(services.focus.onFocusChanged.listenerCount == 0)
        #expect(services.network.onNetworkChanged.listenerCount == 0)
        #expect(services.vpn.onVPNChanged.listenerCount == 0)
        #expect(services.drives.onDriveEvent.listenerCount == 0)
        #expect(services.weather.onWeatherChanged.listenerCount == 0)
        #expect(services.calendar.onEventsChanged.listenerCount == 0)
        _ = context

    }

    // MARK: - Battery Edge Crossing & Power Service

    @Test("A plugged-in battery with charging paused does not trigger discharge alerts")
    func adapterPowerKeepsThresholdArmed() throws {

        let (context, services) = makeServices(permissions: [.ipc, .systemEvents])
        let mock = context.mockCapabilities
        mock.simulateBattery(.init(percentage: 30, isCharging: false))
        var crossed: [Int] = []
        let subscription = services.power.battery.below(20, onlyWhileDischarging: true).connect {

            crossed.append($0.percentage)

        }
        defer { subscription.disconnect() }
        let plugged = #"{"percentage":18,"isCharging":false,"isLowPowerMode":false,"isPlugged":true}"#
        let battery = #"{"percentage":17,"isCharging":false,"isLowPowerMode":false,"isPlugged":false}"#
        let decoder = JSONDecoder()
        mock.simulateBattery(try decoder.decode(SystemBatterySnapshot.self, from: Data(plugged.utf8)))
        #expect(crossed.isEmpty)
        mock.simulateBattery(try decoder.decode(SystemBatterySnapshot.self, from: Data(battery.utf8)))
        #expect(crossed == [17])

    }

    @Test("Old and new power events retain compatible fields and reject inconsistent estimates")
    func powerEventCompatibility() throws {

        struct Legacy: Codable {

            let percentage: Int
            let isCharging: Bool
            let isLowPowerMode: Bool

        }
        let decoder = JSONDecoder()
        let encoder = JSONEncoder()
        let legacy = Legacy(percentage: 18, isCharging: true, isLowPowerMode: false)
        let old = try decoder.decode(SystemBatterySnapshot.self, from: encoder.encode(legacy))
        #expect(old.isPlugged == nil)
        #expect(old.isOnExternalPower)
        #expect(old.timeRemainingSeconds == nil && old.chargeFraction == nil)
        let modern = SystemBatterySnapshot(
            percentage: 17, isCharging: false, isLowPowerMode: true, isPlugged: false,
            chargeFraction: 0.174, timeRemainingSeconds: 1_800
        )
        let encoded = try encoder.encode(modern)
        #expect(try decoder.decode(SystemBatterySnapshot.self, from: encoded) == modern)
        let compatible = try decoder.decode(Legacy.self, from: encoded)
        #expect(compatible.percentage == 17 && !compatible.isCharging && compatible.isLowPowerMode)
        let invalid = SystemBatterySnapshot(
            percentage: 103, isCharging: false, isPlugged: true, chargeFraction: 0.8, timeRemainingSeconds: 88
        )
        #expect(invalid.percentage == 100 && invalid.chargeFraction == nil && invalid.timeRemainingSeconds == nil)
        let missing = SystemBatterySnapshot(
            percentage: 84, isCharging: false, isPlugged: false, chargeFraction: .nan, timeRemainingSeconds: .infinity
        )
        #expect(missing.chargeFraction == nil && missing.timeRemainingSeconds == nil)
        let (context, services) = makeServices(permissions: [.ipc, .systemEvents])
        let provider = context.mockCapabilities
        provider.simulateBattery(old)
        var adapters: [Bool] = []
        var charging: [Bool] = []
        services.power.pluggedChanged.connect { adapters.append($0) }
        services.power.chargingChanged.connect { charging.append($0) }
        provider.simulateBattery(.init(percentage: 18, isCharging: true, isPlugged: true))
        provider.simulateBattery(.init(percentage: 18, isCharging: false, isPlugged: true))
        provider.simulateBattery(modern)
        #expect(adapters == [true, false])
        #expect(charging == [false])
        #expect(services.power.timeRemainingSeconds == 1_800)
        #expect(services.power.isPlugged == false)

    }

    @Test func batteryBelowThresholdEdgeCrossingInitialVsFutureAndReentrancy() {

        let (context, services) = makeServices(permissions: [.ipc, .systemEvents])
        let mock = context.mockCapabilities

        // Case 1: Start above threshold; cross once, ignore staying below, re-arm above, cross again.
        mock.simulateBattery(.init(percentage: 30, isCharging: false))
        var crossed: [Int] = []
        let sub1 = services.battery.below(20).connect { snap in

            crossed.append(snap.percentage)
            // Reentrant lower reading during delivery must not double-fire.
            if snap.percentage == 19 {

                mock.simulateBattery(.init(percentage: 18, isCharging: false))

            }

        }

        #expect(crossed.isEmpty)
        mock.simulateBattery(.init(percentage: 20, isCharging: false))
        #expect(crossed.isEmpty)
        mock.simulateBattery(.init(percentage: 19, isCharging: false))
        #expect(crossed == [19])
        mock.simulateBattery(.init(percentage: 15, isCharging: false))
        #expect(crossed == [19])
        mock.simulateBattery(.init(percentage: 20, isCharging: true))
        #expect(crossed == [19])
        mock.simulateBattery(.init(percentage: 19, isCharging: false))
        #expect(crossed == [19, 19])
        sub1.disconnect()

        // Case 2: Already below threshold at subscription time -> no initial fire and no fire on further drop.
        mock.simulateBattery(.init(percentage: 15, isCharging: false))
        var alreadyLowCrossed: [Int] = []
        let sub2 = services.power.battery.below(20).connect { alreadyLowCrossed.append($0.percentage) }
        #expect(alreadyLowCrossed.isEmpty)
        mock.simulateBattery(.init(percentage: 12, isCharging: false))
        #expect(alreadyLowCrossed.isEmpty)
        mock.simulateBattery(.init(percentage: 25, isCharging: true))
        mock.simulateBattery(.init(percentage: 18, isCharging: false))
        #expect(alreadyLowCrossed == [18])
        sub2.disconnect()

        // Case 3: Discharging-only filter ignores plugged-in low battery until unplugged.
        mock.simulateBattery(.init(percentage: 14, isCharging: true))
        var dischargingCrossed: [Int] = []
        let sub3 = services.power.battery.below(20, onlyWhileDischarging: true).connect {
            dischargingCrossed.append($0.percentage)
        }
        mock.simulateBattery(.init(percentage: 13, isCharging: true))
        #expect(dischargingCrossed.isEmpty)
        mock.simulateBattery(.init(percentage: 13, isCharging: false))
        #expect(dischargingCrossed == [13])
        mock.simulateBattery(.init(percentage: 12, isCharging: false))
        #expect(dischargingCrossed == [13])
        sub3.disconnect()

        // Case 4: Cold start (initial battery == nil) fires once when first reading arrives below threshold.
        let (coldContext, coldServices) = makeServices(permissions: [.ipc, .systemEvents])
        var coldCrossed: [Int] = []
        coldServices.power.battery.below(20).connect { coldCrossed.append($0.percentage) }
        #expect(coldCrossed.isEmpty)
        coldContext.mockCapabilities.simulateBattery(.init(percentage: 12, isCharging: false))
        coldContext.mockCapabilities.simulateBattery(.init(percentage: 11, isCharging: false))
        #expect(coldCrossed == [12])

        // Case 5: Invalid thresholds attach zero listeners and never emit.
        var invalidFired = false
        for invalid in [-10, 0, 101, 500] {

            services.power.battery.below(invalid).connect { _ in invalidFired = true }

        }
        #expect(services.system.onBatteryChanged.listenerCount == 0)
        mock.simulateBattery(.init(percentage: 0, isCharging: false))
        #expect(!invalidFired)

    }

    @Test func powerSessionSignalsAndSleepAssertionsWithErrorAndCancellation() async throws {

        let (context, services) = makeServices(permissions: [.ipc, .systemEvents, .sleepAssertion])
        let mock = context.mockCapabilities

        var capsStates: [Bool?] = []
        var locks: [Bool] = []
        var sleeps: [Bool] = []
        var charging: [Bool] = []
        var lowPower: [Bool] = []

        services.power.capsLock.observe { capsStates.append($0) }
        services.power.screenLocked.changes.compactMap { $0 }.connect { locks.append($0) }
        services.power.displayAsleep.changes.compactMap { $0 }.connect { sleeps.append($0) }
        services.power.chargingChanged.connect { charging.append($0) }
        services.power.lowPowerModeChanged.connect { lowPower.append($0) }

        mock.simulateCapsLock(true)
        mock.simulateCapsLock(true)
        mock.simulateCapsLock(false)
        mock.simulateScreenLock(true)
        mock.simulateScreenLock(true)
        mock.simulateScreenLock(false)
        mock.simulateDisplaySleep(true)
        mock.simulateDisplaySleep(false)
        mock.simulateBattery(.init(percentage: 50, isCharging: true, isLowPowerMode: false))
        mock.simulateBattery(.init(percentage: 51, isCharging: true, isLowPowerMode: true))

        #expect(capsStates == [nil, true, false])
        #expect(locks == [true, false])
        #expect(sleeps == [true, false])
        #expect(charging == [true])
        #expect(lowPower == [false, true])

        // Sleep assertion validation negative cases.
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.power.preventSleep(id: "   ", mode: .display, reason: "Build")
        }
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.power.preventSleep(id: "build", mode: .display, reason: "   ")
        }
        let past = Date(timeIntervalSinceNow: -60)
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.power.preventSleep(id: "build", mode: .display, reason: "Build", expiresAt: past)
        }
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.power.allowSleep(id: "")
        }

        // Valid acquire & release.
        let future = Date(timeIntervalSinceNow: 300)
        try await services.power.preventSleep(id: "build", mode: .system, reason: "Compiling", expiresAt: future)
        #expect(services.power.activeSleepAssertion?.assertionID == "build")
        #expect(mock.acquiredSleepAssertions.count == 1)

        try await services.power.allowSleep(id: "build")
        #expect(services.power.activeSleepAssertion == nil)
        #expect(mock.releasedSleepAssertionIDs == ["build"])

        // Scoped helper always releases even when operation throws.
        await #expect(throws: SampleActionError.hostRejected) {
            _ = try await services.power.withSleepAssertion(id: "scoped", mode: .display, reason: "Export") { () -> Int in
                #expect(services.power.activeSleepAssertion?.assertionID == "scoped")
                throw SampleActionError.hostRejected
            }
        }
        #expect(mock.releasedSleepAssertionIDs.last == "scoped")

        // Action error propagation from underlying capability.
        mock.backing.onAcquireSleepAssertion = { _ in throw SampleActionError.transportDown }
        await #expect(throws: SampleActionError.transportDown) {
            try await services.power.preventSleep(id: "err", mode: .display, reason: "Retry")
        }
        #expect(services.power.activeSleepAssertion == nil)

        // Pre-cancelled task does not invoke capability.
        var acquireCalled = false
        mock.backing.onAcquireSleepAssertion = { _ in acquireCalled = true }
        let cancelledTask = Task { @MainActor in
            try await services.power.preventSleep(id: "cancel", mode: .display, reason: "Work")
        }
        cancelledTask.cancel()
        await #expect(throws: CancellationError.self) { try await cancelledTask.value }
        #expect(!acquireCalled)

    }

    @Test func repeatedReentrantDenialClearsBothListeners() {

        let provider = DefaultHostCapabilities()
        provider.pushSleepAssertion(.init(assertionID: "a", mode: .system, reason: "A"))
        var clears = 0
        let first = provider.onAssertionChanged.connect { [weak provider] state in

            guard state == nil else { return }
            clears += 1
            provider?.pushPermissions([.ipc])

        }
        let second = provider.onAssertionChanged.connect { if $0 == nil { clears += 1 } }
        defer {

            first.disconnect()
            second.disconnect()

        }
        provider.pushPermissions([.ipc])
        #expect(clears == 2)

    }

    @Test func scopedCleanupPreservesSameIDReplacement() async throws {

        let (context, services) = makeServices(permissions: [.ipc, .sleepAssertion])
        try await services.power.withSleepAssertion(id: "work", reason: "Same") {

            try await services.power.preventSleep(id: "work", reason: "Same")

        }
        #expect(context.mockCapabilities.releasedSleepAssertionIDs.isEmpty)
        #expect(services.power.activeSleepAssertion?.assertionID == "work")
        try await services.power.allowSleep(id: "work")

    }

    @Test func unchangedSnapshotOnFailedAcquireDoesNotReleasePriorOwner() async throws {

        let (context, services) = makeServices(permissions: [.ipc, .sleepAssertion])
        let mock = context.mockCapabilities
        let backing = mock.backing
        let original = SleepAssertionState(assertionID: "same", mode: .display, reason: "Work")
        backing.pushSleepAssertion(original)
        backing.onAcquireSleepAssertion = { [weak backing] _ in

            backing?.pushSleepAssertion(original)
            throw SampleActionError.hostRejected

        }
        await #expect(throws: SampleActionError.hostRejected) {

            try await services.power.preventSleep(id: "same", reason: "Work")

        }
        #expect(mock.releasedSleepAssertionIDs.isEmpty)
        #expect(services.power.activeSleepAssertion == original)

    }

    @Test func expiredPredecessorThenIdenticalRegrantReleasesOnLostReply() async throws {

        let (context, services) = makeServices(permissions: [.ipc, .sleepAssertion])
        let mock = context.mockCapabilities
        let backing = mock.backing
        let lease = SleepAssertionState(assertionID: "same", mode: .display, reason: "Work")
        backing.pushSleepAssertion(lease)
        backing.onAcquireSleepAssertion = { [weak backing] _ in

            backing?.pushSleepAssertion(nil)
            backing?.pushSleepAssertion(lease)
            throw SampleActionError.hostRejected

        }
        await #expect(throws: SampleActionError.hostRejected) {

            try await services.power.preventSleep(id: "same", reason: "Work")

        }
        #expect(mock.releasedSleepAssertionIDs == ["same"])

    }

    @Test func rejectedConcurrentReplacementDoesNotOrphanGrantedScope() async throws {

        let (context, services) = makeServices(permissions: [.ipc, .sleepAssertion])
        let mock = context.mockCapabilities
        var gate: CheckedContinuation<Void, Never>?
        mock.backing.onAcquireSleepAssertion = { state in

            if state.reason == "Replacement" { throw SampleActionError.hostRejected }
            await withCheckedContinuation { gate = $0 }

        }
        let first = Task { @MainActor in

            try await services.power.withSleepAssertion(id: "work", reason: "First") {}

        }
        try await until { gate != nil }
        let replacement = Task { @MainActor in

            try await services.power.preventSleep(id: "work", reason: "Replacement")

        }
        await Task.yield()
        gate?.resume()
        try await first.value
        await #expect(throws: SampleActionError.hostRejected) { try await replacement.value }
        #expect(mock.releasedSleepAssertionIDs == ["work"])
        #expect(services.power.activeSleepAssertion == nil)

    }

    @Test func predecessorExpiryWhileAcquiringDoesNotOrphanSuccessor() async throws {

        let (context, services) = makeServices(permissions: [.ipc, .sleepAssertion])
        let mock = context.mockCapabilities
        let backing = mock.backing
        backing.pushSleepAssertion(.init(assertionID: "old", mode: .display, reason: "Old"))
        backing.onAcquireSleepAssertion = { [weak backing] state in

            backing?.pushSleepAssertion(nil)
            backing?.pushSleepAssertion(state)

        }
        try await services.power.withSleepAssertion(id: "next", reason: "Next") {

            #expect(services.power.activeSleepAssertion?.assertionID == "next")

        }
        #expect(mock.releasedSleepAssertionIDs == ["next"])

    }

    @Test func scopedCleanupSkipsExpiredAndRevokedLeases() async throws {

        let (context, services) = makeServices(permissions: [.ipc, .sleepAssertion])
        let mock = context.mockCapabilities
        try await services.power.withSleepAssertion(id: "scoped", reason: "Short") {

            mock.backing.pushSleepAssertion(.init(assertionID: "scoped", mode: .display, reason: "Short"))
            mock.backing.pushSleepAssertion(nil)

        }
        #expect(mock.releasedSleepAssertionIDs.isEmpty)
        await #expect(throws: SampleActionError.hostRejected) {

            try await services.power.withSleepAssertion(id: "scoped", reason: "Old") {

                mock.simulatePermissions([.ipc])
                mock.simulatePermissions([.ipc, .sleepAssertion])
                try await services.power.preventSleep(id: "scoped", reason: "New")
                mock.backing.pushSleepAssertion(.init(assertionID: "scoped", mode: .display, reason: "New"))
                throw SampleActionError.hostRejected

            }

        }
        #expect(mock.releasedSleepAssertionIDs.isEmpty)
        #expect(services.power.activeSleepAssertion?.reason == "New")

    }

    @Test func unrelatedLegacyReleaseDoesNotSupersedeAcquire() async throws {

        let backing = DefaultHostCapabilities()
        backing.onAcquireSleepAssertion = { [weak backing] _ in

            try await backing?.releaseAssertion(id: "unrelated")

        }
        let lease = SleepAssertionState(assertionID: "wanted", mode: .system, reason: "Work", expiresAt: nil)
        try await backing.acquireAssertion(lease)
        #expect(backing.activeAssertion == lease)

        let first = MinimalSleepCapability()
        let other = MinimalSleepCapability()
        #expect(first.onAssertionChanged !== other.onAssertionChanged)

    }

    @Test func sleepAssertionStateTracksAuthoritativePushesAndRejectsSyntheticOrStaleWrites() async throws {

        // Source-compatibility check: a custom conformer omitting `onAssertionChanged` compiles and stays inert.
        let minimal: any SleepAssertionCapability = MinimalSleepCapability()
        #expect(minimal.onAssertionChanged.listenerCount == 0)

        let (context, services) = makeServices(permissions: [.ipc, .sleepAssertion])
        let mock = context.mockCapabilities
        let backing = mock.backing

        // Lazy subscription attaches zero listeners before connect, and legacy local writes emit no synthetic signal.
        let state = services.power.sleepAssertion
        #expect(state.current == nil)
        #expect(backing.onAssertionChanged.listenerCount == 0)

        var observed: [SleepAssertionState?] = []
        let subA = state.changes.connect { observed.append($0) }
        let subB = services.power.sleepAssertion.changes.connect { _ in }
        #expect(backing.onAssertionChanged.listenerCount == 1)

        try await services.power.preventSleep(id: "legacy-1", mode: .system, reason: "Legacy")
        #expect(services.power.activeSleepAssertion?.assertionID == "legacy-1")
        #expect(services.power.sleepAssertion.current?.assertionID == "legacy-1")
        #expect(observed.isEmpty)

        try await services.power.allowSleep(id: "legacy-1")
        #expect(services.power.activeSleepAssertion == nil)
        #expect(observed.isEmpty)

        // Initial authoritative nil snapshot does not emit a spurious nil when already inactive.
        backing.pushSleepAssertion(nil)
        #expect(observed.isEmpty)

        // Stale acquire/release replies cannot overwrite authoritative host-pushed state.
        let hostExpiry = Date(timeIntervalSinceNow: 14_400)
        let authoritative = SleepAssertionState(
            assertionID: "lease-1",
            mode: .system,
            reason: "HostCommitted",
            expiresAt: hostExpiry
        )
        backing.onAcquireSleepAssertion = { [weak backing] _ in
            backing?.pushSleepAssertion(authoritative)
        }
        try await services.power.preventSleep(id: "lease-1", mode: .system, reason: "HostCommitted", expiresAt: nil)
        #expect(services.power.sleepAssertion.current == authoritative)
        #expect(services.power.activeSleepAssertion == authoritative)
        #expect(observed == [authoritative])

        // Replaying an identical authoritative snapshot emits no duplicate signal.
        backing.pushSleepAssertion(authoritative)
        #expect(observed.count == 1)

        // Explicit release on an authoritative host clears only when host pushes nil (never locally on ack).
        backing.onReleaseSleepAssertion = { _ in }
        try await services.power.allowSleep(id: "lease-1")
        #expect(services.power.sleepAssertion.current == authoritative)
        #expect(observed.count == 1)

        backing.pushSleepAssertion(nil)
        #expect(services.power.sleepAssertion.current == nil)
        #expect(observed == [authoritative, nil])

        // Revocation disconnects the domain scope, clears low-level listeners once, and cancels pending waits.
        let active2 = SleepAssertionState(
            assertionID: "lease-2",
            mode: .display,
            reason: "BeforeRevoke",
            expiresAt: Date(timeIntervalSinceNow: 300)
        )
        backing.pushSleepAssertion(active2)
        #expect(observed == [authoritative, nil, active2])

        var rawClears: [SleepAssertionState?] = []
        let rawToken = backing.onAssertionChanged.connect { rawClears.append($0) }
        defer { rawToken.disconnect() }

        let waiter = Task { @MainActor in
            try await services.power.sleepAssertion.changes.wait(timeout: .seconds(2))
        }
        await Task.yield()

        mock.simulatePermissions([.ipc])
        await #expect(throws: CancellationError.self) { _ = try await waiter.value }
        #expect(services.power.sleepAssertion.current == nil)
        #expect(services.power.activeSleepAssertion == nil)
        #expect(state.current == nil)
        #expect(rawClears == [nil])

        // Repeated denial does not send a duplicate nil clear.
        mock.simulatePermissions([.ipc])
        #expect(rawClears == [nil])

        // Re-grant opens a fresh lifetime without resurrecting revoked subscriptions.
        mock.simulatePermissions([.ipc, .sleepAssertion])
        let freshState = services.power.sleepAssertion
        var freshObserved: [SleepAssertionState?] = []
        let freshSub = freshState.changes.connect { freshObserved.append($0) }
        let active3 = SleepAssertionState(
            assertionID: "lease-3",
            mode: .system,
            reason: "AfterRegrant",
            expiresAt: Date(timeIntervalSinceNow: 600)
        )
        backing.pushSleepAssertion(active3)
        #expect(freshObserved == [active3])
        #expect(observed.count == 3)

        subA.disconnect()
        subB.disconnect()
        freshSub.disconnect()
        services.lifetime.disconnect()
        #expect(backing.onAssertionChanged.listenerCount == 1) // only rawToken remains

    }

    // MARK: - System Stats

    @Test func systemStatsThresholdsThermalParsingAndInvalidBounds() {

        let (context, services) = makeServices(permissions: [.ipc, .systemStats])
        let mock = context.mockCapabilities

        var highCPU: [Double] = []
        var highMem: [Double] = []
        var thermals: [MacHooThermalState] = []

        services.stats.cpuAbove(75).connect { highCPU.append($0.cpuPercent) }
        services.stats.memoryUsageAbove(0.8).connect { highMem.append($0.memoryUsedMB) }
        services.stats.thermalStateChanged.connect { thermals.append($0) }

        mock.simulateSystemStats(.init(cpuPercent: 50, memoryUsedMB: 8_000, memoryTotalMB: 16_000, thermalState: "nominal"))
        #expect(services.stats.cpuPercent == 50)
        #expect(services.stats.memoryUsageRatio == 0.5)
        #expect(services.stats.thermalState == .nominal)
        #expect(services.stats.thermalState?.isElevated == false)
        #expect(highCPU.isEmpty)
        #expect(highMem.isEmpty)

        mock.simulateSystemStats(.init(cpuPercent: 85, memoryUsedMB: 14_000, memoryTotalMB: 16_000, thermalState: "serious"))
        mock.simulateSystemStats(.init(cpuPercent: 92, memoryUsedMB: 15_000, memoryTotalMB: 16_000, thermalState: "serious"))
        mock.simulateSystemStats(.init(cpuPercent: 60, memoryUsedMB: 10_000, memoryTotalMB: 16_000, thermalState: "future_level"))
        mock.simulateSystemStats(.init(cpuPercent: 80, memoryUsedMB: 14_400, memoryTotalMB: 16_000, thermalState: "critical"))

        #expect(highCPU == [85, 80])
        #expect(highMem == [14_000, 14_400])
        #expect(thermals == [.nominal, .serious, .unknown("future_level"), .critical])
        #expect(services.stats.thermalState?.isElevated == true)

        // Zero or non-finite totals return nil ratio safely.
        mock.simulateSystemStats(.init(cpuPercent: .nan, memoryUsedMB: 100, memoryTotalMB: 0, thermalState: "nominal"))
        #expect(services.stats.cpuPercent == nil)
        #expect(services.stats.memoryUsageRatio == nil)

        // Invalid thresholds attach zero listeners.
        let beforeCount = services.systemStats.onStatsChanged.listenerCount
        services.stats.cpuAbove(-1).connect { _ in Issue.record("Negative CPU threshold should not fire") }
        services.stats.cpuAbove(.nan).connect { _ in Issue.record("NaN CPU threshold should not fire") }
        services.stats.memoryUsageAbove(1.0).connect { _ in Issue.record(">= 1 memory ratio should not fire") }
        services.stats.memoryUsageAbove(-0.1).connect { _ in Issue.record("Negative memory ratio should not fire") }
        #expect(services.systemStats.onStatsChanged.listenerCount == beforeCount)

    }

    // MARK: - Bluetooth & Connected Accessories (No Fake Data)

    @Test func deviceConnectedDisconnectedFiltersAndPerDeviceBatteryCrossing() {

        let (context, services) = makeServices(permissions: [.ipc, .devices])
        let mock = context.mockCapabilities

        let podsInitial = ConnectedDeviceSnapshot(
            id: "dev-pods", name: "Studio Pods", kind: "headphones", batteryPercentage: 60, isCharging: false, isConnected: true
        )
        let mouse = ConnectedDeviceSnapshot(
            id: "dev-mouse", name: "Desk Mouse", kind: "mouse", batteryPercentage: 40, isCharging: false, isConnected: true
        )
        let dock = ConnectedDeviceSnapshot(
            id: "dev-dock", name: "Desk Dock", kind: "thunderbolt", batteryPercentage: nil, isCharging: false, isConnected: true
        )

        // Seed pods before subscribing -> initial vs future: must not emit connected for already-present pods.
        mock.simulateConnectedDevices([podsInitial])

        var allConnected: [String] = []
        var allDisconnected: [(id: String, isConnected: Bool)] = []
        var audioConnected: [String] = []
        var lowBatteryDevices: [String] = []

        services.accessories.connected.connect { allConnected.append($0.id) }
        services.accessories.disconnected.connect { allDisconnected.append(($0.id, $0.isConnected)) }
        services.connectedDevices.connected(kinds: ["HEADPHONES", "speaker"]).connect { audioConnected.append($0.id) }
        services.accessories.batteryBelow(20).connect { lowBatteryDevices.append($0.id) }

        #expect(services.devices.onDevicesChanged.listenerCount == 1)
        #expect(allConnected.isEmpty)

        // Update existing pods battery only (not a new connection), add mouse + dock.
        let podsLow = ConnectedDeviceSnapshot(
            id: "dev-pods", name: "Studio Pods", kind: "headphones", batteryPercentage: 15, isCharging: false, isConnected: true
        )
        mock.simulateConnectedDevices([podsLow, mouse, dock])
        #expect(allConnected == ["dev-mouse", "dev-dock"])
        #expect(audioConnected.isEmpty)
        #expect(lowBatteryDevices == ["dev-pods"])

        // Staying low does not re-fire batteryBelow.
        let podsLower = ConnectedDeviceSnapshot(
            id: "dev-pods", name: "Studio Pods", kind: "headphones", batteryPercentage: 12, isCharging: false, isConnected: true
        )
        mock.simulateConnectedDevices([podsLower, mouse, dock])
        #expect(lowBatteryDevices == ["dev-pods"])

        // Disconnect mouse by omission, and disconnect pods explicitly via isConnected == false.
        let podsDisconnected = ConnectedDeviceSnapshot(
            id: "dev-pods", name: "Studio Pods", kind: "headphones", batteryPercentage: 12, isCharging: false, isConnected: false
        )
        mock.simulateConnectedDevices([podsDisconnected, dock])
        #expect(allDisconnected.map(\.id) == ["dev-pods", "dev-mouse"])
        #expect(allDisconnected.allSatisfy { $0.isConnected == false })
        #expect(services.accessories.current.map(\.id) == ["dev-dock"])
        #expect(services.accessories.device(id: "dev-dock")?.batteryPercentage == nil)

        // Reconnect pods -> fires connected + audio filter; duplicate IDs in payload handled safely without crashing.
        let podsReconnected = ConnectedDeviceSnapshot(
            id: "dev-pods", name: "Studio Pods", kind: "headphones", batteryPercentage: 18, isCharging: false, isConnected: true
        )
        mock.simulateConnectedDevices([podsReconnected, podsReconnected, dock])
        #expect(allConnected == ["dev-mouse", "dev-dock", "dev-pods"])
        #expect(audioConnected == ["dev-pods"])
        #expect(lowBatteryDevices == ["dev-pods", "dev-pods"])

        // Empty filter strings attach zero listeners.
        let countBefore = services.devices.onDevicesChanged.listenerCount
        services.accessories.connected(kind: "   ").connect { _ in Issue.record("Empty kind should be inert") }
        services.accessories.disconnected(id: "").connect { _ in Issue.record("Empty id should be inert") }
        services.accessories.connected(kinds: ["", "  "]).connect { _ in Issue.record("Empty kinds should be inert") }
        #expect(services.devices.onDevicesChanged.listenerCount == countBefore)

    }

    // MARK: - Active App Transitions (Not Fake Launches)

    @Test func activeAppTransitionsDistinguishBundleSwitchFromWindowUpdates() {

        let (context, services) = makeServices(permissions: [.ipc, .activeApp])
        let mock = context.mockCapabilities

        let editor1 = ActiveAppSnapshot(
            bundleID: "com.example.Editor", localizedName: "Editor", windowTitle: nil, isFullScreen: false
        )
        mock.simulateActiveApp(editor1)

        var transitions: [ActiveAppTransition] = []
        var enteredBrowser: [String] = []
        var leftEditor: [String] = []
        var fullScreen: [Bool] = []

        services.workspace.activeApp.transitions.connect { transitions.append($0) }
        services.frontmostApp.entered(bundleID: "com.example.Browser").connect { enteredBrowser.append($0.localizedName) }
        services.frontmostApp.left(bundleID: "com.example.Editor").connect { leftEditor.append($0.current.bundleID) }
        services.workspace.activeApp.fullScreenChanged.connect { fullScreen.append($0) }

        #expect(services.workspace.activeApp.windowTitle == nil)
        #expect(services.workspace.activeApp.isFrontmost(bundleID: "com.example.Editor"))
        #expect(transitions.isEmpty)

        // Same app changes fullscreen state -> not a bundle transition, but fullscreen event fires.
        let editorFull = ActiveAppSnapshot(
            bundleID: "com.example.Editor", localizedName: "Editor", windowTitle: nil, isFullScreen: true
        )
        mock.simulateActiveApp(editorFull)
        #expect(transitions.isEmpty)
        #expect(fullScreen == [true])

        // Switch to Browser -> fires transition, enteredBrowser, leftEditor, and fullscreen=false.
        let browser = ActiveAppSnapshot(
            bundleID: "com.example.Browser", localizedName: "Browser", windowTitle: "Docs", isFullScreen: false
        )
        mock.simulateActiveApp(browser)
        #expect(transitions.count == 1)
        #expect(transitions[0].previous == editorFull)
        #expect(transitions[0].current == browser)
        #expect(transitions[0].didSwitchApplication)
        #expect(enteredBrowser == ["Browser"])
        #expect(leftEditor == ["com.example.Browser"])
        #expect(fullScreen == [true, false])

    }

    // MARK: - Clipboard Updates, Redaction & Write Validation

    @Test func clipboardUpdatesRedactionAndWriteBounds() async throws {

        let (context, services) = makeServices(permissions: [.ipc, .clipboard])
        let mock = context.mockCapabilities

        let initial = ClipboardEntrySnapshot(
            text: "secret-initial-token", sourceBundleID: nil, observedAt: Date(timeIntervalSince1970: 100)
        )
        mock.simulateClipboard(initial)

        // Metadata never exposes raw clipboard text in description.
        let meta = try #require(services.workspace.clipboard.latestMetadata)
        #expect(meta.sourceBundleID == nil)
        #expect(meta.utf8ByteCount == "secret-initial-token".utf8.count)
        #expect(!meta.description.contains("secret-initial-token"))
        #expect(meta.description.contains("redacted"))

        var allUpdates: [String] = []
        var textChanges: [String] = []
        var fromNotes: [String] = []
        var metaUpdates: [ClipboardMetadata] = []

        services.workspace.clipboard.updates.connect { allUpdates.append($0.text) }
        services.pasteboard.textChanges.connect { textChanges.append($0) }
        services.workspace.clipboard.updates(fromBundleID: "com.apple.Notes").connect { fromNotes.append($0.text) }
        services.workspace.clipboard.metadataUpdates.connect { metaUpdates.append($0) }

        // Initial clipboard is not replayed on future-only streams.
        #expect(allUpdates.isEmpty)
        #expect(textChanges.isEmpty)

        // Same text copied again at later timestamp -> updates fires, textChanges deduplicates.
        mock.simulateClipboard(.init(text: "secret-initial-token", sourceBundleID: nil, observedAt: Date(timeIntervalSince1970: 110)))
        #expect(allUpdates == ["secret-initial-token"])
        #expect(textChanges.isEmpty)
        #expect(fromNotes.isEmpty)

        // Redacted sourceBundleID == nil must never match a specific bundle filter.
        mock.simulateClipboard(.init(text: "hello", sourceBundleID: nil, observedAt: Date(timeIntervalSince1970: 120)))
        mock.simulateClipboard(.init(text: "from-notes", sourceBundleID: "com.apple.Notes", observedAt: Date(timeIntervalSince1970: 130)))
        #expect(textChanges == ["hello", "from-notes"])
        #expect(fromNotes == ["from-notes"])
        #expect(metaUpdates.count == 3)
        #expect(metaUpdates.allSatisfy { !$0.description.contains("from-notes") })

        // Valid write succeeds; > 64 KiB rejected without touching capability.
        try await services.workspace.clipboard.copy("copied-output")
        #expect(mock.writtenClipboardTexts == ["copied-output"])

        let oversized = String(repeating: "a", count: 65_537)
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.workspace.clipboard.copy(oversized)
        }
        #expect(mock.writtenClipboardTexts == ["copied-output"])

        // Capability error propagates verbatim.
        mock.backing.onWriteClipboard = { _ in throw SampleActionError.hostRejected }
        await #expect(throws: SampleActionError.hostRejected) {
            try await services.workspace.clipboard.copy("fail")
        }

    }

    // MARK: - Focus, Network, VPN & Drives

    @Test func focusNetworkVPNAndDrivesSemanticsAndActions() async throws {

        let (context, services) = makeServices(permissions: [.ipc, .focus, .network, .vpn, .drives])
        let mock = context.mockCapabilities

        // Focus: initial inactive -> activate Work -> switch to Deep Work -> deactivate.
        mock.simulateFocus(.init(isActive: false))
        var focusActivated: [String?] = []
        var focusDeactivatedCount = 0
        var workActivatedCount = 0
        services.workspace.focus.activated.connect { focusActivated.append($0.name) }
        services.workspace.focus.deactivated.connect { _ in focusDeactivatedCount += 1 }
        services.focusMode.activated(named: "work").connect { _ in workActivatedCount += 1 }

        mock.simulateFocus(.init(isActive: false))
        #expect(focusDeactivatedCount == 0)
        mock.simulateFocus(.init(isActive: true, name: "Work", symbolName: "briefcase.fill"))
        mock.simulateFocus(.init(isActive: true, name: "Work", symbolName: "briefcase.fill"))
        mock.simulateFocus(.init(isActive: true, name: nil, symbolName: nil))
        mock.simulateFocus(.init(isActive: false))
        #expect(focusActivated == ["Work", nil])
        #expect(workActivatedCount == 1)
        #expect(focusDeactivatedCount == 1)

        // Network: online/offline edges, interface changes, redacted SSID preserved as nil.
        mock.simulateNetwork(.init(isOnline: true, interfaceKind: .wifi, networkName: nil, hasInternetReachability: true, isExpensive: false))
        #expect(services.connectivity.networkName == nil)
        var onlineCount = 0
        var offlineCount = 0
        var interfaces: [NetworkInterfaceKind] = []
        services.connectivity.becameOnline.connect { _ in onlineCount += 1 }
        services.connectivity.becameOffline.connect { _ in offlineCount += 1 }
        services.connectivity.interfaceChanged.connect { interfaces.append($0) }

        mock.simulateNetwork(.init(isOnline: true, interfaceKind: .ethernet, networkName: nil, hasInternetReachability: true, isExpensive: false))
        mock.simulateNetwork(.init(isOnline: false, interfaceKind: .none, networkName: nil, hasInternetReachability: false, isExpensive: false))
        mock.simulateNetwork(.init(isOnline: true, interfaceKind: .cellular, networkName: nil, hasInternetReachability: true, isExpensive: true))
        #expect(onlineCount == 1)
        #expect(offlineCount == 1)
        #expect(interfaces == [.ethernet, .none, .cellular])
        #expect(services.connectivity.isExpensive == true)

        // VPN: connected/disconnected/dropped edges, duration calculation, refresh + error propagation.
        let startedAt = Date(timeIntervalSince1970: 1_000)
        var vpnConnectedIDs: [String] = []
        var vpnDroppedIDs: [String] = []
        var vpnDisconnectedCount = 0
        services.vpnConnection.connected.connect { vpnConnectedIDs.append($0.id) }
        services.vpnConnection.dropped.connect { vpnDroppedIDs.append($0.id) }
        services.vpnConnection.disconnected.connect { _ in vpnDisconnectedCount += 1 }

        mock.simulateVPN(.init(id: "wg0", name: "Office", state: .connecting))
        mock.simulateVPN(.init(id: "wg0", name: "Office", state: .connected, serverAddress: nil, connectedSince: startedAt))
        mock.simulateVPN(.init(id: "wg0", name: "Office", state: .connected, serverAddress: nil, connectedSince: startedAt))
        #expect(services.vpnConnection.isConnected == true)
        #expect(services.vpnConnection.connectedDuration(at: Date(timeIntervalSince1970: 1_125)) == 125)
        mock.simulateVPN(.init(id: "wg0", name: "Office", state: .dropped))
        mock.simulateVPN(.init(id: "wg0", name: "Office", state: .disconnected))
        #expect(vpnConnectedIDs == ["wg0"])
        #expect(vpnDroppedIDs == ["wg0"])
        #expect(vpnDisconnectedCount == 1)
        #expect(services.vpnConnection.connectedDuration(at: Date(timeIntervalSince1970: 1_200)) == nil)

        try await services.vpnConnection.refresh()
        #expect(mock.vpnRefreshCount == 1)
        mock.backing.onRefreshVPN = { throw SampleActionError.transportDown }
        await #expect(throws: SampleActionError.transportDown) { try await services.vpnConnection.refresh() }

        // Drives: event filters + token-forwarding eject + stale/empty negative checks.
        var mountedNames: [String] = []
        var failedReasons: [String?] = []
        services.volumes.mounted.connect { mountedNames.append($0.name) }
        services.volumes.ejectFailed.connect { failedReasons.append($0.failureReason) }

        let driveMounted = MountedDriveEvent(
            volumeUUID: "VOL-1", connectionToken: "epoch-42", name: "Backup", mountPath: "/Volumes/Backup", kind: .mounted
        )
        let driveFailed = MountedDriveEvent(
            volumeUUID: "VOL-1", connectionToken: "epoch-42", name: "Backup", mountPath: "/Volumes/Backup",
            kind: .ejectFailed, failureReason: "File in use"
        )
        let driveEjected = MountedDriveEvent(
            volumeUUID: "VOL-1", connectionToken: nil, name: "Backup", mountPath: "/Volumes/Backup", kind: .ejected
        )
        mock.simulateDriveEvent(driveMounted)
        mock.simulateDriveEvent(driveFailed)
        #expect(mountedNames == ["Backup"])
        #expect(failedReasons == ["File in use"])

        try await services.volumes.eject(driveMounted)
        #expect(mock.ejectedDriveRequests.count == 1)
        #expect(mock.ejectedDriveRequests[0].volumeUUID == "VOL-1")
        #expect(mock.ejectedDriveRequests[0].connectionToken == "epoch-42")

        await #expect(throws: MacHooServiceError.unavailable) { try await services.volumes.eject(driveEjected) }
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.volumes.eject(volumeUUID: " ", connectionToken: "epoch-42")
        }
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.volumes.eject(volumeUUID: "VOL-1", connectionToken: "   ")
        }

    }

    // MARK: - Weather & Calendar

    @Test func weatherPermissionAndCalendarQueries() {

        // Weather carries a location. Neither general system events nor outbound networking is consent.
        let (weatherCtx, weatherServices) = makeServices(permissions: [.ipc, .weather])
        let (netCtx, netServices) = makeServices(permissions: [.ipc, .network])
        let (sysCtx, sysServices) = makeServices(permissions: [.ipc, .systemEvents])
        let (noneCtx, noneServices) = makeServices(permissions: [.ipc])

        let cold = WeatherSnapshot(
            locationName: "Current Location", temperatureCelsius: 2.0,
            conditionSymbol: "cloud.rain", conditionSummary: "Rain",
            updatedAt: Date(timeIntervalSince1970: 500)
        )
        let warm = WeatherSnapshot(
            locationName: "Current Location", temperatureCelsius: 22.0,
            conditionSymbol: "sun.max", conditionSummary: "Clear",
            updatedAt: Date(timeIntervalSince1970: 600)
        )

        var coldHits: [Double] = []
        weatherServices.workspace.weather.temperatureBelow(5).connect { coldHits.append($0.temperatureCelsius) }
        weatherCtx.mockCapabilities.simulateWeather(warm)
        weatherCtx.mockCapabilities.simulateWeather(cold)
        weatherCtx.mockCapabilities.simulateWeather(.init(
            locationName: "Current Location", temperatureCelsius: 1.0,
            conditionSymbol: "snow", conditionSummary: "Snow",
            updatedAt: Date(timeIntervalSince1970: 700)
        ))
        #expect(coldHits == [2.0])
        #expect(weatherServices.workspace.weather.temperatureCelsius == 1.0)
        #expect(weatherServices.workspace.weather.temperatureFahrenheit == 33.8)

        netCtx.mockCapabilities.simulateWeather(warm)
        #expect(netServices.weatherConditions.current == nil)
        sysCtx.mockCapabilities.simulateWeather(warm)
        #expect(sysServices.weatherConditions.current == nil)
        weatherCtx.mockCapabilities.simulateWeather(warm)
        #expect(weatherServices.weatherConditions.temperatureCelsius == 22.0)

        noneCtx.mockCapabilities.simulateWeather(warm)
        #expect(noneServices.workspace.weather.current == nil)
        noneServices.workspace.weather.temperatureBelow(30).connect { _ in Issue.record("Undeclared weather should stay inert") }
        #expect(noneServices.weather.onWeatherChanged.listenerCount == 0)

        // Calendar deterministic time queries and safe meeting URL filtering.
        let (calCtx, calServices) = makeServices(permissions: [.ipc, .calendar])
        let now = Date(timeIntervalSince1970: 10_000)
        let ongoing = CalendarEventSummary(
            id: "e-ongoing", title: "Busy", startDate: now.addingTimeInterval(-300),
            endDate: now.addingTimeInterval(300), isAllDay: false, meetingURL: "javascript:alert(1)"
        )
        let allDay = CalendarEventSummary(
            id: "e-allday", title: "Holiday", startDate: now.addingTimeInterval(60),
            endDate: now.addingTimeInterval(86_400), isAllDay: true, meetingURL: nil
        )
        let standup = CalendarEventSummary(
            id: "e-standup", title: "Standup", startDate: now.addingTimeInterval(600),
            endDate: now.addingTimeInterval(1_800), isAllDay: false, meetingURL: "https://meet.example.com/room"
        )
        let later = CalendarEventSummary(
            id: "e-later", title: "Retro", startDate: now.addingTimeInterval(7_200),
            endDate: now.addingTimeInterval(9_000), isAllDay: false, meetingURL: "file:///etc/passwd"
        )

        var nextIDs: [String?] = []
        calServices.workspace.calendar.nextEventChanged(at: { now }, includeAllDay: false).connect {
            nextIDs.append($0?.id)
        }
        calCtx.mockCapabilities.simulateCalendar([later, standup, allDay, ongoing])

        #expect(calServices.schedule.ongoingEvents(at: now).map(\.id) == ["e-ongoing"])
        #expect(calServices.schedule.nextEvent(at: now)?.id == "e-allday")
        #expect(calServices.schedule.nextEvent(at: now, includeAllDay: false)?.id == "e-standup")
        #expect(calServices.schedule.events(within: 1_000, at: now, includeAllDay: false).map(\.id) == ["e-standup"])
        #expect(calServices.schedule.events(within: -10, at: now).isEmpty)

        // Unsafe javascript:/file: URLs are skipped; valid https meeting URL is returned.
        let meeting = calServices.schedule.nextMeeting(at: now)
        #expect(meeting?.event.id == "e-standup")
        #expect(meeting?.url.absoluteString == "https://meet.example.com/room")
        #expect(nextIDs == ["e-standup"])

    }

    // MARK: - Workspace Convenience Actions, Missing Declarations & Inactive Scopes

    @Test func workspaceActionsValidatePermissionsInputsAndPropagateErrors() async throws {

        let (context, services) = makeServices()
        let mock = context.mockCapabilities

        let goodURL = try #require(URL(string: "https://example.com/docs"))
        let badURL  = try #require(URL(string: "file:///etc/passwd"))
        try await services.workspace.openURL(goodURL)
        #expect(mock.openedURLs == [goodURL])
        await #expect(throws: MacHooServiceError.invalidValue) { try await services.workspace.openURL(badURL) }

        try await services.workspace.openApplication(bundleID: "com.apple.Calendar")
        #expect(mock.openedAppBundleIDs == ["com.apple.Calendar"])
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.workspace.openApplication(bundleID: "not a bundle")
        }

        mock.stubActiveWindowFrame = WindowFrameSnapshot(
            ownerBundleID: "com.apple.Safari", x: 0, y: 0, width: 1200, height: 800, displayID: "1"
        )
        let frame = try await services.workspace.activeWindowFrame()
        #expect(frame?.ownerBundleID == "com.apple.Safari")
        try await services.workspace.snapWindow(.leftHalf)
        #expect(mock.performedWindowSnaps == [.leftHalf])

        try await services.workspace.runShortcut(named: "Morning Prep", input: "go")
        #expect(mock.runShortcutCalls.count == 1)
        #expect(mock.runShortcutCalls[0].name == "Morning Prep")
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.workspace.runShortcut(named: "--inject")
        }
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.workspace.runShortcut(named: "Valid", input: String(repeating: "x", count: 16_385))
        }

        try services.workspace.playHaptic(.success)
        try services.workspace.playSoundCue(.subtle)
        #expect(mock.playedHaptics == [.success])
        #expect(mock.playedSoundCues == [.subtle])

        let notification = LocalNotificationRequest(id: "n1", title: "Done", body: "Completed")
        try await services.workspace.postNotification(notification)
        #expect(mock.postedNotifications == [notification])

        let fileURL = URL(fileURLWithPath: "/tmp/example.txt")
        try await services.workspace.revealFile(at: fileURL)
        #expect(mock.revealedFileURLs == [fileURL])
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.workspace.revealFile(at: goodURL)
        }

        // Action error propagation from underlying provider.
        mock.backing.onRunShortcut = { _, _ in throw SampleActionError.hostRejected }
        await #expect(throws: SampleActionError.hostRejected) {
            try await services.workspace.runShortcut(named: "Morning Prep")
        }

    }

    @Test func missingDeclarationsAndLateInactiveReadsAndWaitsAreProtected() async throws {

        // 1. Missing declarations block every read, subscription, wait, and command.
        let (undeclaredCtx, undeclared) = makeServices(permissions: [.ipc])
        let uMock = undeclaredCtx.mockCapabilities
        uMock.simulateBattery(.init(percentage: 10, isCharging: false))
        uMock.simulateSystemStats(.init(cpuPercent: 99, memoryUsedMB: 15_000, memoryTotalMB: 16_000))
        uMock.simulateConnectedDevices([.init(id: "d1", name: "Pods", kind: "headphones", batteryPercentage: 10)])
        uMock.simulateActiveApp(.init(bundleID: "com.apple.Safari", localizedName: "Safari", windowTitle: "Secret"))
        uMock.simulateClipboard(.init(text: "sensitive-clipboard-value"))
        uMock.simulateFocus(.init(isActive: true, name: "Work"))
        uMock.simulateNetwork(.init(isOnline: true, interfaceKind: .wifi, networkName: "CorpWiFi"))
        uMock.simulateVPN(.init(id: "v1", name: "Corp", state: .connected, serverAddress: "10.0.0.1"))
        uMock.simulateWeather(.init(locationName: "Home", temperatureCelsius: 15, conditionSymbol: "sun.max", conditionSummary: "Clear"))
        uMock.simulateCalendar([.init(id: "c1", title: "Private", startDate: .now, endDate: .now.addingTimeInterval(60))])

        #expect(undeclared.power.battery.current == nil)
        #expect(undeclared.power.capsLock.current == nil)
        #expect(undeclared.power.screenLocked.current == nil)
        #expect(undeclared.power.displayAsleep.current == nil)
        #expect(undeclared.power.activeSleepAssertion == nil)
        #expect(undeclared.stats.current == nil)
        #expect(undeclared.accessories.current.isEmpty)
        #expect(undeclared.workspace.activeApp.current == nil)
        #expect(undeclared.workspace.clipboard.current == nil)
        #expect(undeclared.workspace.clipboard.text == nil)
        #expect(undeclared.workspace.clipboard.latestMetadata == nil)
        #expect(undeclared.workspace.focus.current == nil)
        #expect(undeclared.connectivity.current == nil)
        #expect(undeclared.vpnConnection.current == nil)
        #expect(undeclared.workspace.weather.current == nil)
        #expect(undeclared.workspace.calendar.upcoming.isEmpty)

        // Observe & connect attach zero listeners and never replay sensitive data.
        var leaked = false
        undeclared.power.battery.observe { _ in leaked = true }
        undeclared.stats.snapshot.observe { _ in leaked = true }
        undeclared.accessories.connected.connect { _ in leaked = true }
        undeclared.workspace.activeApp.state.observe { _ in leaked = true }
        undeclared.workspace.clipboard.latest.observe { _ in leaked = true }
        undeclared.workspace.focus.state.observe { _ in leaked = true }
        undeclared.connectivity.state.observe { _ in leaked = true }
        undeclared.vpnConnection.state.observe { _ in leaked = true }
        undeclared.volumes.mounted.connect { _ in leaked = true }
        undeclared.workspace.weather.state.observe { _ in leaked = true }
        undeclared.workspace.calendar.events.observe { _ in leaked = true }

        #expect(!leaked)
        #expect(undeclared.lifetime.subscriptionCount == 0)
        #expect(undeclared.system.onBatteryChanged.listenerCount == 0)
        #expect(undeclared.clipboard.onClipboardChanged.listenerCount == 0)
        #expect(undeclared.activeApp.onActiveAppChanged.listenerCount == 0)

        await #expect(throws: MacHooEventError.inactive) {
            _ = try await undeclared.workspace.clipboard.updates.wait(timeout: .seconds(1))
        }
        await #expect(throws: MacHooServiceError.undeclared(.sleepAssertion)) {
            try await undeclared.power.preventSleep(id: "s1", mode: .display, reason: "Reason")
        }
        await #expect(throws: MacHooServiceError.undeclared(.clipboard)) {
            try await undeclared.workspace.clipboard.copy("x")
        }
        await #expect(throws: MacHooServiceError.undeclared(.vpn)) {
            try await undeclared.vpnConnection.refresh()
        }
        await #expect(throws: MacHooServiceError.undeclared(.drives)) {
            try await undeclared.volumes.eject(volumeUUID: "VOL-1", connectionToken: "tok")
        }
        await #expect(throws: MacHooServiceError.undeclared(.openURL)) {
            try await undeclared.workspace.openApplication(bundleID: "com.apple.Safari")
        }
        await #expect(throws: MacHooServiceError.undeclared(.windowControl)) {
            try await undeclared.workspace.snapWindow(.maximize)
        }
        await #expect(throws: MacHooServiceError.undeclared(.runShortcuts)) {
            try await undeclared.workspace.runShortcut(named: "Test")
        }
        #expect(throws: MacHooServiceError.undeclared(.haptics)) {
            try undeclared.workspace.playHaptic(.subtle)
        }

        // 2. Late reads, waits, subscriptions, and actions after scope deactivation fail closed.
        let (activeCtx, active) = makeServices()
        let aMock = activeCtx.mockCapabilities
        aMock.simulateBattery(.init(percentage: 65, isCharging: false))
        aMock.simulateClipboard(.init(text: "private-copy", sourceBundleID: "com.apple.Notes"))
        aMock.simulateActiveApp(.init(bundleID: "com.apple.Notes", localizedName: "Notes"))
        aMock.simulateSystemStats(.init(cpuPercent: 12, memoryUsedMB: 4_000, memoryTotalMB: 16_000))
        aMock.simulateFocus(.init(isActive: true, name: "Personal"))
        aMock.simulateNetwork(.init(isOnline: true, interfaceKind: .wifi, networkName: "Home"))
        aMock.simulateVPN(.init(id: "v2", name: "HomeVPN", state: .connected))
        aMock.simulateWeather(.init(locationName: "City", temperatureCelsius: 20, conditionSymbol: "sun.max", conditionSummary: "Clear"))
        aMock.simulateCalendar([.init(id: "c2", title: "Sync", startDate: .now, endDate: .now.addingTimeInterval(60))])
        aMock.simulateConnectedDevices([.init(id: "d2", name: "Keyboard", kind: "keyboard", batteryPercentage: 90)])

        // Capture state handles BEFORE disconnecting to verify late reads on retained handles also redact.
        let heldBattery   = active.power.battery
        let heldClipboard = active.workspace.clipboard.latest
        let heldActiveApp = active.workspace.activeApp.state
        let heldStats     = active.stats.snapshot
        let heldDevices   = active.accessories.all
        let heldCalendar  = active.workspace.calendar.events

        let waitingTask = Task { try await active.workspace.clipboard.updates.wait() }
        try await until { active.clipboard.onClipboardChanged.listenerCount == 1 }

        active.lifetime.disconnect()

        await #expect(throws: CancellationError.self) { _ = try await waitingTask.value }
        #expect(heldBattery.current == nil)
        #expect(heldClipboard.current == nil)
        #expect(heldActiveApp.current == nil)
        #expect(heldStats.current == nil)
        #expect(heldDevices.current.isEmpty)
        #expect(heldCalendar.current.isEmpty)
        #expect(active.workspace.clipboard.text == nil)
        #expect(active.workspace.focus.current == nil)
        #expect(active.connectivity.current == nil)
        #expect(active.vpnConnection.current == nil)
        #expect(active.workspace.weather.current == nil)

        await #expect(throws: MacHooEventError.inactive) {
            _ = try await active.power.battery.below(20).wait(timeout: .seconds(1))
        }
        await #expect(throws: MacHooServiceError.inactive) {
            try await active.workspace.clipboard.copy("stale")
        }
        await #expect(throws: MacHooServiceError.inactive) {
            try await active.vpnConnection.refresh()
        }

        // Deactivation mid-flight during an awaited command throws MacHooServiceError.inactive.
        let (midCtx, midServices) = makeServices(permissions: [.ipc, .vpn])
        midCtx.mockCapabilities.backing.onRefreshVPN = {
            midServices.lifetime.disconnect()
        }
        await #expect(throws: MacHooServiceError.inactive) {
            try await midServices.vpnConnection.refresh()
        }

    }

    @Test func genericOperatorsWeakLifetimeReleaseAndMidFlightCancellation() async throws {

        // MacHooEvents.transitions, crossing, leaving and MacHooState.transitions / atOrAbove.
        let owner  = MacHooLifetime()
        let signal = MacHooSignal<Int>()
        let events = owner.events(signal)
        var pairs: [MacHooTransition<Int>] = []
        var highs: [Int] = []
        var lows: [Int] = []

        events.transitions(initial: 0).connect { pairs.append($0) }
        events.crossing(initial: false) { $0 >= 10 }.connect { highs.append($0) }
        events.leaving(initial: true) { $0 >= 10 }.connect { lows.append($0) }

        signal.emit(5)
        signal.emit(10)
        signal.emit(12)
        signal.emit(4)
        #expect(pairs == [
            MacHooTransition(previous: 0, current: 5),
            MacHooTransition(previous: 5, current: 10),
            MacHooTransition(previous: 10, current: 12),
            MacHooTransition(previous: 12, current: 4),
        ])
        #expect(highs == [10])
        #expect(lows == [5, 4])
        owner.disconnect()

        let (context, services) = makeServices(permissions: [.ipc, .systemEvents, .sleepAssertion, .notifications, .drives, .haptics])
        let mock = context.mockCapabilities

        var recovered: [Int] = []
        services.power.battery.atOrAbove(80).connect { recovered.append($0.percentage) }
        mock.simulateBattery(.init(percentage: 60, isCharging: true))
        mock.simulateBattery(.init(percentage: 80, isCharging: true))
        mock.simulateBattery(.init(percentage: 85, isCharging: true))
        #expect(recovered == [80])

        // Mid-flight cancellation during preventSleep releases the assertion and throws CancellationError.
        var gate: CheckedContinuation<Void, Never>?
        mock.backing.onAcquireSleepAssertion = { _ in
            await withCheckedContinuation { gate = $0 }
        }
        let acquireTask = Task { @MainActor in
            try await services.power.preventSleep(id: "in-flight", mode: .display, reason: "Export")
        }
        try await until { gate != nil }
        acquireTask.cancel()
        gate?.resume()
        await #expect(throws: CancellationError.self) { try await acquireTask.value }
        #expect(mock.releasedSleepAssertionIDs.contains("in-flight"))

        // withSleepAssertion propagates release failure on normal operation completion.
        mock.backing.onAcquireSleepAssertion = nil
        mock.backing.onReleaseSleepAssertion = { _ in throw SampleActionError.transportDown }
        await #expect(throws: SampleActionError.transportDown) {
            _ = try await services.power.withSleepAssertion(id: "rel-fail", mode: .system, reason: "Sync") { 42 }
        }
        mock.backing.onReleaseSleepAssertion = nil
        #expect(services.power.activeSleepAssertion?.assertionID == "rel-fail")

        // allowSleep checks permission declaration before input validation.
        let (_, noSleep) = makeServices(permissions: [.ipc])
        await #expect(throws: MacHooServiceError.undeclared(.sleepAssertion)) {
            try await noSleep.power.allowSleep(id: "")
        }

        // Control characters in drive UUID / token and invalid LocalNotificationRequest fail validation.
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.volumes.eject(volumeUUID: "VOL\n1", connectionToken: "tok")
        }
        await #expect(throws: MacHooServiceError.invalidValue) {
            try await services.volumes.eject(volumeUUID: "VOL-1", connectionToken: "tok\0bad")
        }
        await #expect(throws: MacHooError.self) {
            try await services.workspace.postNotification(LocalNotificationRequest(id: "bad", title: "   "))
        }

        // playSoundCue accepts .haptics when .audioCue is not separately declared.
        try services.workspace.playSoundCue(.success)
        #expect(mock.playedSoundCues == [.success])

        // Holding derived event projections does not strongly retain MacHooServices.
        weak var weakServices: MacHooServices?
        let heldVPN: MacHooEvents<VPNSnapshot>
        let heldApp: MacHooEvents<ActiveAppTransition>
        let heldFocus: MacHooEvents<FocusStateSnapshot>
        do {

            let (_, ephemeral) = makeServices()
            weakServices = ephemeral
            heldVPN      = ephemeral.vpnConnection.connected
            heldApp      = ephemeral.workspace.activeApp.transitions
            heldFocus    = ephemeral.workspace.focus.activated

        }
        #expect(weakServices == nil)
        heldVPN.connect { _ in Issue.record("Released service should be inert") }
        heldApp.connect { _ in Issue.record("Released service should be inert") }
        heldFocus.connect { _ in Issue.record("Released service should be inert") }

    }

    @Test func documentationSnippetsCompileAndRun() async throws {

        let (context, services) = makeServices()
        let mock = context.mockCapabilities

        var lowBatteryPercent: Int?
        var thermalElevated: Bool?
        var lockObserved: Bool?
        services.power.battery.below(20, onlyWhileDischarging: true).connect { snapshot in
            lowBatteryPercent = snapshot.percentage
        }
        services.stats.cpuAbove(85).connect { sample in
            thermalElevated = sample.parsedThermalState.isElevated
        }
        services.power.screenLocked.changes.compactMap { $0 }.connect { locked in
            lockObserved = locked
        }

        mock.simulateBattery(.init(percentage: 18, isCharging: false))
        mock.simulateSystemStats(.init(cpuPercent: 91, memoryUsedMB: 8_000, memoryTotalMB: 16_000, thermalState: "serious"))
        mock.simulateScreenLock(true)

        #expect(lowBatteryPercent == 18)
        #expect(thermalElevated == true)
        #expect(lockObserved == true)

        try await services.power.withSleepAssertion(
            id: "export-job",
            mode: .display,
            reason: "Exporting project archive",
            expiresAt: Date(timeIntervalSinceNow: 600)
        ) {
            try await services.workspace.postNotification(
                LocalNotificationRequest(id: "export-done", title: "Export Complete")
            )
        }
        #expect(mock.postedNotifications.last?.id == "export-done")
        #expect(mock.releasedSleepAssertionIDs.last == "export-job")

        var metDesc: String?
        services.workspace.clipboard.metadataUpdates.connect { metadata in
            metDesc = metadata.description
        }
        mock.simulateClipboard(.init(text: "sensitive", sourceBundleID: nil))
        #expect(metDesc == "ClipboardMetadata(bytes: 9, source: redacted)")

    }

    private func until(_ condition: @MainActor () -> Bool) async throws {

        let deadline = ContinuousClock.now + .seconds(2)
        while !condition() {

            if ContinuousClock.now > deadline { throw MacHooEventError.timeout }
            try await Task.sleep(for: .milliseconds(2))

        }

    }

}
