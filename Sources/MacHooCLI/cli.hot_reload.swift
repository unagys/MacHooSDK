import Darwin
import Foundation
import MacHooSDK

/// Orchestrates fast pure-SwiftPM incremental builds and zero-relog out-of-process hot-swaps
/// against a running host `MacHooIPCServer`.
final class HotReloadOrchestrator: @unchecked Sendable {

    struct Configuration: Sendable {

        let packagePath: URL
        let product: String
        let featureArgs: [String]
        let socketURL: URL
        let watchDirectory: URL
        let runOnce: Bool

    }

    private let config: Configuration
    private let stateFileURL: URL
    private var activeProcess: Process?
    private var generation: UInt64 = 0

    init(config: Configuration) {

        self.config       = config
        self.stateFileURL = FileManager.default.temporaryDirectory
            .appending(path: "machoo-reload-\(ProcessInfo.processInfo.processIdentifier).json")

    }

    deinit {

        stopActiveProcess(graceful: false)
        try? FileManager.default.removeItem(at: stateFileURL)

    }

    func run() throws {

        print("[machoo-dev] Package: \(config.packagePath.path)")
        print("[machoo-dev] Product: \(config.product)")
        print("[machoo-dev] Socket : \(config.socketURL.path)")

        guard buildProduct() else {

            throw MacHooError.ipcTransportFailed(reason: "Initial SwiftPM build failed.")

        }

        try launchReplacement()

        if config.runOnce {

            activeProcess?.waitUntilExit()
            return

        }

        let watcher = SourceDirectoryWatcher(rootURL: config.watchDirectory)
        var lastSnapshot = watcher.fingerprint()
        print("[machoo-dev] Watching \(config.watchDirectory.path) for changes (Ctrl-C to stop)...")

        while true {

            Thread.sleep(forTimeInterval: 0.45)
            let nextSnapshot = watcher.fingerprint()
            if nextSnapshot == lastSnapshot { continue }

            lastSnapshot = nextSnapshot
            print("[machoo-dev] Change detected — rebuilding \(config.product)...")
            let started = Date()

            // Build before stopping the running feature so compile errors never interrupt the live surface.
            if buildProduct() {

                let elapsed = String(format: "%.2fs", Date().timeIntervalSince(started))
                print("[machoo-dev] Built in \(elapsed) — hot-swapping live (no host restart)...")
                try launchReplacement()

            } else {

                print("[machoo-dev] Build failed — keeping previous live instance running.")

            }

        }

    }

    private func buildProduct() -> Bool {

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "swift", "build",
            "--package-path", config.packagePath.path,
            "--product", config.product
        ]
        process.standardOutput = FileHandle.standardOutput
        process.standardError  = FileHandle.standardError

        do {

            try process.run()
            process.waitUntilExit()
            return process.terminationStatus == 0

        } catch {

            fputs("[machoo-dev] Failed to run swift build: \(error)\n", stderr)
            return false

        }

    }

    private func resolveBinaryURL() throws -> URL {

        let process = Process()
        let pipe    = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = [
            "swift", "build",
            "--package-path", config.packagePath.path,
            "--show-bin-path"
        ]
        process.standardOutput = pipe

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {

            throw MacHooError.ipcTransportFailed(reason: "Failed to resolve SwiftPM bin path.")

        }

        let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        return URL(fileURLWithPath: output, isDirectory: true)
            .appending(path: config.product, directoryHint: .notDirectory)

    }

    private func launchReplacement() throws {

        let binaryURL = try resolveBinaryURL()

        if activeProcess != nil {

            stopActiveProcess(graceful: true)

        }

        generation &+= 1

        var env = ProcessInfo.processInfo.environment
        env[MacHooSDK.socketPathEnvironmentKey]  = config.socketURL.path
        env[MacHooSDK.reloadStateEnvironmentKey] = stateFileURL.path
        env["MACHOO_RELOAD_GENERATION"]          = String(generation)

        let child = Process()
        child.executableURL  = binaryURL
        child.arguments      = config.featureArgs
        child.environment    = env
        child.standardOutput = FileHandle.standardOutput
        child.standardError  = FileHandle.standardError

        try child.run()
        activeProcess = child
        print("[machoo-dev] Generation #\(generation) active (PID \(child.processIdentifier)).")

    }

    private func stopActiveProcess(graceful: Bool) {

        guard let child = activeProcess else { return }
        activeProcess = nil

        guard child.isRunning else { return }

        if graceful {

            // SIGUSR1 asks the runner to capture reload state + send reload.notice(prepare) before exiting.
            kill(child.processIdentifier, SIGUSR1)
            let deadline = Date().addingTimeInterval(1.5)
            while child.isRunning && Date() < deadline {

                Thread.sleep(forTimeInterval: 0.02)

            }

        }

        if child.isRunning {

            child.terminate()
            child.waitUntilExit()

        }

    }

}
