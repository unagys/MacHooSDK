import Darwin
import Foundation
import MacHooSDK
import MacHooSDKTesting
import Testing

/// End-to-end integration tests for the standalone `machoo` / `machoo-dev` developer workflow.
@Suite("Standalone Project CLI Workflow", .serialized)
struct MacHooProjectIntegrationTests {

    // MARK: - Tests

    @Test("Creates, inspects, builds, and tests all 8 standalone templates cleanly")
    func testAllEightTemplatesCreateBuildAndTest() throws {

        let env       = try CLITestEnvironment()
        let workspace = try env.makeTempDirectory(prefix: "mh-templates")
        defer { try? FileManager.default.removeItem(at: workspace) }

        let cases: [(slug: String, templateArg: String, expectedTemplate: String, expectedPrefix: String)] = [
            ("starter-blank", "blank", "blank", "StarterBlank"),
            ("focus-notch", "notch", "notch", "FocusNotch"),
            ("quick-float", "floating", "floating", "QuickFloat"),
            ("2fa-widget", "desktop_widget", "desktop-widget", "Ext2faWidget"),
            ("vinyl-music", "music", "music", "VinylMusic"),
            ("status-bar", "menubar", "menu-bar", "StatusBar"),
            ("default", "automation", "automation", "ExtDefault"),
            ("pref-panel", "settings", "settings", "PrefPanel")
        ]

        // Exercise both `machoo` and `machoo-dev` executables across project creation.
        for (idx, item) in cases.enumerated() {

            let projectDir = workspace.appending(path: item.slug, directoryHint: .isDirectory)
            let useAlias   = (idx % 2 == 0)
            let created    = try env.runCLI(
                useAlias: useAlias,
                arguments: ["create", item.slug, "--template", item.templateArg, "--dir", projectDir.path],
                workingDirectory: workspace
            )
            #expect(created.status == 0, "create failed for \(item.slug): \(created.stderr)")

            // Verify Package.swift supports MACHOO_LOCAL_SDK, pins reachable public SDK revision, and embeds no local paths.
            let packageSwift = try String(contentsOf: projectDir.appending(path: "Package.swift"), encoding: .utf8)
            let homePath     = FileManager.default.homeDirectoryForCurrentUser.path
            #expect(packageSwift.contains("MACHOO_LOCAL_SDK"))
            #expect(packageSwift.contains("https://github.com/unagys/MacHooSDK.git"))
            #expect(packageSwift.contains("0f30084e1e7ba2fe7c15f8cdffdbccf61f3c9ae8"))
            #expect(!packageSwift.contains(env.sdkRootURL.path))
            #expect(!packageSwift.contains(homePath))

            // Verify generated Swift types use safe Swift identifiers (including digit-leading and keyword slugs).
            let pluginFile = projectDir
                .appending(path: "Sources/\(item.expectedPrefix)Plugin/\(item.slug).plugin.swift")
            let pluginSource = try String(contentsOf: pluginFile, encoding: .utf8)
            #expect(pluginSource.contains("public final class \(item.expectedPrefix)Plugin"))
            #expect(!pluginSource.contains(env.sdkRootURL.path))
            #expect(!pluginSource.contains(homePath))

            // Inspect descriptor statically via `--static --json`.
            let inspect = try env.runCLI(
                useAlias: true,
                arguments: ["inspect", "--static", "--json"],
                workingDirectory: projectDir
            )
            #expect(inspect.status == 0, "inspect failed for \(item.slug): \(inspect.stderr)")
            let inspectJSON = try #require(
                try JSONSerialization.jsonObject(with: Data(inspect.stdout.utf8)) as? [String: Any]
            )
            let descriptorObj = try #require(inspectJSON["descriptor"] as? [String: Any])
            #expect(descriptorObj["template"] as? String == item.expectedTemplate)

            let preview = try env.runCLI(
                useAlias: true,
                arguments: ["preview", "--self-check", "--no-build", "--sim-bin", env.simBinaryURL.path],
                workingDirectory: projectDir
            )
            #expect(preview.status == 0, "Invalid template scenario for \(item.slug): \(preview.stderr)")
            #expect(preview.stdout.contains("SELF-CHECK OK (preview)"))

            // Build and run the generated project's own Swift Testing suite independently against MACHOO_LOCAL_SDK.
            let build = try env.runCLI(
                useAlias: true,
                arguments: ["build", "--", "--build-system", "native", "-j", "4"],
                workingDirectory: projectDir
            )
            #expect(build.status == 0, "build failed for \(item.slug) (\(item.expectedTemplate)):\n\(build.stdout)\n\(build.stderr)")

            let test = try env.runCLI(
                useAlias: false,
                arguments: ["test", "--", "--build-system", "native", "-j", "4"],
                workingDirectory: projectDir
            )
            #expect(test.status == 0, "test failed for \(item.slug) (\(item.expectedTemplate)):\n\(test.stdout)\n\(test.stderr)")

        }

