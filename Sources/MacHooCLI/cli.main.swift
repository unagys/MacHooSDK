import Darwin
import Foundation
import MacHooSDK

@main
struct MacHooCLI {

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
            case "init":
                try runInit(Array(args.dropFirst()))
            case "pack":
                try runPack(Array(args.dropFirst()))
            case "validate":
                try runValidate(Array(args.dropFirst()))
            case "test":
                try runTest(Array(args.dropFirst()))
            case "--help", "-h", "help":
                printUsage()
            default:
                fputs("Unknown command '\(command)'.\n", stderr)
                printUsage()
                exit(64)
            }

        } catch {

            fputs("[machoo-dev] Error: \(error.localizedDescription)\n", stderr)
            exit(1)

        }

    }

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

        if let idx = args.firstIndex(of: "--dir"), idx + 1 < args.count {

            destination = URL(fileURLWithPath: args[idx + 1], isDirectory: true)

        }

        let slug = name.lowercased()
        let sourcesDir = destination.appending(path: "Sources", directoryHint: .isDirectory)
        let testsDir   = destination.appending(path: "Tests", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sourcesDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: testsDir, withIntermediateDirectories: true)

        let moduleSource = """
        import Foundation
        import MacHooSDK

        @MainActor
        public final class \(name)Plugin: MacHooPlugin {

            public let manifest = PluginManifest(
                id: "dev.machoo.feature.\(slug)",
                name: "\(name)",
                version: "0.1.0",
                summary: "\(name) notch plugin.",
                category: .utilities,
                symbolName: "sparkles"
            )

            public init() {}

            public func activate(in context: any MacHooHostContext) async throws {

                try context.publish(
                    NotchActivity(
                        id: "status",
                        pluginID: manifest.id,
                        cameraCutoutLayout: .flankCamera,
                        content: NotchContent(title: "\(name)", symbolName: "sparkles")
                    )
                )

            }

        }
        """

        try moduleSource.write(
            to: sourcesDir.appending(path: "\(slug).module.swift"),
            atomically: true,
            encoding: .utf8
        )
        try "# \(name)\n\nBuilt on `MacHooSDK`.\n".write(
            to: destination.appending(path: "README.md"),
            atomically: true,
            encoding: .utf8
        )

        print("Scaffolded \(name) at \(destination.path)")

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
                index += 1
                guard index < args.count else {

                    throw MacHooError.invalidWirePayload(reason: "Missing value for --permission.")

                }
                guard let p = PluginPermission(rawValue: args[index]) else {

                    let allowed = PluginPermission.allCases.map(\.rawValue).joined(separator: ", ")
                    throw MacHooError.invalidWirePayload(
                        reason: "Unknown --permission '\(args[index])'. Supported: \(allowed)"
                    )

                }
                permissions.insert(p)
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

            exit(process.terminationStatus)

        }

    }

    private static func printUsage() {

        print(
            """
            machoo-dev — MacHooSDK live hot-reload, bundle packaging, and test CLI

            Commands:
              dev       --package <dir> --product <exec> [--watch <dir>] [--socket <path>] [--once] [-- <args...>]
              pack      --id <id> --name <name> --binary <path> --output <out.machooext> [--license <file>] [--readme <file>]
              validate  <bundle.machooext>
              test      [--package <dir>]
              status    [--socket <path>]
              init      <FeatureName> [--dir <path>]
            """
        )

    }

}
