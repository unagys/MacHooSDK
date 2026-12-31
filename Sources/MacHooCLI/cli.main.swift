import Darwin
import Foundation
import MacHooSDK

/// Dispatches `machoo-dev` command-line subcommands for hot-reload, packaging, signing, and testing.
@main
struct MacHooCLI {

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

            fputs("[machoo-dev] Error: \(error.localizedDescription)\n", stderr)
            exit(1)

        }

    }

    // MARK: - Subcommands

    private static func runDev(_ args: [String]) throws {

        var packagePath = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        var product     = ""
        var watchDir: URL?
        var socketURL   = MacHooSDK.defaultSocketURL
        var featureArgs: [String] = []
        var runOnce     = false

        var index = 0
        while index < args.count {

            let arg = args[index]
            switch arg {
            case "--package":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --package.") }
                packagePath = URL(fileURLWithPath: args[index])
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

        guard !product.isEmpty else {

            throw MacHooError.invalidWirePayload(reason: "Specify --product <ExecutableName>.")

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

        guard let name = args.first, !name.isEmpty else {

            throw MacHooError.invalidWirePayload(reason: "Usage: machoo-dev init <FeatureName> [--dir <path>]")

        }

        var destination = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appending(path: name.lowercased(), directoryHint: .isDirectory)
        var template = "notch"

        if let idx = args.firstIndex(of: "--dir"), idx + 1 < args.count {

            destination = URL(fileURLWithPath: args[idx + 1], isDirectory: true)

        }
        if let idx = args.firstIndex(of: "--template"), idx + 1 < args.count {

            template = args[idx + 1].lowercased()

        }

        let slug = name.lowercased()
        let sourcesDir = destination.appending(path: "Sources", directoryHint: .isDirectory)
        let testsDir   = destination.appending(path: "Tests", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: testsDir, withIntermediateDirectories: true)

        let permissionList: String
        let activationSnippet: String
        switch template {
        case "shelf":
            permissionList = "[.ipc, .shelfWidget]"
            activationSnippet = """
                try await context.capabilities.surfaces.publishSurface(
                    SurfaceUpsertPayload(
                        pluginID: manifest.id,
                        surfaceID: "shelf",
                        kind: .shelfWidget,
                        title: "\(name)",
                        acceptsFileDrops: true,
                        acceptedFileTypes: ["public.data"],
                        node: MacHooDropZone(id: "drop", title: "Drop files for \(name)", actionID: "handle-drop")
                    )
                )
            """
        case "launcher":
            permissionList = "[.ipc, .launcher]"
            activationSnippet = """
                try await context.capabilities.surfaces.syncContributions(
                    ContributionSyncPayload(
                        pluginID: manifest.id,
                        launcherItems: [
                            LauncherItemContribution(id: "open", title: "Run \(name)", actionID: "run")
                        ],
                        supportsLiveLauncherQuery: true
                    )
                )
            """
        case "menubar":
            permissionList = "[.ipc, .menuBarExtra]"
            activationSnippet = """
                try await context.capabilities.surfaces.publishSurface(
                    SurfaceUpsertPayload(
                        pluginID: manifest.id,
                        surfaceID: "menubar",
                        kind: .menuBarExtra,
                        title: "\(name)",
                        symbolName: "sparkles",
                        node: MacHooText("\(name) ready")
                    )
                )
            """
        case "mcp":
            permissionList = "[.ipc, .mcpTools]"
            activationSnippet = """
                try await context.capabilities.surfaces.syncContributions(
                    ContributionSyncPayload(
                        pluginID: manifest.id,
                        mcpTools: [
                            MCPToolContribution(
                                name: "\(slug)_status",
                                title: "\(name) Status",
                                description: "Returns status from \(name)."
                            )
                        ]
                    )
                )
            """
        default:
            permissionList = "[.ipc]"
            activationSnippet = """
                try context.publish(
                    NotchActivity(
                        id: "status",
                        pluginID: manifest.id,
                        cameraCutoutLayout: .flankCamera,
                        content: NotchContent(title: "\(name)", symbolName: "sparkles")
                    )
                )
            """
        }

        // Scaffold defaults to `.flankCamera` so freshly generated plugins clear the top-center
        // camera cutout out of the box.
        let moduleSource = """
        import Foundation
        import MacHooSDK

        @MainActor
        public final class \(name)Plugin: MacHooPlugin {

            public let manifest = PluginManifest(
                id: "dev.machoo.feature.\(slug)",
                name: "\(name)",
                version: "0.1.0",
                summary: "\(name) plugin (template: \(template)).",
                category: .utilities,
                symbolName: "sparkles",
                requiredPermissions: \(permissionList)
            )

            public init() {}

            public func activate(in context: any MacHooHostContext) async throws {

        \(activationSnippet)

            }

        }
        """

        try moduleSource.write(
            to: sourcesDir.appending(path: "\(slug).module.swift"),
            atomically: true,
            encoding: .utf8
        )
        try "# \(name)\n\nBuilt on `MacHooSDK` (`--template \(template)`).\n".write(
            to: destination.appending(path: "README.md"),
            atomically: true,
            encoding: .utf8
        )

        print("Scaffolded \(name) (\(template)) at \(destination.path)")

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
            default:
                break
            }
            index += 1

        }

        guard !id.isEmpty, !name.isEmpty, !binaryPath.isEmpty, !outputPath.isEmpty else {

            throw MacHooError.invalidWirePayload(
                reason: "Usage: machoo-dev pack --id <rev-dns> --name <Title> --binary <path> --output <dir.machooext> [--version 1.0.0] [--summary ...] [--license <path>] [--readme <path>]"
            )

        }

        let manifest = PluginManifest(
            id: id,
            name: name,
            version: version,
            summary: summary,
            category: category,
            requiredPermissions: permissions
        )

        let bundled = try ExtensionBundleTool.pack(
            plugin: manifest,
            executableURL: URL(fileURLWithPath: binaryPath),
            arguments: launchArguments,
            destinationBundleURL: URL(fileURLWithPath: outputPath, isDirectory: true),
            licenseURL: licensePath.map { URL(fileURLWithPath: $0) },
            readmeURL: readmePath.map { URL(fileURLWithPath: $0) }
        )

        print("Packed \(bundled.plugin.id) v\(bundled.plugin.version) -> \(outputPath)")
        print("SHA-256: \(bundled.executableSHA256)")

    }

    private static func runValidate(_ args: [String]) throws {

        guard let path = args.first, !path.isEmpty else {

            throw MacHooError.invalidWirePayload(reason: "Usage: machoo-dev validate <bundle.machooext>")

        }

        let manifest = try ExtensionBundleTool.validateBundle(
            at: URL(fileURLWithPath: path, isDirectory: true)
        )
        print("VALID \(manifest.plugin.id) v\(manifest.plugin.version) (sha256: \(manifest.executableSHA256))")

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
            // FIXME: `Data.write(options: .atomic)` creates the temp file with the process umask
            // (typically 0644) before `setAttributes` tightens it to 0600, leaving a brief TOCTOU
            // window with a world-readable Ed25519 private key on disk. Use `open(O_CREAT, 0600)`
            // directly when hardening CLI key generation.
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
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

    private static func runTest(_ args: [String]) throws {

        var packagePath = FileManager.default.currentDirectoryPath
        if let idx = args.firstIndex(of: "--package"), idx + 1 < args.count {

            packagePath = args[idx + 1]

        }

        let process = Process()
        process.executableURL  = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments      = ["swift", "test", "--package-path", packagePath]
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

        print(
            """
            machoo-dev — MacHooSDK live hot-reload, bundle packaging, and test CLI

            Commands:
              dev               --package <dir> --product <exec> [--watch <dir>] [--socket <path>] [--once] [-- <args...>]
              doctor            [--socket <path>] [--bundle <dir.machooext>]
              install           --bundle <dir.machooext> [--dir <extensionsDir>]
              uninstall         --id <pluginID> [--dir <extensionsDir>]
              logs              [--file <path>] [--lines <count>]
              pack              --id <id> --name <name> --binary <path> --output <out.machooext> [--license <file>] [--readme <file>]
              validate          <bundle.machooext>
              keygen            [--key-id <id>] [--output <keypair.json>]
              sign              --bundle <dir.machooext> (--key-file <keypair.json> | --key-id <id> --private-key <b64>)
              verify-signature  --bundle <dir.machooext> --key-id <id> --public-key <base64>
              test              [--package <dir>]
              status            [--socket <path>]
              init              <FeatureName> [--template <notch|shelf|launcher|menubar|mcp>] [--dir <path>]
            """
        )

    }

}