        // Verify `machoo list --json` discovers all 8 projects in the workspace.
        let list = try env.runCLI(
            useAlias: true,
            arguments: ["list", "--dir", workspace.path, "--json"],
            workingDirectory: workspace
        )
        #expect(list.status == 0, "list failed: \(list.stderr)")
        let listedRows = try #require(
            try JSONSerialization.jsonObject(with: Data(list.stdout.utf8)) as? [[String: Any]]
        )
        #expect(listedRows.count == cases.count)

        let templatesList = try env.runCLI(
            useAlias: true,
            arguments: ["list", "--templates", "--json"],
            workingDirectory: workspace
        )
        #expect(templatesList.status == 0)
        let templateRows = try #require(
            try JSONSerialization.jsonObject(with: Data(templatesList.stdout.utf8)) as? [[String: Any]]
        )
        #expect(templateRows.count == 8)

    }

    @Test("No-flag pack and validate preserve permissions, activation, backupSchema, and detect tampering")
    func testNoFlagPackValidateAndTampering() throws {

        let env       = try CLITestEnvironment()
        let workspace = try env.makeTempDirectory(prefix: "mh-pack-validate")
        defer { try? FileManager.default.removeItem(at: workspace) }

        // 1. Settings project preserves backupSchema, permissions, LICENSE.txt, and README.md.
        let settingsDir = workspace.appending(path: "prefs-demo", directoryHint: .isDirectory)
        let createSettings = try env.runCLI(
            useAlias: true,
            arguments: ["create", "prefs-demo", "--template", "settings", "--author", "Test Author", "--dir", settingsDir.path],
            workingDirectory: workspace
        )
        #expect(createSettings.status == 0, "\(createSettings.stderr)")

        // Before pack, no-flag `validate` must fail (missing bundle), while `--project-only` passes.
        let validateBeforePack = try env.runCLI(useAlias: true, arguments: ["validate"], workingDirectory: settingsDir)
        #expect(validateBeforePack.status != 0)
        let validateProjectOnly = try env.runCLI(useAlias: true, arguments: ["validate", "--project-only"], workingDirectory: settingsDir)
        #expect(validateProjectOnly.status == 0, "\(validateProjectOnly.stderr)")

        let packSettings = try env.runCLI(
            useAlias: true,
            arguments: ["pack", "--", "--build-system", "native", "-j", "4"],
            workingDirectory: settingsDir
        )
        #expect(packSettings.status == 0, "pack failed:\n\(packSettings.stdout)\n\(packSettings.stderr)")

        let validateAfterPack = try env.runCLI(useAlias: true, arguments: ["validate"], workingDirectory: settingsDir)
        #expect(validateAfterPack.status == 0, "\(validateAfterPack.stderr)")
        #expect(validateAfterPack.stdout.contains("VALID dev.machoo.ext.prefs-demo"))

        let bundleURL = settingsDir.appending(path: "dist/PrefsDemo.machooext", directoryHint: .isDirectory)
        let manifest  = try ExtensionBundleTool.validateBundle(at: bundleURL)
        #expect(manifest.plugin.id == "dev.machoo.ext.prefs-demo")
        #expect(manifest.plugin.author == "Test Author")
        #expect(manifest.plugin.requiredPermissions == Set([.ipc, .settingsForm]))
        #expect(manifest.backupSchema.boolKeys == ["enabled"])
        #expect(manifest.backupSchema.doubleKeys == ["refreshInterval"])
        #expect(manifest.backupSchema.stringKeys == ["accentHex"])
        #expect(manifest.licenseFile == "LICENSE.txt")
        #expect(manifest.readmeFile == "README.md")
        #expect(manifest.persistentData == nil)

        let retained = workspace.appending(path: "Retained.machooext", directoryHint: .isDirectory)
        let retainedPack = try env.runCLI(
            useAlias: true,
            arguments: [
                "pack", "--no-build", "--persistent-data", "--output", retained.path,
                "--", "--build-system", "native"
            ],
            workingDirectory: settingsDir
        )
        #expect(retainedPack.status == 0, "\(retainedPack.stderr)")
        #expect(try ExtensionBundleTool.validateBundle(at: retained).persistentData == true)

        func repack(_ destination: URL) throws -> Int32 {

            try env.runCLI(
                useAlias: true,
                arguments: ["pack", "--no-build", "--output", destination.path, "--", "--build-system", "native"],
                workingDirectory: settingsDir
            ).status

        }

        let unrelated = workspace.appending(path: "work.machooext", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: false)
        let sentinel = unrelated.appending(path: "user.txt")
        try Data("preserve".utf8).write(to: sentinel)
        #expect(try repack(unrelated) != 0)
        #expect((try? Data(contentsOf: sentinel)) == Data("preserve".utf8))
        #expect(try repack(bundleURL) == 0)
        let extra = bundleURL.appending(path: "local-notes.txt")
        try Data("local".utf8).write(to: extra)
        #expect(try repack(bundleURL) != 0)
        #expect((try? Data(contentsOf: extra)) == Data("local".utf8))
        try FileManager.default.removeItem(at: extra)

        let license = settingsDir.appending(path: "LICENSE.txt")
        let savedLicense = settingsDir.appending(path: "LICENSE.saved")
        try FileManager.default.moveItem(at: license, to: savedLicense)
        try FileManager.default.createSymbolicLink(at: license, withDestinationURL: savedLicense)
        #expect(try repack(bundleURL) != 0)
        #expect((try? ExtensionBundleTool.validateBundle(at: bundleURL)) == manifest)
        try FileManager.default.removeItem(at: license)
        try FileManager.default.moveItem(at: savedLicense, to: license)

        // Tamper with the packed executable and verify no-flag `validate` fails closed.
        let binaryInBundle = bundleURL.appending(path: "bin/\(manifest.executable)")
        try Data("#!/bin/sh\necho tampered\n".utf8).write(to: binaryInBundle)
        let tamperedValidate = try env.runCLI(useAlias: true, arguments: ["validate"], workingDirectory: settingsDir)
        #expect(tamperedValidate.status != 0)

        // 2. Automation project preserves `.onDemand` activation policy in the packed bundle.
        let autoDir = workspace.appending(path: "auto-demo", directoryHint: .isDirectory)
        #expect((try env.runCLI(
            useAlias: true,
            arguments: ["create", "auto-demo", "--template", "automation", "--dir", autoDir.path],
            workingDirectory: workspace
        )).status == 0)
        let packAuto = try env.runCLI(
            useAlias: true,
            arguments: ["pack", "--", "--build-system", "native", "-j", "4"],
            workingDirectory: autoDir
        )
        #expect(packAuto.status == 0, "\(packAuto.stderr)")
        let autoBundle = try ExtensionBundleTool.validateBundle(
            at: autoDir.appending(path: "dist/AutoDemo.machooext", directoryHint: .isDirectory)
        )
        if case .onDemand(let triggers, let timeout) = autoBundle.plugin.effectiveActivationPolicy {

            #expect(triggers.contains(.launcherQuery))
            #expect(triggers.contains(.urlRoute))
            #expect(timeout == 60)

        } else {

            Issue.record("Expected packed automation bundle to preserve .onDemand activationPolicy.")

        }

    }

    @Test("Generated runner honors start/ready, SIGUSR1 hot-reload state handoff, and SIGTERM exit over isolated IPC")
    @MainActor
    func testGeneratedRunnerHotReloadAndSignalProtocol() async throws {

        let env       = try CLITestEnvironment()
        let workspace = try env.makeTempDirectory(prefix: "mh-runner")
        defer { try? FileManager.default.removeItem(at: workspace) }

        let projectDir = workspace.appending(path: "signal-notch", directoryHint: .isDirectory)
        let created = try env.runCLI(
            useAlias: true,
            arguments: ["create", "signal-notch", "--template", "notch", "--dir", projectDir.path],
            workingDirectory: workspace
        )
        #expect(created.status == 0, "\(created.stderr)")

        let built = try env.runCLI(
            useAlias: true,
            arguments: ["build", "--", "--build-system", "native", "-j", "4"],
            workingDirectory: projectDir
        )
        #expect(built.status == 0, "\(built.stderr)")

        // Parse built binary path from `Built SignalNotchRunner -> <path>`.
        let binaryPath = try #require(
            built.stdout
                .split(whereSeparator: \.isNewline)
                .compactMap { line -> String? in
                    guard let range = line.range(of: " -> ") else { return nil }
                    return String(line[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                }
                .last
        )
        #expect(FileManager.default.isExecutableFile(atPath: binaryPath))

        // Start an isolated local IPC server strictly under /tmp (never touching default host socket).
        let shortSockDir = URL(
            fileURLWithPath: "/tmp/mh-it-\(getpid())-\(String(UUID().uuidString.prefix(6)).lowercased())",
            isDirectory: true
        )
        try FileManager.default.createDirectory(at: shortSockDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: shortSockDir) }

        let socketURL      = shortSockDir.appending(path: "host.sock")
        let reloadStateURL = shortSockDir.appending(path: "reload.json")
        let server         = MacHooIPCServer(socketURL: socketURL)
        try server.start()
        defer { server.stop() }

        func launchRunner(generation: Int) throws -> Process {

            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: binaryPath)
            var childEnv = ProcessInfo.processInfo.environment
            childEnv[MacHooSDK.socketPathEnvironmentKey]  = socketURL.path
            childEnv[MacHooSDK.reloadStateEnvironmentKey] = reloadStateURL.path
            childEnv["MACHOO_RELOAD_GENERATION"]          = String(generation)
            proc.environment    = childEnv
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError  = FileHandle.nullDevice
            try proc.run()
            return proc

        }

        // Generation 1: connects, activates, publishes activity + panel, toggles state, handles SIGUSR1.
        let gen1 = try launchRunner(generation: 1)
        defer { if gen1.isRunning { gen1.terminate() } }

        try await waitUntil(timeoutSeconds: 5.0) {
            server.connectedPlugins.contains {
                $0.pluginID == "dev.machoo.ext.signal-notch" && $0.processID == gen1.processIdentifier
                    && $0.launchGeneration == 1 && $0.isReady
            }
                && !server.activeActivities.isEmpty
                && !server.activeSurfaces.isEmpty
        }

        #expect(server.sendAction(PluginAction(pluginID: "dev.machoo.ext.signal-notch", actionID: "toggle", activityID: "session")))
        try await waitUntil(timeoutSeconds: 3.0) {
            server.activeActivities.first?.content?.badgeText == "ON"
        }

        kill(gen1.processIdentifier, SIGUSR1)
        try await waitUntil(timeoutSeconds: 3.0) { !gen1.isRunning }
        #expect(gen1.terminationStatus == 0)
        #expect(FileManager.default.fileExists(atPath: reloadStateURL.path))

        // Generation 2: restores reload state (badge "ON"), then exits cleanly on SIGTERM.
        let gen2 = try launchRunner(generation: 2)
        defer { if gen2.isRunning { gen2.terminate() } }

        try await waitUntil(timeoutSeconds: 5.0) {
            server.connectedPlugins.contains {
                $0.pluginID == "dev.machoo.ext.signal-notch" && $0.processID == gen2.processIdentifier
                    && $0.launchGeneration == 2 && $0.isReady
            }
                && server.activeActivities.first?.content?.badgeText == "ON"
        }

        kill(gen2.processIdentifier, SIGTERM)
        try await waitUntil(timeoutSeconds: 3.0) { !gen2.isRunning }
        #expect(gen2.terminationStatus == 0)

    }

    @Test("Isolated preview, inspect, and simulate self-checks never touch default host socket and report missing machoo-sim")
    func testIsolatedSimulatorWorkflowAndMissingDependency() throws {

        let env       = try CLITestEnvironment()
        let workspace = try env.makeTempDirectory(prefix: "mh-sim-check")
        defer { try? FileManager.default.removeItem(at: workspace) }

        let projectDir = workspace.appending(path: "sim-music", directoryHint: .isDirectory)
        #expect((try env.runCLI(
            useAlias: true,
            arguments: ["create", "sim-music", "--template", "music", "--dir", projectDir.path],
            workingDirectory: workspace
        )).status == 0)

        let fakeDefaultHostSocket = workspace.appending(path: "must-not-touch.sock")
        let extraEnv = [MacHooSDK.socketPathEnvironmentKey: fakeDefaultHostSocket.path]

        // 1. Preview --self-check
        let preview = try env.runCLI(
            useAlias: true,
            arguments: ["preview", "--self-check", "--no-build", "--sim-bin", env.simBinaryURL.path],
            workingDirectory: projectDir,
            extraEnvironment: extraEnv
        )
        #expect(preview.status == 0, "preview --self-check failed:\n\(preview.stdout)\n\(preview.stderr)")
        #expect(preview.stdout.contains("SELF-CHECK OK (preview)"))
        #expect(preview.stdout.contains("(isolated)"))
        #expect(!preview.stdout.contains(fakeDefaultHostSocket.path))
        let explicitProduct = try env.runCLI(
            useAlias: true,
            arguments: [
                "preview", "--package", workspace.path, "--product", "StandaloneRunner",
                "--self-check", "--no-build", "--sim-bin", env.simBinaryURL.path
            ],
            workingDirectory: workspace
        )
        #expect(explicitProduct.status == 0, "\(explicitProduct.stderr)")
        #expect(explicitProduct.stdout.contains("StandaloneRunner"))
        #expect(explicitProduct.stdout.contains("(isolated)"))
        #expect(!FileManager.default.fileExists(atPath: fakeDefaultHostSocket.path))

        // Extract the isolated socket path and confirm its temp directory was cleaned up after exit.
        if let socketLine = preview.stdout.split(whereSeparator: \.isNewline).first(where: { $0.contains("Socket   :") }),
           let pathPart = socketLine.split(separator: ":").dropFirst().first
        {

            let isolatedPath = pathPart
                .replacingOccurrences(of: "(isolated)", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            #expect(!FileManager.default.fileExists(atPath: isolatedPath))
            let parentDir = URL(fileURLWithPath: isolatedPath).deletingLastPathComponent()
            #expect(!FileManager.default.fileExists(atPath: parentDir.path))

        }

        // 2. Inspect --self-check
        let inspect = try env.runCLI(
            useAlias: true,
            arguments: ["inspect", "--self-check", "--no-build", "--sim-bin", env.simBinaryURL.path],
            workingDirectory: projectDir,
            extraEnvironment: extraEnv
        )
        #expect(inspect.status == 0, "\(inspect.stderr)")
        #expect(inspect.stdout.contains("SELF-CHECK OK (inspect)"))
        #expect(inspect.stdout.contains("Inspect  : enabled"))

        // 3. Simulate --self-check & --list
        let simulate = try env.runCLI(
            useAlias: true,
            arguments: ["simulate", "--self-check", "--no-build", "--sim-bin", env.simBinaryURL.path],
            workingDirectory: projectDir,
            extraEnvironment: extraEnv
        )
        #expect(simulate.status == 0, "\(simulate.stderr)")
        #expect(simulate.stdout.contains("SELF-CHECK OK (simulate)"))
        #expect(simulate.stdout.contains("Scenario : media-playing"))

        let scenarios = try env.runCLI(
            useAlias: true,
            arguments: ["simulate", "--list", "--json"],
            workingDirectory: projectDir
        )
        #expect(scenarios.status == 0)
        #expect(scenarios.stdout.contains("media-playing"))

        // 4. Missing simulator dependency reports a clear error and exits non-zero.
        let missingSim = try env.runCLI(
            useAlias: true,
            arguments: ["preview", "--self-check", "--no-build", "--sim-bin", "/nonexistent/path/machoo-sim"],
            workingDirectory: projectDir
        )
        #expect(missingSim.status != 0)
        #expect(missingSim.stderr.contains("Missing simulator binary"))

        // An explicit socket is never permission to replace an existing endpoint.
        let host = Data("occupied".utf8)
        try host.write(to: fakeDefaultHostSocket)
        let occupied = try env.runCLI(
            useAlias: true,
            arguments: [
                "preview", "--socket", fakeDefaultHostSocket.path,
                "--no-build", "--self-check", "--sim-bin", env.simBinaryURL.path
            ],
            workingDirectory: projectDir
        )
        #expect(occupied.status != 0)
        #expect(try Data(contentsOf: fakeDefaultHostSocket) == host)

    }

    @Test("Rejects invalid inputs, prevents clobbering existing work, and preserves legacy machoo-dev commands")
    func testInvalidInputsNoClobberAndLegacyCompatibility() throws {

        let env       = try CLITestEnvironment()
        let workspace = try env.makeTempDirectory(prefix: "mh-negative")
        defer { try? FileManager.default.removeItem(at: workspace) }

        // Invalid slugs and traversal attempts must fail closed.
        for badSlug in ["../escape", "nested/path", "---", "bad;cmd", ""] {

            let res = try env.runCLI(
                useAlias: true,
                arguments: ["create", badSlug],
                workingDirectory: workspace
            )
            #expect(res.status != 0, "Expected invalid slug '\(badSlug)' to fail.")

        }

        // Invalid template & invalid plugin ID & invalid activation mode.
        #expect((try env.runCLI(useAlias: true, arguments: ["create", "ok-slug", "--template", "not-a-template"], workingDirectory: workspace)).status != 0)
        #expect((try env.runCLI(useAlias: true, arguments: ["create", "ok-slug", "--id", "invalid_id"], workingDirectory: workspace)).status != 0)
        #expect((try env.runCLI(useAlias: true, arguments: ["create", "ok-slug", "--activation", "bogus"], workingDirectory: workspace)).status != 0)

        // No-clobber: existing project directory and non-empty directory must never be overwritten.
        let targetDir = workspace.appending(path: "keep-me", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let sentinel = targetDir.appending(path: "important.txt")
        try Data("do-not-overwrite".utf8).write(to: sentinel)

        let clobberAttempt = try env.runCLI(
            useAlias: true,
            arguments: ["create", "keep-me", "--dir", targetDir.path],
            workingDirectory: workspace
        )
        #expect(clobberAttempt.status != 0)
        #expect(try String(contentsOf: sentinel, encoding: .utf8) == "do-not-overwrite")

        // Creating the same project twice must fail without touching the first project.
        let onceDir = workspace.appending(path: "no-repeat", directoryHint: .isDirectory)
        #expect((try env.runCLI(useAlias: true, arguments: ["create", "no-repeat", "--dir", onceDir.path], workingDirectory: workspace)).status == 0)
        let readmeURL = onceDir.appending(path: "README.md")
        try Data("custom-user-edit\n".utf8).write(to: readmeURL)

        let secondAttempt = try env.runCLI(useAlias: true, arguments: ["create", "no-repeat", "--dir", onceDir.path], workingDirectory: workspace)
        #expect(secondAttempt.status != 0)
        #expect(try String(contentsOf: readmeURL, encoding: .utf8) == "custom-user-edit\n")

        // Guard against `--output .` wiping the project root during project pack.
        let unsafePackOutput = try env.runCLI(
            useAlias: true,
            arguments: ["pack", "--no-build", "--output", onceDir.path],
            workingDirectory: onceDir
        )
        #expect(unsafePackOutput.status != 0)
        #expect(FileManager.default.fileExists(atPath: readmeURL.path))

        // Corrupt machoo.project.json must surface a decode error on `dev` and `pack` instead of silently falling back.
        let corruptDir = workspace.appending(path: "corrupt-proj", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: corruptDir, withIntermediateDirectories: true)
        try Data("{not valid json".utf8).write(to: corruptDir.appending(path: "machoo.project.json"))
        let corruptDev  = try env.runCLI(useAlias: true, arguments: ["dev"], workingDirectory: corruptDir)
        let corruptPack = try env.runCLI(useAlias: true, arguments: ["pack"], workingDirectory: corruptDir)
        #expect(corruptDev.status != 0 && corruptDev.stderr.contains("Failed to decode"))
        #expect(corruptPack.status != 0 && corruptPack.stderr.contains("Failed to decode"))

        // CamelCase slug normalization preserves word boundaries (`FocusTimer` -> `focus-timer`, `FocusTimerPlugin`).
        let camelDir = workspace.appending(path: "focus-timer", directoryHint: .isDirectory)
        let camelCreate = try env.runCLI(
            useAlias: true,
            arguments: ["create", "FocusTimer", "--template", "blank", "--dir", camelDir.path],
            workingDirectory: workspace
        )
        #expect(camelCreate.status == 0, "\(camelCreate.stderr)")
        let camelPlugin = try String(
            contentsOf: camelDir.appending(path: "Sources/FocusTimerPlugin/focus-timer.plugin.swift"),
            encoding: .utf8
        )
        #expect(camelPlugin.contains("public final class FocusTimerPlugin"))

        // Missing descriptor in empty directory fails cleanly.
        let emptyDir = workspace.appending(path: "empty", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)
        #expect((try env.runCLI(useAlias: true, arguments: ["build"], workingDirectory: emptyDir)).status != 0)
        #expect((try env.runCLI(useAlias: true, arguments: ["pack"], workingDirectory: emptyDir)).status != 0)
        #expect((try env.runCLI(useAlias: true, arguments: ["validate"], workingDirectory: emptyDir)).status != 0)
        #expect((try env.runCLI(useAlias: true, arguments: ["inspect", "--static"], workingDirectory: emptyDir)).status != 0)

        // Legacy `machoo-dev init` with fixed `ondemand` template & safe identifiers & no-clobber.
        let initDir = workspace.appending(path: "legacy-init", directoryHint: .isDirectory)
        let initRes = try env.runCLI(
            useAlias: false,
            arguments: ["init", "my-route", "--template", "ondemand", "--layout", "5file", "--dir", initDir.path],
            workingDirectory: workspace
        )
        #expect(initRes.status == 0, "\(initRes.stderr)")
        let initModule = try String(contentsOf: initDir.appending(path: "Sources/my-route.module.swift"), encoding: .utf8)
        #expect(initModule.contains("public final class MyRoutePlugin"))
        #expect(initModule.contains("activationPolicy: .onDemand"))
        #expect(initModule.contains("private var routeSubscription: MacHooSubscription?"))
        #expect(initModule.contains("routeSubscription?.disconnect()"))

        let initClobber = try env.runCLI(
            useAlias: false,
            arguments: ["init", "my-route", "--template", "ondemand", "--dir", initDir.path],
            workingDirectory: workspace
        )
        #expect(initClobber.status != 0)

        // Legacy `machoo-dev pack --binary` + `machoo-dev validate <bundle>`.
        let fakeBin = workspace.appending(path: "legacy-runner")
        try Data("#!/bin/sh\necho ok\n".utf8).write(to: fakeBin)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeBin.path)
        let legacyBundle = workspace.appending(path: "Legacy.machooext", directoryHint: .isDirectory)

        let legacyPack = try env.runCLI(
            useAlias: false,
            arguments: [
                "pack",
                "--id", "com.example.legacy-tool",
                "--name", "Legacy Tool",
                "--binary", fakeBin.path,
                "--output", legacyBundle.path,
                "--activation", "onDemand",
                "--trigger", "urlRoute"
            ],
            workingDirectory: workspace
        )
        #expect(legacyPack.status == 0, "\(legacyPack.stderr)")

        let legacyValidate = try env.runCLI(
            useAlias: false,
            arguments: ["validate", legacyBundle.path],
            workingDirectory: workspace
        )
        #expect(legacyValidate.status == 0, "\(legacyValidate.stderr)")
        #expect(legacyValidate.stdout.contains("VALID com.example.legacy-tool"))
        #expect(try ExtensionBundleTool.validateBundle(at: legacyBundle).persistentData == nil)

        let binaryPack = try env.runCLI(
            useAlias: false,
            arguments: [
                "pack", "--id", "com.example.legacy-tool", "--name", "Legacy Tool", "--binary", fakeBin.path,
                "--output", legacyBundle.path, "--persistent-data"
            ],
            workingDirectory: workspace
        )
        #expect(binaryPack.status == 0, "\(binaryPack.stderr)")
        #expect(try ExtensionBundleTool.validateBundle(at: legacyBundle).persistentData == true)

    }

    // MARK: - Async Wait Helper

    @MainActor
    private func waitUntil(timeoutSeconds: TimeInterval, condition: @MainActor () -> Bool) async throws {

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {

            if condition() { return }
            try await Task.sleep(for: .milliseconds(25))

        }
        Issue.record("Timed out after \(timeoutSeconds)s waiting for expected condition.")

    }

}

