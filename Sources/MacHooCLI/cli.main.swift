import Darwin
import Foundation
import MacHooSDK

/// Dispatches `machoo` / `machoo-dev` command-line subcommands for standalone projects, hot-reload, packaging, signing, and testing.
@main
struct MacHooCLI {

    private static var invocationName: String {

        let raw = CommandLine.arguments.first.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "machoo-dev"
        return raw.isEmpty ? "machoo-dev" : raw

    }

    // MARK: - Entry Point

    /// Parses process arguments and executes the requested CLI subcommand.
    static func main() {

        let args = Array(CommandLine.arguments.dropFirst())
        guard let command = args.first else {

            printUsage()
            exit(0)

        }

        do {

            switch command {
            case "create":
                try MacHooProjectCommands.runCreate(Array(args.dropFirst()))
            case "build":
                try MacHooProjectCommands.runBuild(Array(args.dropFirst()))
            case "preview":
                try MacHooProjectCommands.runPreview(Array(args.dropFirst()))
            case "list":
                try MacHooProjectCommands.runList(Array(args.dropFirst()))
            case "inspect":
                try MacHooProjectCommands.runInspect(Array(args.dropFirst()))
            case "simulate":
                try MacHooProjectCommands.runSimulate(Array(args.dropFirst()))
            case "dev":
                try runDev(Array(args.dropFirst()))
            case "status":
                try runStatus(Array(args.dropFirst()))
            case "doctor":
                try runDoctor(Array(args.dropFirst()))
            case "install":
                try runInstall(Array(args.dropFirst()))
            case "uninstall":
                try runUninstall(Array(args.dropFirst()))
            case "logs":
                try runLogs(Array(args.dropFirst()))
            case "init":
                try runInit(Array(args.dropFirst()))
            case "pack":
                try runPack(Array(args.dropFirst()))
            case "validate":
                try runValidate(Array(args.dropFirst()))
            case "keygen":
                try runKeygen(Array(args.dropFirst()))
            case "sign":
                try runSign(Array(args.dropFirst()))
            case "verify-signature":
                try runVerifySignature(Array(args.dropFirst()))
            case "crl":
                try runCRL(Array(args.dropFirst()))
            case "test":
                try runTest(Array(args.dropFirst()))
            case "--help", "-h", "help":
                printUsage()
            default:
                fputs("Unknown command '\(command)'.\n", stderr)
                printUsage()
                // BSD `EX_USAGE` from <sysexits.h>; distinguishes bad CLI invocation from runtime failure.
                exit(64)
            }

        } catch {

            fputs("[\(invocationName)] Error: \(error.localizedDescription)\n", stderr)
            exit(1)

        }

    }

    // MARK: - Subcommands

    private static func runDev(_ args: [String]) throws {

        var packagePath         = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        var hasExplicitPackage  = false
        var projectPath: String?
        var product             = ""
        var watchDir: URL?
        var socketURL           = MacHooSDK.defaultSocketURL
        var featureArgs: [String] = []
        var runOnce             = false

        var index = 0
        while index < args.count {

            let arg = args[index]
            switch arg {
            case "--project":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --project.") }
                projectPath = args[index]
            case "--package":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --package.") }
                packagePath        = URL(fileURLWithPath: args[index])
                hasExplicitPackage = true
            case "--product":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --product.") }
                product = args[index]
            case "--watch":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --watch.") }
                watchDir = URL(fileURLWithPath: args[index])
            case "--socket":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --socket.") }
                socketURL = URL(fileURLWithPath: args[index])
            case "--once":
                runOnce = true
            case "--":
                // Stop parsing CLI flags so child options (e.g. `--socket` or `--once`) pass through verbatim.
                featureArgs = Array(args[(index + 1)...])
                index = args.count
                continue
            default:
                featureArgs.append(arg)
            }
            index += 1

        }

        if let projectPath {

            let project = try ResolvedMacHooProject.resolve(explicitPath: projectPath)
            if !hasExplicitPackage { packagePath = project.rootURL }
            if product.isEmpty { product = project.descriptor.package.executableProduct }
            if watchDir == nil { watchDir = project.watchDirectoryURL }
            if !project.descriptor.package.launchArguments.isEmpty {

                featureArgs = project.descriptor.package.launchArguments + featureArgs

            }

        } else if product.isEmpty {

            let searchStart = hasExplicitPackage ? packagePath : URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            if let project = try ResolvedMacHooProject.discoverUpward(from: searchStart) {

                packagePath = project.rootURL
                product     = project.descriptor.package.executableProduct
                if watchDir == nil { watchDir = project.watchDirectoryURL }
                if !project.descriptor.package.launchArguments.isEmpty {

                    featureArgs = project.descriptor.package.launchArguments + featureArgs

                }

            }

        }

        guard !product.isEmpty else {

            throw MacHooError.invalidWirePayload(
                reason: "Specify --product <ExecutableName> or run inside a project containing \(MacHooProjectDescriptor.fileName)."
            )

        }

        let orchestrator = HotReloadOrchestrator(
            config: .init(
                packagePath: packagePath,
                product: product,
                featureArgs: featureArgs,
                socketURL: socketURL,
                watchDirectory: watchDir ?? packagePath,
                runOnce: runOnce
            )
        )
        try orchestrator.run()

    }

