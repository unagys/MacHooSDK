import AppKit
import Foundation
import SwiftUI
import MacHooSDK
import MacHooSimulator

@MainActor
@main
struct MacHooSimulatorApp {

    static func main() {

        let args = Array(CommandLine.arguments.dropFirst())
        var socketURL = MacHooSDK.defaultSocketURL

        if let index = args.firstIndex(of: "--socket"), index + 1 < args.count {

            socketURL = URL(fileURLWithPath: args[index + 1])

        }

        if args.contains("--self-check") {

            let model = MacHooSimulatorModel(socketURL: socketURL)
            do {

                try model.start()
                defer { model.stop() }
                print(#"{"simulator":"ready","sdk":"\#(MacHooSDK.version)","socket":"\#(socketURL.path)"}"#)

            } catch {

                fputs("[machoo-sim] Self-check failed: \(error.localizedDescription)\n", stderr)
                exit(1)

            }
            return

        }

        let app   = NSApplication.shared
        let model = MacHooSimulatorModel(socketURL: socketURL)

        do {

            try model.start()

        } catch {

            fputs("[machoo-sim] Failed to bind socket \(socketURL.path): \(error.localizedDescription)\n", stderr)
            exit(1)

        }

        app.setActivationPolicy(.regular)
        let window = NSWindow(
            contentViewController: NSHostingController(rootView: MacHooSimulatorView(model: model))
        )
        window.title = "MacHoo Simulator (\(MacHooSDK.version))"
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)

        let delegate = SimulatorDelegate(onTerminate: { model.stop() })
        app.delegate = delegate

        withExtendedLifetime((window, delegate, model)) {
            app.run()
        }

    }

}

@MainActor
private final class SimulatorDelegate: NSObject, NSApplicationDelegate {

    private let onTerminate: @MainActor () -> Void

    init(onTerminate: @escaping @MainActor () -> Void) {

        self.onTerminate = onTerminate

    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {

        onTerminate()

    }

}