// MARK: - Test Process Harness

private struct CLITestEnvironment {

    struct Result {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    let sdkRootURL: URL
    let machooBinaryURL: URL
    let machooDevBinaryURL: URL
    let simBinaryURL: URL

    init() throws {

        // `Tests/Integration/projects.integration.tests.swift` -> 3 levels up is the MacHooSDK root.
        let thisFile = URL(fileURLWithPath: #filePath)
        self.sdkRootURL = thisFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .standardizedFileURL

        let binDir = try Self.locateBuiltBinDirectory(sdkRoot: sdkRootURL)
        self.machooDevBinaryURL = binDir.appending(path: "machoo-dev", directoryHint: .notDirectory)
        let aliasCandidate      = binDir.appending(path: "machoo", directoryHint: .notDirectory)
        self.machooBinaryURL    = FileManager.default.isExecutableFile(atPath: aliasCandidate.path)
            ? aliasCandidate
            : machooDevBinaryURL
        self.simBinaryURL       = binDir.appending(path: "machoo-sim", directoryHint: .notDirectory)

        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: machooDevBinaryURL.path) else {

            throw MacHooError.ipcTransportFailed(
                reason: "Missing built machoo-dev at \(machooDevBinaryURL.path). Build products before running integration tests."
            )

        }
        guard fm.isExecutableFile(atPath: simBinaryURL.path) else {

            throw MacHooError.ipcTransportFailed(
                reason: "Missing built machoo-sim at \(simBinaryURL.path). Build products before running integration tests."
            )

        }

    }

