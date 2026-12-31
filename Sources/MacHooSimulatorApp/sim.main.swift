import AppKit
import Foundation
import SwiftUI
import MacHooSDK
import MacHooSimulator

/// Launches the standalone `machoo-sim` AppKit host window or runs headless CLI diagnostics.
@MainActor
@main
struct MacHooSimulatorApp {

    // MARK: - Entry Point

    /// Parses `--socket`, `--inspect`, `--scenario`, `--list-scenarios`, `--self-check`, and `--help` flags.
    static func main() {

        let options: SimulatorLaunchOptions
        do {

            options = try SimulatorLaunchOptions.parse(Array(CommandLine.arguments.dropFirst()))

        } catch {

            fputs("[machoo-sim] \(error.localizedDescription)\n", stderr)
            exit(2)

        }

        if options.showHelp {

            print(SimulatorLaunchOptions.usageText)
            return

        }

        if options.listScenarios {

            for scenario in SimulatorScenarioCatalog.all {

                let kinds = scenario.eventKinds.map(\.rawValue).joined(separator: ", ")
                print("\(scenario.id)\t[\(scenario.category.rawValue)]\t\(scenario.title) (\(kinds))")

            }
            return

        }

        if options.selfCheck {

            // Run before touching `NSApplication.shared` so headless CI runners can verify socket
            // bind/unlink health and scenario encoding without a WindowServer session.
            let model = MacHooSimulatorModel(
                socketURL: options.socketURL,
                inspectOnStart: options.inspect
            )
            model.useLocalFixturePermissionProvider()
            do {

                try model.start()
                defer { model.stop() }

                var scenarioResult: SimulatorScenarioResult?
                if let scenarioID = options.scenarioID {

                    let result = model.runScenario(id: scenarioID)
                    scenarioResult = result
                    guard result.succeeded else {

                        fputs("[machoo-sim] Scenario '\(scenarioID)' failed: \(result.errorMessage ?? "unknown")\n", stderr)
                        exit(1)

                    }

                }

                let report = SelfCheckReport(
                    simulator: "ready",
                    sdk: MacHooSDK.version,
                    wire: MacHooSDK.protocolVersion.description,
                    socket: options.socketURL.path,
                    inspect: options.inspect,
                    scenario: scenarioResult?.scenarioID,
                    eventsDispatched: scenarioResult?.eventsDispatched
                )
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                if let data = try? encoder.encode(report), let json = String(data: data, encoding: .utf8) {

                    print(json)

                }

            } catch {

                fputs("[machoo-sim] Self-check failed: \(error.localizedDescription)\n", stderr)
                exit(1)

            }
            return

        }

        let model = MacHooSimulatorModel(
            socketURL: options.socketURL,
            inspectOnStart: options.inspect
        )
        model.useLocalFixturePermissionProvider()

        do {

            try model.start()

        } catch {

            fputs("[machoo-sim] Failed to bind socket \(options.socketURL.path): \(error.localizedDescription)\n", stderr)
            exit(1)

        }

        // The CLI binds this host before launching its runner. Broadcasting here loses every sample.
        model.startupScenarioID = options.scenarioID

        if options.headless {

            let sources = [SIGINT, SIGTERM, SIGHUP].map { number in

                signal(number, SIG_IGN)
                let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
                source.setEventHandler { CFRunLoopStop(CFRunLoopGetMain()) }
                source.resume()
                return source

            }
            let port = Port()
            RunLoop.main.add(port, forMode: .default)
            let ready = "Serving simulator on \(options.socketURL.path) (PID \(getpid()))\n"
            FileHandle.standardOutput.write(Data(ready.utf8))
            CFRunLoopRun()
            port.invalidate()
            for source in sources { source.cancel() }
            model.stop()
            return

        }

        // Bare SwiftPM executables have no `.app` bundle or `Info.plist`; without `.regular`,
        // AppKit launches them background-only with no Dock icon and unfocusable windows.
        let app = NSApplication.shared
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

// MARK: - Self-Check JSON Payload

private struct SelfCheckReport: Encodable {

    let simulator: String
    let sdk: String
    let wire: String
    let socket: String
    let inspect: Bool
    let scenario: String?
    let eventsDispatched: Int?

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
