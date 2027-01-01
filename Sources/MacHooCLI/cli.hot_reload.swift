import CryptoKit
import Darwin
import Foundation
import MacHooSDK

/// A single blocking supervisor owns one process and one known-good executable per development session.
final class HotReloadOrchestrator {

    struct Configuration: Sendable {

        let packagePath: URL
        let product: String
        let featureArgs: [String]
        let socketURL: URL
        let watchDirectory: URL
        let runOnce: Bool

    }

    private let config: Configuration
    private let wake = ReloadWake()
    private let files = FileManager.default
    private let environment = ProcessInfo.processInfo.environment
    private let directory = FileManager.default.temporaryDirectory.appending(path: "machoo-\(UUID().uuidString)")
    private var state: URL { directory.appending(path: "reload.json") }
    private var checkpoint: URL { directory.appending(path: "checkpoint.json") }
    private var active: Process?
    private var knownGood: URL?
    private var generation: UInt64 = 0
    private let developmentSession = UUID()
    private var lastReady: UInt64?
    private var failures = 0
    private var replayedCheckpointOnLastRestart = false
    private var rebuildPlan = false

    init(config: Configuration) {

        self.config = config

    }

    func run(buildInitially: Bool = true, startSimulator: ((ReloadWake) throws -> Void)? = nil) throws {

        guard !config.product.isEmpty, !config.product.contains("/"), ![".", ".."].contains(config.product)
        else { throw failure("Invalid executable name.") }
        let lock = try acquireLock()
        defer { close(lock) }
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let signals = [SIGINT, SIGTERM, SIGHUP].map { number in

            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .global())
            source.setEventHandler { [wake] in wake.signal(stop: true) }
            source.resume()
            return source

        }
        defer {

            stop(graceful: false)
            for source in signals { source.cancel() }
            try? files.removeItem(at: directory)

        }
        try startSimulator?(wake)
        guard !wake.stopped else { return }
        let shared = (environment["MACHOO_WATCH_PATHS"] ?? "").split(separator: ":").map { URL(fileURLWithPath: String($0)) }
        let watch = SourceDirectoryWatcher(
            paths: [config.watchDirectory, config.packagePath.appending(path: "Package.swift")] + shared, wake: wake
        )
        var snapshot = watch.fingerprint()
        let operation = buildInitially ? "Building" : "Loading"
        log("\(operation) \(config.product) · \(watch.fallback ? "timestamp fallback" : "FSEvents")")
        let first = try build(compile: buildInitially)
        guard !wake.stopped else { return }
        try replace(with: first)
        while !wake.stopped {

            wake.wait(fallback: !config.runOnce && watch.fallback)
            if wake.stopped { break }
            if let child = active, !child.isRunning {

                active = nil
                if config.runOnce {

                    if child.terminationStatus != 0 { throw failure("Extension exited with \(child.terminationStatus).") }
                    break

                }
                if child.terminationStatus != 0, let knownGood, failures < 2 {

                    failures += 1
                    let hasCheckpoint = files.fileExists(atPath: checkpoint.path)
                    let shouldReplay  = hasCheckpoint && !replayedCheckpointOnLastRestart
                    if hasCheckpoint && !shouldReplay {

                        // Break potential poison-checkpoint crash loops on repeated crashes without a source edit.
                        try? files.removeItem(at: checkpoint)
                        log("Discarding checkpoint after repeated crash to avoid a crash loop.")

                    }
                    log("Unexpected exit. Restart \(failures)/2\(shouldReplay ? " (checkpoint recovery)" : "").")
                    do {

                        replayedCheckpointOnLastRestart = shouldReplay
                        try launch(knownGood, replayCheckpoint: shouldReplay)

                    } catch {

                        if shouldReplay {

                            // Invalid or crashing checkpoint: discard it and fall back to a clean cold restart.
                            try? files.removeItem(at: checkpoint)
                            replayedCheckpointOnLastRestart = false
                            log("Checkpoint recovery failed (\(error.localizedDescription)). Falling back to clean restart.")
                            do {

                                try launch(knownGood, replayCheckpoint: false)

                            } catch {

                                log("Restart failed: \(error.localizedDescription)")

                            }

                        } else {

                            log("Restart failed: \(error.localizedDescription)")

                        }

                    }

                } else {

                    try? files.removeItem(at: checkpoint)
                    log("Extension stopped. Waiting for a source change.")

                }

            }
            if config.runOnce { continue }
            // Coalesce bursts from atomic saves and format-on-save without a permanent timer.
            Thread.sleep(forTimeInterval: 0.12)
            let next = watch.fingerprint()
            guard next != snapshot, !wake.stopped else { continue }
            snapshot = next
            do {

                let candidate = try build()
                if !wake.stopped { try replace(with: candidate) }

            } catch {

                if !wake.stopped {

                    log("\(error.localizedDescription) \(active?.isRunning == true ? "Previous generation running." : "Waiting for changes.")")

                }

            }

        }

    }

    private func acquireLock() throws -> Int32 {

        let identity = [
            config.socketURL.resolvingSymlinksInPath().path, config.packagePath.resolvingSymlinksInPath().path,
            config.product, environment["MACHOO_FEATURE"] ?? ""
        ].joined(separator: "\u{0}")
        let key = SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
        let url = files.temporaryDirectory.appending(path: "machoo-\(key).lock")
        let fd = open(url.path, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw failure("Cannot create the development lock.") }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_uid == geteuid(), info.st_mode & S_IFMT == S_IFREG,
            flock(fd, LOCK_EX | LOCK_NB) == 0 else {

            close(fd)
            throw failure("Another development session owns this product and host.")

        }
        // Keep the inode stable. Closing the descriptor releases the lock even after an abnormal exit.
        return fd

    }

    private func build(compile: Bool = true) throws -> URL {

        var arguments = ["swift", "build", "--package-path", config.packagePath.path]
        arguments += MacHooProjectCommands.buildOptions(overrides: [])
        let command = URL(fileURLWithPath: "/usr/bin/env")
        if compile {

            let build = Process()
            build.executableURL = command
            // SwiftPM can cache a single-file target's entry style while a broken edit lacks @main.
            // Replan the next save once so the repaired source regains -parse-as-library.
            let recovery = rebuildPlan ? ["--disable-build-manifest-caching"] : []
            build.arguments = arguments + recovery + ["--product", config.product]
            try build.run()
            build.waitUntilExit()
            rebuildPlan = build.terminationStatus != 0
            guard !rebuildPlan else { throw failure("SwiftPM build failed.") }

        }

        let resolve = Process()
        let output = Pipe()
        resolve.executableURL = command
        resolve.arguments = arguments + ["--show-bin-path"]
        resolve.standardOutput = output
        try resolve.run()
        let bytes = output.fileHandleForReading.readDataToEndOfFile()
        resolve.waitUntilExit()
        let path = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard resolve.terminationStatus == 0, path.hasPrefix("/") else { throw failure("Cannot resolve SwiftPM output.") }

        let bin = URL(fileURLWithPath: path)
        let staging = directory.appending(path: UUID().uuidString)
        try files.createDirectory(at: staging, withIntermediateDirectories: false)
        do {

            let executable = staging.appending(path: config.product)
            let product = bin.appending(path: config.product)
            guard files.isExecutableFile(atPath: product.path) else {

                throw failure("Missing built product \(config.product). Re-run without --no-build.")

            }
            try files.copyItem(at: product, to: executable)
            for item in try files.contentsOfDirectory(at: bin, includingPropertiesForKeys: nil)
                where ["bundle", "dylib", "framework"].contains(item.pathExtension) {

                try files.copyItem(at: item, to: staging.appending(path: item.lastPathComponent))

            }
            return executable

        } catch {

            try? files.removeItem(at: staging)
            throw error

        }

    }

    private func replace(with candidate: URL) throws {

        // Compilation and staging finish before the current process is asked to save state.
        try? files.removeItem(at: state)
        stop(graceful: true)
        try? files.removeItem(at: checkpoint)
        let backup = directory.appending(path: "previous.json")
        try? files.removeItem(at: backup)
        do {

            if files.fileExists(atPath: state.path) { try files.copyItem(at: state, to: backup) }
            try launch(candidate, replayCheckpoint: false)

        } catch {

            try? files.removeItem(at: candidate.deletingLastPathComponent())
            guard let knownGood, !wake.stopped else { throw error }
            log("Activation failed. Rolling back to last good executable.")
            try? files.removeItem(at: state)
            try? files.removeItem(at: checkpoint)
            if files.fileExists(atPath: backup.path) { try files.moveItem(at: backup, to: state) }
            try launch(knownGood, replayCheckpoint: false)
            failures = 0
            replayedCheckpointOnLastRestart = false
            return

        }
        if let knownGood { try? files.removeItem(at: knownGood.deletingLastPathComponent()) }
        try? files.removeItem(at: backup)
        knownGood = candidate
        failures = 0
        replayedCheckpointOnLastRestart = false

    }

    private func launch(_ executable: URL, replayCheckpoint: Bool = false) throws {

        generation &+= 1
        let ready = directory.appending(path: "ready-\(generation)")
        defer { try? files.removeItem(at: ready) }
        var env = environment
        env[MacHooSDK.socketPathEnvironmentKey] = config.socketURL.path
        env[MacHooSDK.reloadStateEnvironmentKey] = state.path
        env[PluginReloadStateStore.checkpointEnvironmentKey] = checkpoint.path
        env[PluginReloadStateStore.checkpointReplayEnvironmentKey] = replayCheckpoint ? "1" : "0"
        env["MACHOO_RELOAD_GENERATION"] = String(generation)
        env["MACHOO_PREDECESSOR"] = lastReady.map(String.init)
        env["MACHOO_DEVELOPMENT_SESSION"] = developmentSession.uuidString
        env["MACHOO_RELOAD_EPOCH"] = developmentSession.uuidString
        env["MACHOO_READY_FILE"] = ready.path
        let child = Process()
        child.executableURL = executable
        child.arguments = config.featureArgs
        child.environment = env
        child.terminationHandler = { [wake] _ in wake.signal() }
        try child.run()
        active = child
        let legacy = environment["MACHOO_LEGACY_RUNNER"] == "1"
        let deadline = ContinuousClock.now + (legacy ? .milliseconds(500) : .seconds(12))
        while child.isRunning && !wake.stopped && ContinuousClock.now < deadline {

            if (try? String(contentsOf: ready, encoding: .utf8)) == String(generation) { break }
            Thread.sleep(forTimeInterval: 0.02)

        }
        guard child.isRunning, !wake.stopped,
            legacy || (try? String(contentsOf: ready, encoding: .utf8)) == String(generation) else {

            stop(graceful: false)
            throw failure("Runner exited or failed to confirm readiness. Check host compatibility and permissions.")

        }
        lastReady = generation
        log("Generation #\(generation) \(legacy ? "running (legacy, unconfirmed)" : "ready") (PID \(child.processIdentifier)).")

    }

    private func stop(graceful: Bool) {

        guard let child = active else { return }
        active = nil
        for number in (graceful ? [SIGUSR1, SIGTERM, SIGKILL] : [SIGTERM, SIGKILL]) {

            guard child.isRunning else { return }
            kill(child.processIdentifier, number)
            let deadline = ContinuousClock.now + (number == SIGUSR1 ? .milliseconds(1500) : .milliseconds(600))
            while child.isRunning && ContinuousClock.now < deadline { Thread.sleep(forTimeInterval: 0.02) }

        }

    }

    private func failure(_ message: String) -> MacHooError { .ipcTransportFailed(reason: message) }

    private func log(_ message: String) {

        FileHandle.standardError.write(Data("[machoo-dev] \(message)\n".utf8))

    }

}