    func makeTempDirectory(prefix: String) throws -> URL {

        let url = FileManager.default.temporaryDirectory
            .appending(path: "\(prefix)-\(UUID().uuidString.prefix(8))", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url

    }

    func runCLI(
        useAlias: Bool,
        arguments: [String],
        workingDirectory: URL,
        extraEnvironment: [String: String] = [:]
    ) throws -> Result {

        let binary  = useAlias ? machooBinaryURL : machooDevBinaryURL
        let process = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()

        var env = ProcessInfo.processInfo.environment
        env["MACHOO_LOCAL_SDK"] = sdkRootURL.path
        for (key, value) in extraEnvironment { env[key] = value }

        process.executableURL       = binary
        process.arguments           = arguments
        process.currentDirectoryURL = workingDirectory
        process.environment         = env
        process.standardOutput      = outPipe
        process.standardError       = errPipe

        let group = DispatchGroup()
        final class DataBox: @unchecked Sendable { var data = Data() }
        let outBox = DataBox()
        let errBox = DataBox()

        try process.run()

        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            outBox.data = outPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }
        group.enter()
        DispatchQueue.global(qos: .userInitiated).async {
            errBox.data = errPipe.fileHandleForReading.readDataToEndOfFile()
            group.leave()
        }

        process.waitUntilExit()
        group.wait()

        return Result(
            status: process.terminationStatus,
            stdout: String(decoding: outBox.data, as: UTF8.self),
            stderr: String(decoding: errBox.data, as: UTF8.self)
        )

    }

