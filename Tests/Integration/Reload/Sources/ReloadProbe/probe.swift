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
                try await services.show(
                    .expandedPanel, id: "charge", title: "Battery", node: .text(value: "\(reading.percentage)%")
                )

            }
            try await MacHooOutOfProcessRunner(plugin: feature).runUntilStopped()
            return

        }
        let sibling = CommandLine.arguments.contains("--sibling")
        let plugin = ReloadProbe(sibling: sibling)
        try await MacHooOutOfProcessRunner(plugin: plugin).runUntilStopped()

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
            category: .utilities, symbolName: "bolt", requiredPermissions: [.ipc]
        )

    }

    func activate(in context: any MacHooHostContext) async throws {

        if label == "reject" { throw MacHooServiceError.unavailable }
        value = 41
        record("activated")

    }

    func captureReloadState() -> Data? { Data([UInt8(value + 1)]) }

    func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

        if restored { record("duplicate") }
        restored = true
        value = Int(data.first ?? 0)
        record("restored")

    }

    func deactivate() async { record("stopped") }

    private func record(_ name: String) {

        let pid = ProcessInfo.processInfo.processIdentifier
        let text = "\(name) \(pid) \(label) \(sharedValue) \(value) \(Date.now.timeIntervalSince1970)\n"
        FileHandle.standardError.write(Data(text.utf8))

    }

}
