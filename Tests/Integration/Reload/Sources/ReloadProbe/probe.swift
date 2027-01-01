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