    private static func locateBuiltBinDirectory(sdkRoot: URL) throws -> URL {

        let fm = FileManager.default

        if let envDir = ProcessInfo.processInfo.environment["MACHOO_TEST_BIN_DIR"], !envDir.isEmpty {

            return URL(fileURLWithPath: envDir, isDirectory: true)

        }

        // Probe the directory containing the currently executing test bundle first (works for
        // arbitrary `--scratch-path` and `--build-system native` layouts).
        var cursor = Bundle.main.bundleURL.standardizedFileURL
        for _ in 0..<6 {

            let candidate = cursor.appending(path: "machoo-dev", directoryHint: .notDirectory)
            if fm.isExecutableFile(atPath: candidate.path) {

                return cursor

            }
            cursor = cursor.deletingLastPathComponent()

        }

        for relative in [
            ".build/arm64-apple-macosx/debug",
            ".build/x86_64-apple-macosx/debug",
            ".build/debug"
        ] {

            let dir = sdkRoot.appending(path: relative, directoryHint: .isDirectory)
            if fm.isExecutableFile(atPath: dir.appending(path: "machoo-dev").path) {

                return dir

            }

        }

        throw MacHooError.ipcTransportFailed(
            reason: "Could not locate built machoo-dev binary. Run 'swift build --product machoo --product machoo-dev --product machoo-sim' first or set MACHOO_TEST_BIN_DIR."
        )

    }

}