    private static func runStatus(_ args: [String]) throws {

        var socketURL = MacHooSDK.defaultSocketURL
        if let idx = args.firstIndex(of: "--socket"), idx + 1 < args.count {

            socketURL = URL(fileURLWithPath: args[idx + 1])

        }

        // SAFETY: `lstat` refuses to chase symlinks when checking socket ownership (`st_uid == geteuid()`).
        // WARNING: An orphaned stale socket left behind after a host `SIGKILL` still looks like
        // `S_IFSOCK` owned by us — this deliberately avoids dialing `connect()` so status probes
        // never disturb a live server's accept loop.
        var info = stat()
        let exists = lstat(socketURL.path, &info) == 0 && (info.st_mode & S_IFMT) == S_IFSOCK
        let owned  = exists && info.st_uid == geteuid()

        print("MacHooSDK \(MacHooSDK.version) (wire \(MacHooSDK.protocolVersion))")
        print("Socket : \(socketURL.path)")
        print("Status : \(owned ? "host listening" : "not running")")

    }

    private static func runInit(_ args: [String]) throws {

        guard let name = args.first, !name.isEmpty, !name.hasPrefix("-") else {

            throw MacHooError.invalidWirePayload(reason: "Usage: \(invocationName) init <FeatureName> [--template <notch|shelf|launcher|menubar|mcp|widget|panel|settings|ondemand>] [--layout 5file] [--dir <path>] [--force]")

        }

        let identity = try MacHooProjectIdentity(
            rawSlug: name,
            pluginID: nil
        )
        let slug      = identity.canonicalSlug
        let typeName  = identity.swiftPrefix
        let titleLit  = MacHooProjectIdentity.swiftStringLiteral(identity.displayName)
        let pluginID  = "dev.machoo.feature.\(slug)"
        try PluginManifest.validatePluginID(pluginID)

        var destination = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appending(path: slug, directoryHint: .isDirectory)
        var template          = "notch"
        var useFiveFileLayout = false
        var forceOverwrite    = false

        if let idx = args.firstIndex(of: "--dir"), idx + 1 < args.count {

            destination = URL(fileURLWithPath: args[idx + 1], isDirectory: true)

        }
        if let idx = args.firstIndex(of: "--template"), idx + 1 < args.count {

            template = args[idx + 1].lowercased()

        }
        if let idx = args.firstIndex(of: "--layout"), idx + 1 < args.count {

            useFiveFileLayout = args[idx + 1].lowercased() == "5file"

        }
        if args.contains("--force") {

            forceOverwrite = true

        }

        let sourcesDir = destination.appending(path: "Sources", directoryHint: .isDirectory)
        let testsDir   = destination.appending(path: "Tests", directoryHint: .isDirectory)

        let permissionList: String
        let activationPolicyLine: String
        let extraProperties: String
        let deactivateBlock: String
        let activationSnippet: String
        let toolPrefix = slug.replacingOccurrences(of: "-", with: "_")

        switch template {
        case "shelf":
            permissionList       = "[.ipc, .shelfWidget]"
            activationPolicyLine = ""
            extraProperties      = ""
            deactivateBlock      = ""
            activationSnippet    = """
                try await context.capabilities.surfaces.publishSurface(
                    SurfaceUpsertPayload(
                        pluginID: manifest.id,
                        surfaceID: "shelf",
                        kind: .shelfWidget,
                        title: \(titleLit),
                        acceptsFileDrops: true,
                        acceptedFileTypes: ["public.data"],
                        node: MacHooDropZone(id: "drop", title: "Drop files for \(identity.displayName)", actionID: "handle-drop")
                    )
                )
            """
        case "launcher":
            permissionList       = "[.ipc, .launcher]"
            activationPolicyLine = ""
            extraProperties      = ""
            deactivateBlock      = ""
            activationSnippet    = """
                try await context.capabilities.surfaces.syncContributions(
                    ContributionSyncPayload(
                        pluginID: manifest.id,
                        launcherItems: [
                            LauncherItemContribution(id: "open", title: "Run \(identity.displayName)", actionID: "run")
                        ],
                        supportsLiveLauncherQuery: true
                    )
                )
            """
        case "menubar", "menu-bar":
            permissionList       = "[.ipc, .menuBarExtra]"
            activationPolicyLine = ""
            extraProperties      = ""
            deactivateBlock      = ""
            activationSnippet    = """
                try await context.capabilities.surfaces.publishSurface(
                    SurfaceUpsertPayload(
                        pluginID: manifest.id,
                        surfaceID: "menubar",
                        kind: .menuBarExtra,
                        title: \(titleLit),
                        symbolName: "sparkles",
                        node: MacHooText("\(identity.displayName) ready")
                    )
                )
            """
        case "mcp":
            permissionList       = "[.ipc, .mcpTools]"
            activationPolicyLine = ""
            extraProperties      = ""
            deactivateBlock      = ""
            activationSnippet    = """
                try await context.capabilities.surfaces.syncContributions(
                    ContributionSyncPayload(
                        pluginID: manifest.id,
                        mcpTools: [
                            MCPToolContribution(
                                name: "\(toolPrefix)_status",
                                title: "\(identity.displayName) Status",
                                description: "Returns status from \(identity.displayName)."
                            )
                        ]
                    )
                )
            """
        case "widget", "desktop-widget":
            permissionList       = "[.ipc, .pinnedMiniWidget]"
            activationPolicyLine = ""
            extraProperties      = ""
            deactivateBlock      = ""
            activationSnippet    = """
                try await context.capabilities.surfaces.publishSurface(
                    SurfaceUpsertPayload(
                        pluginID: manifest.id,
                        surfaceID: "widget",
                        kind: .pinnedMiniWidget,
                        title: \(titleLit),
                        node: MacHooGlassCard {
                            MacHooText(\(titleLit), style: .headline, weight: .semibold)
                        },
                        floatingPolicy: MacHooFloatingSurfacePolicy(
                            isDraggable: true,
                            allowsEdgeStash: true,
                            windowLevel: .floating,
                            allowsHoverElevation: true
                        )
                    )
                )
            """
        case "panel":
            permissionList       = "[.ipc, .expandedPanel]"
            activationPolicyLine = ""
            extraProperties      = ""
            deactivateBlock      = ""
            activationSnippet    = """
                try await context.capabilities.surfaces.publishSurface(
                    SurfaceUpsertPayload(
                        pluginID: manifest.id,
                        surfaceID: "panel",
                        kind: .expandedPanel,
                        title: \(titleLit),
                        cameraCutoutLayout: .belowCamera,
                        node: MacHooVStack {
                            MacHooText(\(titleLit), style: .headline, weight: .semibold)
                            MacHooButton(id: "refresh", title: "Refresh", symbolName: "arrow.clockwise")
                        }
                    )
                )
            """
        case "settings":
            permissionList       = "[.ipc, .settingsForm]"
            activationPolicyLine = ""
            extraProperties      = ""
            deactivateBlock      = ""
            activationSnippet    = """
                try await context.capabilities.surfaces.publishSurface(
                    SurfaceUpsertPayload(
                        pluginID: manifest.id,
                        surfaceID: "settings",
                        kind: .settingsForm,
                        title: "\(identity.displayName) Settings",
                        node: MacHooVStack {
                            MacHooToggle(key: "enabled", title: "Enable \(identity.displayName)", isOn: true, actionID: "toggle")
                            MacHooColorPicker(key: "accent", title: "Accent", hexValue: "#0A84FF", actionID: "accent")
                        }
                    )
                )
            """
        case "ondemand":
            permissionList       = "[.ipc, .urlRoutes]"
            activationPolicyLine = ",\n        activationPolicy: .onDemand(triggers: [.urlRoute], idleTimeoutSeconds: 60)"
            // Retain the subscription token on `self`; discarding it with `_ = ...` calls `deinit`
            // immediately and silently disconnects the route listener before activation returns.
            extraProperties      = "\n    private var routeSubscription: MacHooSubscription?\n    public private(set) var lastRoutePath: String?\n"
            deactivateBlock      = """

                public func deactivate() async {

                    routeSubscription?.disconnect()
                    routeSubscription = nil

                }
            """
            activationSnippet    = """
                routeSubscription = context.capabilities.urlRoutes.onURLRoute.connect { [weak self] route in
                    self?.lastRoutePath = route.path
                }
            """
        case "notch", "blank":
            permissionList       = "[.ipc]"
            activationPolicyLine = ""
            extraProperties      = ""
            deactivateBlock      = ""
            activationSnippet    = """
                try context.publish(
                    NotchActivity(
                        id: "status",
                        pluginID: manifest.id,
                        cameraCutoutLayout: .flankCamera,
                        content: NotchContent(title: \(titleLit), symbolName: "sparkles")
                    )
                )
            """
        default:
            throw MacHooError.invalidManifest(
                reason: "Unknown init template '\(template)'. Supported: notch, shelf, launcher, menubar, mcp, widget, panel, settings, ondemand."
            )
        }

        // Scaffold defaults to `.flankCamera` so freshly generated plugins clear the top-center
        // camera cutout out of the box.
        let moduleSource = """
        import Foundation
        import MacHooSDK

        @MainActor
        public final class \(typeName)Plugin: MacHooPlugin {

            public let manifest = PluginManifest(
                id: "\(pluginID)",
                name: \(titleLit),
                version: "0.1.0",
                summary: "\(identity.displayName) plugin (template: \(template)).",
                category: .utilities,
                symbolName: "sparkles",
                requiredPermissions: \(permissionList)\(activationPolicyLine)
            )
        \(extraProperties)
            public init() {}

            public func activate(in context: any MacHooHostContext) async throws {

        \(activationSnippet)

            }
        \(deactivateBlock)
        }
        """

        var plannedWrites: [(url: URL, content: String)] = [
            (sourcesDir.appending(path: "\(slug).module.swift"), moduleSource),
            (destination.appending(path: "README.md"), "# \(identity.displayName)\n\nBuilt on `MacHooSDK` (`--template \(template)`).\n")
        ]

        if useFiveFileLayout {

            plannedWrites.append((
                sourcesDir.appending(path: "\(slug).interfaces.swift"),
                "import Foundation\n\npublic enum \(typeName)ActionID {\n    public static let refresh = \"refresh\"\n}\n"
            ))
            plannedWrites.append((
                sourcesDir.appending(path: "\(slug).state.swift"),
                "import Foundation\n\npublic struct \(typeName)State: Sendable, Codable, Equatable {\n    public var isActive: Bool = true\n    public init() {}\n}\n"
            ))
            plannedWrites.append((
                sourcesDir.appending(path: "\(slug).settings.swift"),
                "import Foundation\n\npublic struct \(typeName)Settings: Sendable, Codable, Equatable {\n    public var isEnabled: Bool = true\n    public init() {}\n}\n"
            ))
            plannedWrites.append((
                sourcesDir.appending(path: "\(slug).views.swift"),
                "import MacHooUI\n\npublic enum \(typeName)Views {\n    public static func root(title: String) -> MacHooViewNode {\n        MacHooGlassCard { MacHooText(title, style: .headline, weight: .semibold) }\n    }\n}\n"
            ))
            plannedWrites.append((
                testsDir.appending(path: "\(slug).module.tests.swift"),
                "import Testing\nimport MacHooSDK\nimport MacHooSDKTesting\n\n@Suite(\"\(identity.displayName) Feature\")\nstruct \(typeName)Tests {\n    @Test(\"Validates manifest identifier\")\n    @MainActor func testManifest() throws {\n        try PluginManifest.validatePluginID(\"\(pluginID)\")\n    }\n}\n"
            ))
            plannedWrites.append((
                destination.appending(path: "LICENSE.txt"),
                "MIT License\n"
            ))

        }

        if !forceOverwrite {

            for item in plannedWrites {

                var info = stat()
                if lstat(item.url.path, &info) == 0 {

                    throw MacHooError.invalidManifest(
                        reason: "Refusing to overwrite existing file at \(item.url.path). Pass --force to overwrite."
                    )

                }

            }

        }

        try FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: testsDir, withIntermediateDirectories: true)

