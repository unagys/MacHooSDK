import AppKit
import Foundation
import SwiftUI
import MacHooSDK
import MacHooSimulator

/// Launches the standalone `machoo-sim` AppKit host window or runs a headless socket self-check.
@MainActor
@main
struct MacHooSimulatorApp {

    // MARK: - Entry Point

    /// Parses optional `--socket` and `--self-check` flags and runs the simulator process.
    static func main() {

        let args = Array(CommandLine.arguments.dropFirst())
        var socketURL = MacHooSDK.defaultSocketURL

        if let index = args.firstIndex(of: "--socket"), index + 1 < args.count {

            socketURL = URL(fileURLWithPath: args[index + 1])

        }

        if args.contains("--self-check") {

            // Run before touching `NSApplication.shared` so headless CI runners can verify socket
            // bind/unlink health without a WindowServer session.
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

        // Bare SwiftPM executables have no `.app` bundle or `Info.plist`; without `.regular`,
        // AppKit launches them background-only with no Dock icon and unfocusable windows.
        app.setActivationPolicy(.regular)
        let window = NSWindow(
            contentViewController: NSHostingController(rootView: MacHooSimulatorView(model: model))
        )
        window.title = "MacHoo Simulator (\(MacHooSDK.version))"
        // SAFETY: `NSWindow.isReleasedWhenClosed` defaults to `true`, which makes AppKit emit an
        // extra manual `release` on close and double-free `window` under ARC when this scope exits.
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)

        let delegate = SimulatorDelegate(onTerminate: { model.stop() })
        app.delegate = delegate

        // SAFETY: `NSApplication.delegate` is weak/unowned, and Swift's optimizer can end the
        // lifetimes of `window`, `delegate`, and `model` before `app.run()` starts pumping events.
        withExtendedLifetime((window, delegate, model)) {
            app.run()
        }

    }

}

// MARK: - Application Delegate

@MainActor
private final class SimulatorDelegate: NSObject, NSApplicationDelegate {

    // MARK: - Properties

    private let onTerminate: @MainActor () -> Void

    // MARK: - Lifecycle

    init(onTerminate: @escaping @MainActor () -> Void) {

        self.onTerminate = onTerminate

    }

    // MARK: - NSApplicationDelegate

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationWillTerminate(_ notification: Notification) {

        // Unlink the bound Unix domain socket cleanly on Cmd-Q or window close so the next launch
        // doesn't inherit a stale socket file.
        onTerminate()

    }

}
