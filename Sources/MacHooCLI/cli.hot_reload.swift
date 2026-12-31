import Darwin
import Foundation
import MacHooSDK

/// Orchestrates incremental SwiftPM rebuilds and out-of-process hot-swaps against a running `MacHooIPCServer`.
///
/// Rebuilds the target executable before terminating the active child process so compilation errors
/// leave the currently running plugin surface uninterrupted.
final class HotReloadOrchestrator: @unchecked Sendable {

    // MARK: - Nested Types

    /// Captures the package, executable, socket, and watch paths for a hot-reload session.
    struct Configuration: Sendable {

        /// Root directory of the SwiftPM package to rebuild.
        let packagePath: URL

        /// Executable product name built and launched on each generation.
        let product: String

        /// Forwarded command-line arguments passed through to the child executable.
        let featureArgs: [String]

        /// Unix domain socket URL hosted by the target `MacHooIPCServer`.
        let socketURL: URL

        /// Directory tree monitored for source file modifications.
        let watchDirectory: URL

        /// A Boolean value indicating whether the session exits after launching a single build.
        let runOnce: Bool

    }

    // MARK: - Properties

    private let config: Configuration
    private let stateFileURL: URL

    // SAFETY: `HotReloadOrchestrator` is `@unchecked Sendable` despite mutable `activeProcess`
    // and `generation` because `run()` is a single-threaded blocking loop and `deinit` only runs
    // once the final reference drops. Do not dispatch methods onto concurrent queues without a lock.
    private var activeProcess: Process?
    private var generation: UInt64 = 0

    // MARK: - Lifecycle

    /// Creates a hot-reload orchestrator bound to the specified session configuration.
    ///
    /// - Parameters:
    ///   - config: Package, product, socket, and directory-watch settings for the session.
    init(config: Configuration) {

        self.config       = config
        // PID-scoped temp path so two parallel `machoo-dev` terminals don't overwrite each other's
        // serialized reload envelope mid-swap.
        self.stateFileURL = FileManager.default.temporaryDirectory
            .appending(path: "machoo-reload-\(ProcessInfo.processInfo.processIdentifier).json")

    }

    deinit {

        // Hard-stop on teardown: burning 1.5 s waiting for a SIGUSR1 handoff when no replacement
        // process will ever consume `stateFileURL` just stalls Ctrl-C exit.
        stopActiveProcess(graceful: false)
        try? FileManager.default.removeItem(at: stateFileURL)

    }

    // MARK: - Execution

    /// Builds, launches, and optionally watches the configured executable for live hot-reloads.
    ///
    /// - Throws: `MacHooError.ipcTransportFailed` if the initial SwiftPM build fails or the built
    ///   executable path cannot be resolved, or any process launch error from `Foundation.Process`.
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

        // HACK: Deliberate 450 ms stat-poll instead of kqueue/FSEvents. `kqueue` burns one FD per
        // watched file (trivial to trip `ulimit -n` in a large Swift package), and `FSEvents`
        // coalescing across editor atomic-rename saves still forces us to stat anyway.
        while true {

            Thread.sleep(forTimeInterval: 0.45)
            let nextSnapshot = watcher.fingerprint()
            if nextSnapshot == lastSnapshot { continue }

            lastSnapshot = nextSnapshot
            print("[machoo-dev] Change detected — rebuilding \(config.product)...")
            let started = Date()

            // Always compile before touching `activeProcess`: killing a healthy plugin over a
            // half-typed syntax error blanks the live surface for no reason.
            if buildProduct() {

                let elapsed = String(format: "%.2fs", Date().timeIntervalSince(started))
                print("[machoo-dev] Built in \(elapsed) — hot-swapping live (no host restart)...")
                try launchReplacement()

            } else {

                print("[machoo-dev] Build failed — keeping previous live instance running.")

            }

        }

    }

    // MARK: - Private Helpers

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

        // WARNING: `waitUntilExit()` runs before draining `pipe`. That only avoids a 64 KiB
        // kernel pipe-buffer deadlock because `--show-bin-path` emits one short path line; never
        // reuse this pattern for verbose SwiftPM output without reading concurrently first.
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

        // Resolve the output binary before signaling the old child so a broken bin-path lookup
        // leaves the previous generation alive.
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

        // Nil out `activeProcess` upfront so re-entrant teardown can never signal a recycled PID.
        guard let child = activeProcess else { return }
        activeProcess = nil

        guard child.isRunning else { return }

        if graceful {

            // SIGUSR1 asks `MacHooOutOfProcessRunner` to dump `captureReloadState()` to
            // `stateFileURL` and send `reload.notice(prepare)` so the host opens its flicker-free
            // grace window before the socket hits EOF.
            kill(child.processIdentifier, SIGUSR1)

            // HACK: `Foundation.Process` has no `waitUntilExit(timeout:)` on macOS, so we poll
            // `isRunning` in 20 ms slices up to 1.5 s before escalating to SIGTERM.
            let deadline = Date().addingTimeInterval(1.5)
            while child.isRunning && Date() < deadline {

                Thread.sleep(forTimeInterval: 0.02)

            }

        }

        if child.isRunning {

            // WARNING: `terminate()` sends SIGTERM to the direct child only (not a process group)
            // and `waitUntilExit()` blocks until reaped — a child trapping SIGTERM can wedge exit.
            child.terminate()
            child.waitUntilExit()

        }

    }

}