        for item in plannedWrites {

            if forceOverwrite {

                try item.content.write(to: item.url, atomically: true, encoding: .utf8)

            } else {

                try MacHooProjectScaffolder.writeExclusive(Data(item.content.utf8), to: item.url)

            }

        }

        print("Scaffolded \(identity.displayName) (\(template)) at \(destination.path)")

    }

    private static func runDoctor(_ args: [String]) throws {

        var socketURL = MacHooSDK.defaultSocketURL
        if let idx = args.firstIndex(of: "--socket"), idx + 1 < args.count {

            socketURL = URL(fileURLWithPath: args[idx + 1])

        }

        var info = stat()
        let sockOK = lstat(socketURL.path, &info) == 0
            && (info.st_mode & S_IFMT) == S_IFSOCK
            && info.st_uid == geteuid()

        let extDir = defaultExtensionsDirectory()
        let extExists = FileManager.default.fileExists(atPath: extDir.path)

        print("MacHooSDK Doctor (\(MacHooSDK.version), wire \(MacHooSDK.protocolVersion))")
        print("  [ok]   Swift runtime      : macOS 14+ arm64/x86_64")
        print("  [\(sockOK ? "ok" : "warn")] Host IPC socket    : \(socketURL.path) (\(sockOK ? "listening & user-owned" : "not running"))")
        print("  [\(extExists ? "ok" : "info")] Extensions folder  : \(extDir.path) (\(extExists ? "present" : "will be created on install"))")
        if let idx = args.firstIndex(of: "--bundle"), idx + 1 < args.count {

            let bundleURL = URL(fileURLWithPath: args[idx + 1], isDirectory: true)
            let manifest  = try ExtensionBundleTool.validateBundle(at: bundleURL)
            print("  [ok]   Bundle check       : \(manifest.plugin.id) v\(manifest.plugin.version)")

        }

    }

    private static func runInstall(_ args: [String]) throws {

        var bundlePath = ""
        var targetDir  = defaultExtensionsDirectory()

        var index = 0
        while index < args.count {

            switch args[index] {
            case "--bundle":
                index += 1; if index < args.count { bundlePath = args[index] }
            case "--dir":
                index += 1; if index < args.count { targetDir = URL(fileURLWithPath: args[index], isDirectory: true) }
            default:
                if bundlePath.isEmpty { bundlePath = args[index] }
            }
            index += 1

        }

        guard !bundlePath.isEmpty else {

            throw MacHooError.invalidWirePayload(reason: "Usage: machoo-dev install --bundle <path.machooext> [--dir <extensionsDir>]")

        }

        let sourceURL = URL(fileURLWithPath: bundlePath, isDirectory: true)
        let manifest  = try ExtensionBundleTool.validateBundle(at: sourceURL)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let destination = targetDir.appending(path: "\(manifest.plugin.id).machooext", directoryHint: .isDirectory)
        let staging     = targetDir.appending(path: ".\(manifest.plugin.id).staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: staging) }

        try FileManager.default.copyItem(at: sourceURL, to: staging)
        if FileManager.default.fileExists(atPath: destination.path) {

            try FileManager.default.removeItem(at: destination)

        }
        try FileManager.default.moveItem(at: staging, to: destination)
        print("Installed \(manifest.plugin.id) v\(manifest.plugin.version) -> \(destination.path)")

    }

    private static func runUninstall(_ args: [String]) throws {

        var pluginID  = ""
        var targetDir = defaultExtensionsDirectory()

        var index = 0
        while index < args.count {

            switch args[index] {
            case "--id":
                index += 1; if index < args.count { pluginID = args[index] }
            case "--dir":
                index += 1; if index < args.count { targetDir = URL(fileURLWithPath: args[index], isDirectory: true) }
            default:
                if pluginID.isEmpty { pluginID = args[index] }
            }
            index += 1

        }

        try PluginManifest.validatePluginID(pluginID)
        let bundleURL = targetDir.appending(path: "\(pluginID).machooext", directoryHint: .isDirectory)
        guard FileManager.default.fileExists(atPath: bundleURL.path) else {

            throw MacHooError.pluginNotFound(pluginID)

        }
        try FileManager.default.removeItem(at: bundleURL)
        print("Uninstalled \(pluginID) from \(targetDir.path)")

    }

    private static func runLogs(_ args: [String]) throws {

        var logURL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            .map { $0.appending(path: "dev.machoo/dev.log") }
            ?? URL(fileURLWithPath: "/tmp/machoo-dev.log")
        var tailLines = 50

        var index = 0
        while index < args.count {

            switch args[index] {
            case "--file":
                index += 1; if index < args.count { logURL = URL(fileURLWithPath: args[index]) }
            case "--lines":
                index += 1; if index < args.count, let n = Int(args[index]), n > 0 { tailLines = min(n, 2_000) }
            default:
                break
            }
            index += 1

        }

        guard FileManager.default.fileExists(atPath: logURL.path) else {

            print("No log file at \(logURL.path) yet.")
            return

        }
        let text  = try String(contentsOf: logURL, encoding: .utf8)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        for line in lines.suffix(tailLines) {

            print(line)

        }

    }

    private static func defaultExtensionsDirectory() -> URL {

        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appending(path: "Library/Application Support", directoryHint: .isDirectory)
        return appSupport.appending(path: "MacHoo/Extensions", directoryHint: .isDirectory)

    }

    private static func idxOrNext(_ index: Int, count: Int) -> Int {

        min(index, max(0, count - 1))

    }

    private static func runPack(_ args: [String]) throws {

        let legacyFlags: Set<String> = [
            "--binary", "--id", "--name", "--version", "--summary", "--category",
            "--permission", "--arg", "--activation", "--trigger", "--idle-timeout",
            "--license", "--readme"
        ]
        let isLegacyMode = args.contains(where: { legacyFlags.contains($0) })

        if !isLegacyMode {

            var explicitProject: String?
            if let idx = args.firstIndex(of: "--project"), idx + 1 < args.count {

                explicitProject = args[idx + 1]

            } else if let idx = args.firstIndex(of: "--package"), idx + 1 < args.count {

                explicitProject = args[idx + 1]

            }

            if let explicitProject {

                let project = try ResolvedMacHooProject.resolve(explicitPath: explicitProject)
                try MacHooProjectCommands.packProject(project, args: args)
                return

            } else if let project = try ResolvedMacHooProject.discoverUpward(
                from: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            ) {

                try MacHooProjectCommands.packProject(project, args: args)
                return

            } else if args.isEmpty || args.contains("--no-build") || args.contains("--") {

                // Surface the helpful missing-descriptor error for no-flag project pack.
                _ = try ResolvedMacHooProject.resolve(explicitPath: nil)

            }

        }

        var id          = ""
        var name        = ""
        var version     = "1.0.0"
        var summary     = "MacHoo extension."
        var category    = PluginCategory.utilities
        var binaryPath  = ""
        var outputPath  = ""
        var licensePath: String?
        var readmePath: String?
        var permissions: Set<PluginPermission> = [.ipc]
        var launchArguments: [String] = []
        var activationMode = "alwaysOn"
        var triggers: [ActivationTrigger] = []
        var idleTimeoutSeconds: Int = 60
        var persistentData: Bool?

        var index = 0
        while index < args.count {

            switch args[index] {
            case "--id":
                index += 1; if index < args.count { id = args[index] }
            case "--name":
                index += 1; if index < args.count { name = args[index] }
            case "--version":
                index += 1; if index < args.count { version = args[index] }
            case "--summary":
                index += 1; if index < args.count { summary = args[index] }
            case "--category":
                index += 1; if index < args.count, let c = PluginCategory(rawValue: args[index]) { category = c }
            case "--binary":
                index += 1; if index < args.count { binaryPath = args[index] }
            case "--output":
                index += 1; if index < args.count { outputPath = args[index] }
            case "--license":
                index += 1; if index < args.count { licensePath = args[index] }
            case "--readme":
                index += 1; if index < args.count { readmePath = args[index] }
            case "--permission":
                index += 1; if index < args.count, let p = PluginPermission(rawValue: args[index]) { permissions.insert(p) }
            case "--arg":
                index += 1; if index < args.count { launchArguments.append(args[index]) }
            case "--persistent-data":
                persistentData = true
            case "--activation":
                index += 1; if index < args.count { activationMode = args[index] }
            case "--trigger":
                index += 1
                if index < args.count, let parsed = parseActivationTrigger(args[index]) {

                    triggers.append(parsed)

                }
            case "--idle-timeout":
                index += 1; if index < args.count, let sec = Int(args[index]), sec >= 5 { idleTimeoutSeconds = sec }
            default:
                break
            }
            index += 1

        }

        guard !id.isEmpty, !name.isEmpty, !binaryPath.isEmpty, !outputPath.isEmpty else {

            throw MacHooError.invalidWirePayload(
                reason: "Usage: \(invocationName) pack [--project <dir>] [--output <out.machooext>] [--no-build] | --id <rev-dns> --name <Title> --binary <path> --output <dir.machooext> [--version 1.0.0] [--summary ...] [--activation alwaysOn|onDemand] [--trigger urlRoute|hotkey|launcherQuery|extensionIntent|systemEvent:<kind>] [--idle-timeout 60] [--license <path>] [--readme <path>]"
            )

        }

        let policy: PluginActivationPolicy =
            if activationMode.lowercased() == "ondemand" {

                .onDemand(triggers: triggers.isEmpty ? [.urlRoute] : triggers, idleTimeoutSeconds: Double(idleTimeoutSeconds))

            } else {

                .alwaysOn

            }

        let manifest = PluginManifest(
            id: id,
            name: name,
            version: version,
            summary: summary,
            category: category,
            requiredPermissions: permissions,
            activationPolicy: policy
        )

        let bundled = try ExtensionBundleTool.pack(
            plugin: manifest,
            executableURL: URL(fileURLWithPath: binaryPath),
            arguments: launchArguments,
            destinationBundleURL: URL(fileURLWithPath: outputPath, isDirectory: true),
            licenseURL: licensePath.map { URL(fileURLWithPath: $0) },
            readmeURL: readmePath.map { URL(fileURLWithPath: $0) },
            persistentData: persistentData
        )

        print("Packed \(bundled.plugin.id) v\(bundled.plugin.version) -> \(outputPath)")
        print("SHA-256: \(bundled.executableSHA256)")

    }

    private static func runValidate(_ args: [String]) throws {

        var projectPath: String?
        var projectOnly = false
        var positionalPath: String?

        var index = 0
        while index < args.count {

            let arg = args[index]
            switch arg {
            case "--project", "--package":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for \(arg).") }
                projectPath = args[index]
            case "--project-only":
                projectOnly = true
            default:
                if arg.hasPrefix("-") {

                    throw MacHooError.invalidWirePayload(reason: "Unknown option '\(arg)' for 'validate'.")

                }
                positionalPath = arg
            }
            index += 1

        }

        if let path = positionalPath, !path.isEmpty {

            let manifest = try ExtensionBundleTool.validateBundle(
                at: URL(fileURLWithPath: path, isDirectory: true)
            )
            print("VALID \(manifest.plugin.id) v\(manifest.plugin.version) (sha256: \(manifest.executableSHA256))")
            return

        }

        let project = try ResolvedMacHooProject.resolve(explicitPath: projectPath)
        try MacHooProjectCommands.validateProject(project, projectOnly: projectOnly)

    }

    private static func runKeygen(_ args: [String]) throws {

        var keyID      = "publisher-default"
        var outputPath: String?
        var index      = 0
        while index < args.count {

            switch args[index] {
            case "--key-id":
                index += 1; if index < args.count { keyID = args[index] }
            case "--output":
                index += 1; if index < args.count { outputPath = args[index] }
            default:
                break
            }
            index += 1

        }

        let pair    = try ExtensionPublisherKeyPair.generate(keyID: keyID)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(pair)

        if let outputPath {

            let url = URL(fileURLWithPath: outputPath)
            // SAFETY: Create private key directly at mode 0600 with O_CREAT|O_EXCL|O_NOFOLLOW
            // on a sibling temp file, fsync, then atomically rename so the Ed25519 private key
            // is NEVER readable by other local users even for a microsecond.
            try writeOwnerOnlyAtomic(data, to: url)
            print("Generated Ed25519 keypair '\(pair.keyID)' -> \(outputPath) (mode 0600)")
            print("Public Key: \(pair.publicKeyBase64)")

        } else {

            print(String(decoding: data, as: UTF8.self))

        }

    }

    private static func runSign(_ args: [String]) throws {

        var bundlePath     = ""
        var keyID          = ""
        var privateKey     = ""
        var keyFilePath: String?

        var index = 0
        while index < args.count {

            switch args[index] {
            case "--bundle":
                index += 1; if index < args.count { bundlePath = args[index] }
            case "--key-id":
                index += 1; if index < args.count { keyID = args[index] }
            case "--private-key":
                index += 1; if index < args.count { privateKey = args[index] }
            case "--key-file":
                index += 1; if index < args.count { keyFilePath = args[index] }
            default:
                break
            }
            index += 1

        }

        if let keyFilePath {

            let data = try Data(contentsOf: URL(fileURLWithPath: keyFilePath))
            let pair = try JSONDecoder().decode(ExtensionPublisherKeyPair.self, from: data)
            // Explicit CLI flags win over `--key-file` fields so callers can override `keyID`
            // during key rotation without editing the JSON file.
            if keyID.isEmpty { keyID = pair.keyID }
            if privateKey.isEmpty { privateKey = pair.privateKeyBase64 }

        }

        guard !bundlePath.isEmpty, !keyID.isEmpty, !privateKey.isEmpty else {

            throw MacHooError.invalidWirePayload(
                reason: "Usage: machoo-dev sign --bundle <dir.machooext> (--key-file <keypair.json> | --key-id <id> --private-key <base64>)"
            )

        }

        let sig = try ExtensionBundleSigner.signBundle(
            at: URL(fileURLWithPath: bundlePath, isDirectory: true),
            privateKeyBase64: privateKey,
            keyID: keyID
        )
        print("SIGNED \(sig.pluginID) v\(sig.version) key=\(sig.keyID)")
        print("Signature: \(sig.signatureBase64)")

    }

    private static func runVerifySignature(_ args: [String]) throws {

        var bundlePath = ""
        var keyID      = ""
        var publicKey  = ""

        var index = 0
        while index < args.count {

            switch args[index] {
            case "--bundle":
                index += 1; if index < args.count { bundlePath = args[index] }
            case "--key-id":
                index += 1; if index < args.count { keyID = args[index] }
            case "--public-key":
                index += 1; if index < args.count { publicKey = args[index] }
            default:
                break
            }
            index += 1

        }

        guard !bundlePath.isEmpty, !keyID.isEmpty, !publicKey.isEmpty else {

            throw MacHooError.invalidWirePayload(
                reason: "Usage: machoo-dev verify-signature --bundle <dir.machooext> --key-id <id> --public-key <base64>"
            )

        }

        let verified = try ExtensionBundleVerifier.verifySignedBundle(
            at: URL(fileURLWithPath: bundlePath, isDirectory: true),
            trustedPublicKeys: [keyID: publicKey]
        )
        print("VERIFIED \(verified.manifest.plugin.id) v\(verified.manifest.plugin.version) by key '\(verified.signature.keyID)'")

    }

    private static func runCRL(_ args: [String]) throws {

        guard let sub = args.first else {

            throw MacHooError.invalidWirePayload(
                reason: "Usage: machoo-dev crl <sign|verify> ..."
            )

        }
        let rest = Array(args.dropFirst())
        switch sub {
        case "sign":
            var sequence: UInt64 = 1
            var keyFilePath      = ""
            var outputPath       = ""
            var revokedKeys: [RevokedKeyEntry]       = []
            var revokedPlugins: [RevokedPluginEntry] = []

            var i = 0
            while i < rest.count {

                switch rest[i] {
                case "--sequence":
                    i += 1; if i < rest.count, let v = UInt64(rest[i]) { sequence = v }
                case "--key-file":
                    i += 1; if i < rest.count { keyFilePath = rest[i] }
                case "--output":
                    i += 1; if i < rest.count { outputPath = rest[i] }
                case "--revoke-key":
                    i += 1
                    if i < rest.count {

                        let parts = rest[i].split(separator: "=", maxSplits: 1).map(String.init)
                        let reason = parts.count > 1 ? parts[1] : "revoked"
                        revokedKeys.append(RevokedKeyEntry(keyID: parts[0], reason: reason))

                    }
                case "--revoke-plugin":
                    i += 1
                    if i < rest.count {

                        let parts  = rest[i].split(separator: "=", maxSplits: 1).map(String.init)
                        let reason = parts.count > 1 ? parts[1] : "revoked"
                        let idVer  = parts[0].split(separator: ":", maxSplits: 1).map(String.init)
                        revokedPlugins.append(
                            RevokedPluginEntry(
                                pluginID: idVer[0],
                                version: idVer.count > 1 ? idVer[1] : nil,
                                reason: reason
                            )
                        )

                    }
                default:
                    break
                }
                i += 1

            }

            guard !keyFilePath.isEmpty else {

                throw MacHooError.invalidWirePayload(
                    reason: "Usage: machoo-dev crl sign --sequence <n> --key-file <authority.json> [--revoke-key <id>=<reason>] [--revoke-plugin <id>[:<ver>]=<reason>] [--output <crl.json>]"
                )

            }
            let keyData = try Data(contentsOf: URL(fileURLWithPath: keyFilePath))
            let pair    = try JSONDecoder().decode(ExtensionPublisherKeyPair.self, from: keyData)
            let crl     = try ExtensionRevocationList.sign(
                sequence: sequence,
                revokedKeys: revokedKeys,
                revokedPlugins: revokedPlugins,
                using: pair
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting     = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(crl)
            if !outputPath.isEmpty {

                try data.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
                print("SIGNED CRL seq=\(crl.sequence) authority=\(crl.authorityKeyID) -> \(outputPath)")

            } else {

                print(String(decoding: data, as: UTF8.self))

            }

        case "verify":
            var crlPath   = ""
            var keyID     = ""
            var publicKey = ""
            var minSeq: UInt64 = 0

            var i = 0
            while i < rest.count {

                switch rest[i] {
                case "--crl":
                    i += 1; if i < rest.count { crlPath = rest[i] }
                case "--key-id":
                    i += 1; if i < rest.count { keyID = rest[i] }
                case "--public-key":
                    i += 1; if i < rest.count { publicKey = rest[i] }
                case "--min-sequence":
                    i += 1; if i < rest.count, let v = UInt64(rest[i]) { minSeq = v }
                default:
                    break
                }
                i += 1

            }

            guard !crlPath.isEmpty, !keyID.isEmpty, !publicKey.isEmpty else {

                throw MacHooError.invalidWirePayload(
                    reason: "Usage: machoo-dev crl verify --crl <crl.json> --key-id <id> --public-key <base64> [--min-sequence <n>]"
                )

            }
            let data    = try Data(contentsOf: URL(fileURLWithPath: crlPath))
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let crl = try decoder.decode(ExtensionRevocationList.self, from: data)
            try crl.verify(trustedAuthorityPublicKeys: [keyID: publicKey], minimumSequence: minSeq)
            print("VERIFIED CRL seq=\(crl.sequence) authority=\(crl.authorityKeyID) keys=\(crl.revokedKeys.count) plugins=\(crl.revokedPlugins.count)")

        default:
            throw MacHooError.invalidWirePayload(reason: "Unknown crl subcommand '\(sub)'. Expected 'sign' or 'verify'.")
        }

    }

    private static func parseActivationTrigger(_ raw: String) -> ActivationTrigger? {

        if raw.hasPrefix("systemEvent:") {

            let kind = String(raw.dropFirst("systemEvent:".count))
            return kind.isEmpty ? nil : .systemEvent(kind)

        }
        if raw.hasPrefix("extensionIntent:") {

            let intentID = String(raw.dropFirst("extensionIntent:".count))
            return intentID.isEmpty ? nil : .extensionIntent(intentID)

        }
        if raw.hasPrefix("fileDrop:") {

            let utis = raw.dropFirst("fileDrop:".count).split(separator: ",").map(String.init).filter { !$0.isEmpty }
            return utis.isEmpty ? nil : .fileDrop(utis: utis)

        }
        switch raw {
        case "urlRoute": return .urlRoute
        case "launcherQuery": return .launcherQuery
        case "hotkey": return .hotkey
        default: return nil
        }

    }

    private static func writeOwnerOnlyAtomic(_ data: Data, to destination: URL) throws {

        let parent = destination.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let temp = parent.appending(path: ".\(destination.lastPathComponent).tmp-\(UUID().uuidString)")
        let fd = Darwin.open(temp.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else {

            throw MacHooError.ipcTransportFailed(reason: "open(\(temp.path)) failed: \(String(cString: strerror(errno)))")

        }
        var closed = false
        defer {
            if !closed { Darwin.close(fd) }
        }
        try data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var written = 0
            while written < raw.count {
                let n = Darwin.write(fd, base.advanced(by: written), raw.count - written)
                if n > 0 { written += n }
                else if errno == EINTR { continue }
                else {
                    _ = Darwin.unlink(temp.path)
                    throw MacHooError.ipcTransportFailed(reason: "write() failed: \(String(cString: strerror(errno)))")
                }
            }
        }
        _ = Darwin.fsync(fd)
        Darwin.close(fd)
        closed = true
        guard Darwin.rename(temp.path, destination.path) == 0 else {

            _ = Darwin.unlink(temp.path)
            throw MacHooError.ipcTransportFailed(reason: "rename() failed: \(String(cString: strerror(errno)))")

        }

    }

    private static func runTest(_ args: [String]) throws {

        var packagePath: String?
        var projectPath: String?
        var filterPattern: String?
        var extraArgs: [String] = []

        var index = 0
        while index < args.count {

            let arg = args[index]
            switch arg {
            case "--package":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --package.") }
                packagePath = args[index]
            case "--project":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --project.") }
                projectPath = args[index]
            case "--filter":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --filter.") }
                filterPattern = args[index]
            case "--":
                extraArgs.append(contentsOf: args[(index + 1)...])
                index = args.count
                continue
            default:
                if arg.hasPrefix("-") {

                    throw MacHooError.invalidWirePayload(reason: "Unknown option '\(arg)' for 'test'.")

                }
                projectPath = arg
            }
            index += 1

        }

        let resolvedPackagePath: String
        if let projectPath {

            let resolved = try ResolvedMacHooProject.resolve(explicitPath: projectPath)
            resolvedPackagePath = resolved.rootURL.path

        } else if let packagePath {

            resolvedPackagePath = packagePath

        } else if let discovered = try ResolvedMacHooProject.discoverUpward(
            from: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        ) {

            resolvedPackagePath = discovered.rootURL.path

        } else {

            resolvedPackagePath = FileManager.default.currentDirectoryPath

        }

        var swiftArgs = ["swift", "test", "--package-path", resolvedPackagePath]
        swiftArgs += MacHooProjectCommands.buildOptions(overrides: extraArgs)
        if let filterPattern, !filterPattern.isEmpty {

            swiftArgs.append(contentsOf: ["--filter", filterPattern])

        }
        swiftArgs.append(contentsOf: extraArgs)

        let process = Process()
        process.executableURL  = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments      = swiftArgs
        process.standardOutput = FileHandle.standardOutput
        process.standardError  = FileHandle.standardError

        try process.run()
        process.waitUntilExit()
        if process.terminationStatus != 0 {

            // Forward SwiftPM's exact non-zero exit code so CI scripts don't flatten signal deaths
            // or build failures into a generic status 1.
            exit(process.terminationStatus)

        }

    }

    // MARK: - Usage

    private static func printUsage() {

        let cli = invocationName
        print(
            """
            \(cli) — MacHooSDK standalone project, live hot-reload, bundle packaging, and test CLI

            Standalone Project Workflow (auto-discovers \(MacHooProjectDescriptor.fileName)):
              create            <slug> [--template <\(MacHooProjectTemplate.allCaseNames)>] [--dir <path>] [--name <Title>] [--id <rev-dns>] [--author <Author>] [--activation alwaysOn|onDemand] [--list-templates]
              build             [--project <path>] [--product <exec>] [-- <swift-build-args...>]
              test              [--project <path> | --package <dir>] [--filter <pattern>] [-- <swift-test-args...>]
              preview           [--project <path> | --package <dir> --product <name>] [--scenario <id>] [--inspect] [--once] [--self-check] [--headless] [--socket <path>] [--sim-bin <path>]
              inspect           [--project <path>] [--scenario <id>] [--static] [--json] [--once] [--self-check] [--headless] [--socket <path>] [--sim-bin <path>]
              simulate          [<scenario>] [--project <path>] [--scenario <id>] [--inspect] [--list] [--once] [--self-check] [--headless] [--socket <path>] [--sim-bin <path>]
              dev               [--project <path>] [--package <dir> --product <exec>] [--watch <dir>] [--socket <path>] [--once] [-- <args...>]
              pack              [--persistent-data] [--project <path>] [--output <out.machooext>] [--no-build]
                                [--persistent-data] --id <id> --name <name> --binary <path> --output <out.machooext> [...]
              validate          [<bundle.machooext>] [--project <path>] [--project-only]
              list              [--dir <path>] [--templates] [--json]

            Host, Signing & Legacy Commands:
              doctor            [--socket <path>] [--bundle <dir.machooext>]
              install           --bundle <dir.machooext> [--dir <extensionsDir>]
              uninstall         --id <pluginID> [--dir <extensionsDir>]
              logs              [--file <path>] [--lines <count>]
              keygen            [--key-id <id>] [--output <keypair.json>]
              sign              --bundle <dir.machooext> (--key-file <keypair.json> | --key-id <id> --private-key <b64>)
              verify-signature  --bundle <dir.machooext> --key-id <id> --public-key <base64>
              crl               sign|verify --sequence <n> --key-file <authority.json> [--revoke-plugin <id>[:<ver>]=<reason>] [--revoke-key <id>=<reason>]
              status            [--socket <path>]
              init              <FeatureName> [--template <notch|shelf|launcher|menubar|mcp|widget|panel|settings|ondemand>] [--layout 5file] [--dir <path>] [--force]
            """
        )

    }

}
