import Darwin
import Foundation
import MacHooSDK
import MacHooScenarios

// MARK: - Project Workflow Commands

/// Implements standalone extension project commands (`create`, `build`, `list`, `preview`, `inspect`, `simulate`)
/// and descriptor-aware helpers shared by `dev`, `pack`, `validate`, and `test`.
enum MacHooProjectCommands {

    // MARK: - Create

    static func runCreate(_ args: [String]) throws {

        if args.contains("--list-templates") {

            printTemplates(asJSON: args.contains("--json"))
            return

        }

        var slug: String?
        var templateRaw = MacHooProjectTemplate.notch.rawValue
        var dirPath: String?
        var displayName: String?
        var pluginID: String?
        var author: String?
        var activationMode: String?
        var triggers: [ActivationTrigger] = []
        var idleTimeoutSeconds = 60

        var index = 0
        while index < args.count {

            let arg = args[index]
            switch arg {
            case "--template", "-t":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for \(arg).") }
                templateRaw = args[index]
            case "--dir":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --dir.") }
                dirPath = args[index]
            case "--name":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --name.") }
                displayName = args[index]
            case "--id":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --id.") }
                pluginID = args[index]
            case "--author":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --author.") }
                author = args[index]
            case "--activation":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --activation.") }
                activationMode = args[index]
            case "--trigger":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --trigger.") }
                guard let parsed = parseActivationTrigger(args[index]) else {

                    throw MacHooError.invalidWirePayload(reason: "Unknown activation trigger '\(args[index])'.")

                }
                triggers.append(parsed)
            case "--idle-timeout":
                index += 1
                guard index < args.count, let seconds = Int(args[index]), (5...86_400).contains(seconds) else {

                    throw MacHooError.invalidWirePayload(reason: "--idle-timeout must be an integer within 5...86400.")

                }
                idleTimeoutSeconds = seconds
            default:
                if arg.hasPrefix("-") {

                    throw MacHooError.invalidWirePayload(reason: "Unknown option '\(arg)' for 'create'.")

                }
                guard slug == nil else {

                    throw MacHooError.invalidWirePayload(reason: "Unexpected extra argument '\(arg)' for 'create'.")

                }
                slug = arg
            }
            index += 1

        }

        guard let slug, !slug.isEmpty else {

            throw MacHooError.invalidWirePayload(
                reason: "Usage: machoo create <slug> [--template <\(MacHooProjectTemplate.allCaseNames)>] [--dir <path>] [--name <Title>] [--id <reverse.dns.id>] [--author <Author>] [--activation alwaysOn|onDemand]"
            )

        }

        guard let template = MacHooProjectTemplate(cliValue: templateRaw) else {

            throw MacHooError.invalidManifest(
                reason: "Unknown template '\(templateRaw)'. Supported templates: \(MacHooProjectTemplate.allCaseNames)."
            )

        }

        if !triggers.isEmpty {

            guard activationMode?.lowercased() == "ondemand" else {

                throw MacHooError.invalidWirePayload(
                    reason: "--trigger requires --activation onDemand."
                )

            }

        }

        let activationOverride: PluginActivationPolicy?
        if let activationMode {

            switch activationMode.lowercased() {
            case "alwayson":
                activationOverride = .alwaysOn
            case "ondemand":
                activationOverride = .onDemand(
                    triggers: triggers.isEmpty ? [.urlRoute] : triggers,
                    idleTimeoutSeconds: Double(idleTimeoutSeconds)
                )
            default:
                throw MacHooError.invalidWirePayload(
                    reason: "Invalid --activation '\(activationMode)'. Expected 'alwaysOn' or 'onDemand'."
                )
            }

        } else {

            activationOverride = nil

        }

        let project = try MacHooProjectScaffolder.create(
            .init(
                slug: slug,
                template: template,
                destinationDirectory: dirPath.map { URL(fileURLWithPath: $0, isDirectory: true) },
                displayName: displayName,
                pluginID: pluginID,
                author: author,
                activationOverride: activationOverride
            )
        )

        print("Created \(project.descriptor.manifest.name) (\(project.descriptor.template))")
        print("  Path      : \(project.rootURL.path)")
        print("  Plugin ID : \(project.descriptor.manifest.id)")
        print("  Product   : \(project.descriptor.package.executableProduct)")
        print("  Bundle    : \(project.descriptor.bundle.outputDirectory)/\(project.descriptor.bundle.bundleName)")

    }

    // MARK: - Build

    static func runBuild(_ args: [String]) throws {

        var projectPath: String?
        var packagePathOverride: String?
        var productOverride: String?
        var passthroughArgs: [String] = []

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
                packagePathOverride = args[index]
            case "--product":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --product.") }
                productOverride = args[index]
            case "--":
                passthroughArgs.append(contentsOf: args[(index + 1)...])
                index = args.count
                continue
            default:
                if arg.hasPrefix("-") {

                    throw MacHooError.invalidWirePayload(reason: "Unknown option '\(arg)' for 'build'.")

                }
                projectPath = arg
            }
            index += 1

        }

        let packageRoot: URL
        let product: String?

        if let explicit = projectPath {

            let resolved = try ResolvedMacHooProject.resolve(explicitPath: explicit)
            packageRoot = resolved.rootURL
            product     = productOverride ?? resolved.descriptor.package.executableProduct

        } else if let packagePathOverride {

            let pkgURL = URL(fileURLWithPath: packagePathOverride, isDirectory: true).standardizedFileURL
            if let discovered = try ResolvedMacHooProject.discoverUpward(from: pkgURL) {

                packageRoot = discovered.rootURL
                product     = productOverride ?? discovered.descriptor.package.executableProduct

            } else {

                let manifestURL = pkgURL.appending(path: "Package.swift", directoryHint: .notDirectory)
                guard FileManager.default.fileExists(atPath: manifestURL.path) else {

                    throw MacHooError.invalidManifest(reason: "No Package.swift found at \(pkgURL.path).")

                }
                packageRoot = pkgURL
                product     = productOverride

            }

        } else if let discovered = try ResolvedMacHooProject.discoverUpward(
            from: URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        ) {

            packageRoot = discovered.rootURL
            product     = productOverride ?? discovered.descriptor.package.executableProduct

        } else {

            let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
            let manifestURL = cwd.appending(path: "Package.swift", directoryHint: .notDirectory)
            guard FileManager.default.fileExists(atPath: manifestURL.path) else {

                throw MacHooError.invalidManifest(
                    reason: "No \(MacHooProjectDescriptor.fileName) or Package.swift found in \(cwd.path)."
                )

            }
            packageRoot = cwd
            product     = productOverride

        }

        try runSwiftBuild(packagePath: packageRoot, product: product, extraArgs: passthroughArgs)
        if let product {

            let binary = try resolveSwiftBinaryURL(packagePath: packageRoot, product: product, extraArgs: passthroughArgs)
            print("Built \(product) -> \(binary.path)")

        }

    }

    // MARK: - List

    static func runList(_ args: [String]) throws {

        var searchDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        var asJSON    = false
        var templates = false

        var index = 0
        while index < args.count {

            let arg = args[index]
            switch arg {
            case "--dir":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --dir.") }
                searchDir = URL(fileURLWithPath: args[index], isDirectory: true)
            case "--json":
                asJSON = true
            case "--templates":
                templates = true
            default:
                if arg.hasPrefix("-") {

                    throw MacHooError.invalidWirePayload(reason: "Unknown option '\(arg)' for 'list'.")

                }
                searchDir = URL(fileURLWithPath: arg, isDirectory: true)
            }
            index += 1

        }

        if templates {

            printTemplates(asJSON: asJSON)
            return

        }

        let projects = ResolvedMacHooProject.scanProjects(in: searchDir)

        if asJSON {

            struct ProjectRow: Encodable {
                let slug: String
                let id: String
                let name: String
                let version: String
                let template: String
                let product: String
                let path: String
                let bundleExists: Bool
            }

            let rows = projects.map { project in
                ProjectRow(
                    slug: project.descriptor.slug,
                    id: project.descriptor.manifest.id,
                    name: project.descriptor.manifest.name,
                    version: project.descriptor.manifest.version,
                    template: project.descriptor.template,
                    product: project.descriptor.package.executableProduct,
                    path: project.rootURL.path,
                    bundleExists: FileManager.default.fileExists(atPath: project.bundleURL.path)
                )
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(rows), as: UTF8.self))
            return

        }

        if projects.isEmpty {

            print("No MacHoo extension projects found under \(searchDir.standardizedFileURL.path).")
            print("Create one with 'machoo create <slug>' or inspect templates with 'machoo list --templates'.")
            return

        }

        for project in projects {

            let d = project.descriptor
            let packed = FileManager.default.fileExists(atPath: project.bundleURL.path) ? "packed" : "unpacked"
            print("\(d.slug)\t\(d.manifest.id)\tv\(d.manifest.version)\t[\(d.template)]\t\(packed)\t\(project.rootURL.path)")

        }

    }

    // MARK: - Preview / Inspect / Simulate

    static func runPreview(_ args: [String]) throws {

        try runSimulatorWorkflow(mode: .preview, args: args)

    }

    static func runInspect(_ args: [String]) throws {

        var staticOnly = false
        var asJSON     = false
        for arg in args {

            if arg == "--static" || arg == "--manifest" { staticOnly = true }
            if arg == "--json" { asJSON = true; staticOnly = true }

        }

        if staticOnly {

            let projectPath = extractOptionValue(from: args, flags: ["--project", "--package"])
            let project     = try ResolvedMacHooProject.resolve(explicitPath: projectPath)
            try printStaticInspection(project: project, asJSON: asJSON)
            return

        }

        try runSimulatorWorkflow(mode: .inspect, args: args)

    }

    static func runSimulate(_ args: [String]) throws {

        if args.contains("--list") || args.contains("--list-scenarios") {

            printScenarios(asJSON: args.contains("--json"))
            return

        }

        try runSimulatorWorkflow(mode: .simulate, args: args)

    }

    // MARK: - Project-Aware Helpers for Existing Commands

    static func packProject(_ project: ResolvedMacHooProject, args: [String]) throws {

        var outputOverride: String?
        var skipBuild       = false
        var extraBuildArgs: [String] = []

        var index = 0
        while index < args.count {

            let arg = args[index]
            switch arg {
            case "--project", "--package":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for \(arg).") }
            case "--output":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --output.") }
                outputOverride = args[index]
            case "--no-build":
                skipBuild = true
            case "--":
                extraBuildArgs.append(contentsOf: args[(index + 1)...])
                index = args.count
                continue
            default:
                if arg.hasPrefix("-") {

                    throw MacHooError.invalidWirePayload(reason: "Unknown option '\(arg)' for project 'pack'.")

                }
            }
            index += 1

        }

        let d       = project.descriptor
        let product = d.package.executableProduct
        if !skipBuild {

            try runSwiftBuild(packagePath: project.rootURL, product: product, extraArgs: extraBuildArgs)

        }

        let binaryURL = try resolveSwiftBinaryURL(
            packagePath: project.rootURL,
            product: product,
            extraArgs: extraBuildArgs
        )
        guard FileManager.default.isExecutableFile(atPath: binaryURL.path) else {

            throw MacHooError.invalidManifest(
                reason: "Built executable not found at \(binaryURL.path). Re-run without --no-build."
            )

        }

        let destinationBundleURL: URL
        if let outputOverride {

            let candidate = URL(fileURLWithPath: outputOverride, isDirectory: true).standardizedFileURL
            guard candidate.lastPathComponent.hasSuffix(".machooext"),
                  candidate.lastPathComponent.count > ".machooext".count,
                  candidate.path != project.rootURL.standardizedFileURL.path
            else {

                throw MacHooError.invalidManifest(
                    reason: "--output path '\(outputOverride)' must name a '.machooext' bundle directory distinct from the project root."
                )

            }
            destinationBundleURL = candidate

        } else {

            destinationBundleURL = project.bundleURL

        }

        let files = FileManager.default
        let parent = destinationBundleURL.deletingLastPathComponent()
        let root = project.rootURL.resolvingSymlinksInPath().standardizedFileURL
        let inputs = [project.licenseURL, project.readmeURL, outputOverride == nil ? parent : nil]
        for input in inputs.compactMap({ $0 }) {

            let resolved = input.resolvingSymlinksInPath().standardizedFileURL
            guard resolved.path == root.path || resolved.path.hasPrefix(root.path + "/") else {

                throw MacHooError.invalidManifest(reason: "Descriptor path leaves the project directory.")

            }

        }
        try files.createDirectory(at: parent, withIntermediateDirectories: true)
        let staging = parent.appending(path: ".machoo-pack-\(UUID().uuidString)", directoryHint: .isDirectory)
        guard mkdir(staging.path, 0o700) == 0 else {

            throw MacHooError.invalidManifest(reason: "Cannot create a private staging directory at \(parent.path).")

        }
        defer { try? files.removeItem(at: staging) }
        let candidate = staging.appending(path: destinationBundleURL.lastPathComponent, directoryHint: .isDirectory)
        let manifest = d.manifest.makePluginManifest()
        let bundled  = try ExtensionBundleTool.pack(
            plugin: manifest,
            executableURL: binaryURL,
            arguments: d.package.launchArguments,
            destinationBundleURL: candidate,
            backupSchema: d.bundle.backupSchema,
            licenseURL: project.licenseURL,
            readmeURL: project.readmeURL,
            idleTimeoutSeconds: d.bundle.idleTimeoutSeconds,
            maxMemoryMB: d.bundle.maxMemoryMB
        )

        _ = try ExtensionBundleTool.validateBundle(at: candidate)
        try publishBundle(candidate, at: destinationBundleURL, pluginID: manifest.id)
        print("Packed \(bundled.plugin.id) v\(bundled.plugin.version) -> \(destinationBundleURL.path)")
        print("SHA-256: \(bundled.executableSHA256)")

    }

    /// Atomically replace only a prior build of this project with no extra files.
    private static func publishBundle(_ candidate: URL, at destination: URL, pluginID: String) throws {

        let files = FileManager.default
        var info = stat()
        let exists = lstat(destination.path, &info) == 0
        if exists {

            let prior = try ExtensionBundleTool.validateBundle(at: destination)
            let expected = [ExtensionBundleTool.manifestFileName, "bin", prior.licenseFile, prior.readmeFile]
            let filesAtRoot = try files.contentsOfDirectory(atPath: destination.path)
            let binaries = try files.contentsOfDirectory(atPath: destination.appending(path: "bin").path)
            let docs = [prior.licenseFile, prior.readmeFile].compactMap { $0 }
            guard prior.plugin.id == pluginID, Set(filesAtRoot) == Set(expected.compactMap { $0 }),
                binaries == [prior.executable], docs.allSatisfy({ name in

                    var file = stat()
                    return lstat(destination.appending(path: name).path, &file) == 0 && file.st_mode & S_IFMT == S_IFREG

                })
            else {

                throw MacHooError.invalidManifest(reason: "Output contains unrelated files. Choose another --output.")

            }

        }
        // Staging shares the destination filesystem. A failed swap leaves the previous bundle untouched.
        let flags = UInt32(exists ? RENAME_SWAP : RENAME_EXCL)
        guard renamex_np(candidate.path, destination.path, flags) == 0 else {

            throw MacHooError.invalidManifest(reason: "Cannot publish bundle: \(String(cString: strerror(errno))).")

        }

    }

    static func validateProject(_ project: ResolvedMacHooProject, projectOnly: Bool) throws {

        try project.descriptor.validate()

        guard FileManager.default.fileExists(atPath: project.packageManifestURL.path) else {

            throw MacHooError.invalidManifest(
                reason: "Missing Package.swift next to \(project.descriptorURL.path)."
            )

        }

        if projectOnly {

            let m = project.descriptor.manifest
            print("VALID PROJECT \(m.id) v\(m.version) (\(project.descriptor.template))")
            return

        }

        guard FileManager.default.fileExists(atPath: project.bundleURL.path) else {

            throw MacHooError.invalidManifest(
                reason: "Packed bundle not found at \(project.bundleURL.path). Run 'machoo pack' first or pass '--project-only'."
            )

        }

        let validated = try ExtensionBundleTool.validateBundle(at: project.bundleURL)
        let expected  = project.descriptor.manifest
        guard validated.plugin.id == expected.id, validated.plugin.version == expected.version else {

            throw MacHooError.invalidManifest(
                reason: "Packed bundle \(validated.plugin.id) v\(validated.plugin.version) does not match \(MacHooProjectDescriptor.fileName) (\(expected.id) v\(expected.version)). Re-run 'machoo pack'."
            )

        }

        print("VALID \(validated.plugin.id) v\(validated.plugin.version) (sha256: \(validated.executableSHA256))")

    }

    // MARK: - Simulator Workflow Implementation

    private enum SimulatorWorkflowMode {

        case preview
        case inspect
        case simulate

        var name: String {
            switch self {
            case .preview:  "preview"
            case .inspect:  "inspect"
            case .simulate: "simulate"
            }
        }

    }

    private static func runSimulatorWorkflow(mode: SimulatorWorkflowMode, args: [String]) throws {

        var projectPath: String?
        var explicitSocketPath: String?
        var simBinaryOverride: String?
        var scenario: String?
        var inspectFlag = (mode == .inspect)
        var watchOverride: String?
        var runOnce     = false
        var selfCheck   = false
        var headless    = false
        var skipBuild   = false
        var featureArgs: [String] = []

        var index = 0
        while index < args.count {

            let arg = args[index]
            switch arg {
            case "--project", "--package":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for \(arg).") }
                projectPath = args[index]
            case "--socket":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --socket.") }
                explicitSocketPath = args[index]
            case "--sim-bin":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --sim-bin.") }
                simBinaryOverride = args[index]
            case "--scenario":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --scenario.") }
                scenario = args[index]
            case "--inspect":
                inspectFlag = true
            case "--watch":
                index += 1
                guard index < args.count else { throw MacHooError.invalidWirePayload(reason: "Missing value for --watch.") }
                watchOverride = args[index]
            case "--once":
                runOnce = true
            case "--self-check":
                selfCheck = true
            case "--headless":
                headless = true
            case "--no-build":
                skipBuild = true
            case "--":
                featureArgs.append(contentsOf: args[(index + 1)...])
                index = args.count
                continue
            default:
                if arg.hasPrefix("-") {

                    throw MacHooError.invalidWirePayload(reason: "Unknown option '\(arg)' for '\(mode.name)'.")

                }
                if mode == .simulate && scenario == nil {

                    scenario = arg

                } else if projectPath == nil {

                    projectPath = arg

                } else {

                    featureArgs.append(arg)

                }
            }
            index += 1

        }

        let project = try ResolvedMacHooProject.resolve(explicitPath: projectPath)
        let resolvedScenario = scenario ?? project.descriptor.preview?.scenario
        if let resolvedScenario, !MacHooProjectDescriptor.isValidScenarioID(resolvedScenario) {

            throw MacHooError.invalidManifest(
                reason: "Invalid scenario '\(resolvedScenario)'. Use 1...64 ASCII letters, digits, '.', '_', or '-'."
            )

        }

        let simBinaryURL = try resolveSimulatorBinaryURL(explicitPath: simBinaryOverride)

        // SAFETY: Always isolate preview/inspect/simulate onto a dedicated 0700 temp socket unless
        // the caller passed an explicit `--socket`, so preview sessions never disturb the user's
        // default host socket (`~/Library/Caches/dev.machoo/host.sock`).
        let isolation = try IsolatedSocketAllocation.allocate(explicitSocketPath: explicitSocketPath)
        defer { isolation.cleanup() }

        if mode == .inspect {

            try printStaticInspection(project: project, asJSON: false)

        }

        if selfCheck {

            if !skipBuild {

                try runSwiftBuild(
                    packagePath: project.rootURL,
                    product: project.descriptor.package.executableProduct,
                    extraArgs: []
                )

            }
            let output = try runSimulatorSelfCheck(
                simulatorBinaryURL: simBinaryURL,
                socketURL: isolation.socketURL,
                inspect: inspectFlag,
                scenario: resolvedScenario
            )
            print("SELF-CHECK OK (\(mode.name))")
            print("  Project  : \(project.descriptor.manifest.id)")
            print("  Socket   : \(isolation.socketURL.path) (isolated)")
            if let resolvedScenario { print("  Scenario : \(resolvedScenario)") }
            print("  Inspect  : \(inspectFlag ? "enabled" : "off")")
            if !output.isEmpty { print("  Simulator: \(output)") }
            return

        }

        let simSession = ManagedSimulatorSession(
            simulatorBinaryURL: simBinaryURL,
            socketURL: isolation.socketURL,
            inspect: inspectFlag,
            headless: headless,
            scenario: resolvedScenario,
            cleanupDirectory: isolation.ownedTempDirectory
        )
        defer { simSession.stop() }

        let watchDir = watchOverride.map { URL(fileURLWithPath: $0, isDirectory: true) } ?? project.watchDirectoryURL
        let launchArgs = project.descriptor.package.launchArguments + featureArgs

        let orchestrator = HotReloadOrchestrator(
            config: .init(
                packagePath: project.rootURL,
                product: project.descriptor.package.executableProduct,
                featureArgs: launchArgs,
                socketURL: isolation.socketURL,
                watchDirectory: watchDir,
                runOnce: runOnce
            )
        )
        try orchestrator.run(buildInitially: !skipBuild) { wake in

            try simSession.startAndWaitForSocket(timeoutSeconds: 8.0, wake: wake)

        }

    }

    // MARK: - Inspection & Listing Output

    private static func printStaticInspection(project: ResolvedMacHooProject, asJSON: Bool) throws {

        let d            = project.descriptor
        let bundleExists = FileManager.default.fileExists(atPath: project.bundleURL.path)
        var bundleStatus = "not packed"
        var bundleSHA: String?
        if bundleExists {

            do {

                let validated = try ExtensionBundleTool.validateBundle(at: project.bundleURL)
                bundleStatus = "valid"
                bundleSHA    = validated.executableSHA256

            } catch {

                bundleStatus = "invalid: \(error.localizedDescription)"

            }

        }

        if asJSON {

            struct InspectionReport: Encodable {
                let rootPath: String
                let descriptorPath: String
                let descriptor: MacHooProjectDescriptor
                let bundlePath: String
                let bundleStatus: String
                let bundleSHA256: String?
            }

            let report = InspectionReport(
                rootPath: project.rootURL.path,
                descriptorPath: project.descriptorURL.path,
                descriptor: d,
                bundlePath: project.bundleURL.path,
                bundleStatus: bundleStatus,
                bundleSHA256: bundleSHA
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            print(String(decoding: try encoder.encode(report), as: UTF8.self))
            return

        }

        let perms = d.manifest.requiredPermissions.map(\.rawValue).joined(separator: ", ")
        let activation: String
        switch d.manifest.activationPolicy {
        case .alwaysOn:
            activation = "alwaysOn"
        case .onDemand(let triggers, let timeout):
            activation = "onDemand (\(triggers.count) triggers, idle \(Int(timeout.rounded()))s)"
        }

        print("MacHoo Project Inspection")
        print("  Root        : \(project.rootURL.path)")
        print("  Slug        : \(d.slug) (template: \(d.template))")
        print("  Plugin ID   : \(d.manifest.id)")
        print("  Name        : \(d.manifest.name) v\(d.manifest.version)")
        print("  Category    : \(d.manifest.category.rawValue)")
        print("  Permissions : \(perms.isEmpty ? "none" : perms)")
        print("  Activation  : \(activation)")
        print("  Package     : \(d.package.packageName) (product: \(d.package.executableProduct), test: \(d.package.testTarget))")
        print("  Bundle      : \(project.bundleURL.path) (\(bundleStatus))")
        if let scenario = d.preview?.scenario { print("  Scenario    : \(scenario)") }

    }

    private static func printTemplates(asJSON: Bool) {

        if asJSON {

            struct TemplateInfo: Encodable {
                let id: String
                let category: String
                let permissions: [String]
                let activation: String
                let scenario: String
                let summary: String
            }

            let rows = MacHooProjectTemplate.allCases.map { t in
                let act: String = switch t.defaultActivationPolicy {
                case .alwaysOn: "alwaysOn"
                case .onDemand: "onDemand"
                }
                return TemplateInfo(
                    id: t.rawValue,
                    category: t.category.rawValue,
                    permissions: t.defaultPermissions.map(\.rawValue),
                    activation: act,
                    scenario: t.defaultScenario,
                    summary: t.summaryDescription
                )
            }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(rows) {

                print(String(decoding: data, as: UTF8.self))

            }
            return

        }

        print("Available standalone extension templates:")
        for template in MacHooProjectTemplate.allCases {

            let padded = template.rawValue.padding(toLength: 16, withPad: " ", startingAt: 0)
            print("  \(padded) \(template.summaryDescription)")

        }

    }

    private static func printScenarios(asJSON: Bool) {

        let scenarios = SimulatorScenarioCatalog.all.map { (id: $0.id, description: $0.summary) }

        if asJSON {

            struct ScenarioRow: Encodable { let id: String; let description: String }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(scenarios.map { ScenarioRow(id: $0.id, description: $0.description) }) {

                print(String(decoding: data, as: UTF8.self))

            }
            return

        }

        print("Simulator scenarios (forwarded via machoo-sim --scenario <id>):")
        for item in scenarios {

            let padded = item.id.padding(toLength: 16, withPad: " ", startingAt: 0)
            print("  \(padded) \(item.description)")

        }

    }

    // MARK: - SwiftPM & Simulator Process Helpers

    /// Keeps product lookup, compilation and tests in the same SwiftPM lane, including no-build previews.
    static func buildOptions(overrides: [String]) -> [String] {

        var result: [String] = []
        let environment = ProcessInfo.processInfo.environment
        for (name, flag) in [("MACHOO_BUILD_DIR", "--scratch-path"), ("MACHOO_BUILD_SYSTEM", "--build-system")] {

            guard let value = environment[name], !value.isEmpty,
                !overrides.contains(where: { $0 == flag || $0.hasPrefix(flag + "=") }) else { continue }
            result += [flag, value]

        }
        return result

    }

    /// Invokes SwiftPM with separate arguments, even for project paths containing spaces.
    static func runSwiftBuild(packagePath: URL, product: String?, extraArgs: [String]) throws {

        var arguments = ["swift", "build", "--package-path", packagePath.path]
        arguments += buildOptions(overrides: extraArgs)
        if let product, !product.isEmpty {

            arguments.append(contentsOf: ["--product", product])

        }
        arguments.append(contentsOf: extraArgs)

        let process = Process()
        process.executableURL  = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments      = arguments
        process.standardOutput = FileHandle.standardOutput
        process.standardError  = FileHandle.standardError

        try process.run()
        process.waitUntilExit()

        guard process.terminationStatus == 0 else {

            throw MacHooError.ipcTransportFailed(
                reason: "SwiftPM build failed (exit \(process.terminationStatus)) for \(packagePath.path)."
            )

        }

    }

    /// Resolves the compiled binary path for `product` using `swift build --show-bin-path`.
    static func resolveSwiftBinaryURL(packagePath: URL, product: String, extraArgs: [String]) throws -> URL {

        // Strip `--product` if caller passed it in `extraArgs`, while keeping `--build-system` /
        // `--scratch-path` / `-c` / `--configuration` so `--show-bin-path` matches the build lane.
        var binPathArgs = ["swift", "build", "--package-path", packagePath.path]
        binPathArgs += buildOptions(overrides: extraArgs)
        var idx = 0
        while idx < extraArgs.count {

            let arg = extraArgs[idx]
            if arg == "--product" {

                idx += 2
                continue

            }
            if arg == "-j" || arg == "--jobs" {

                idx += 2
                continue

            }
            binPathArgs.append(arg)
            idx += 1

        }
        binPathArgs.append("--show-bin-path")

        let result = try runCapturedProcess(executablePath: "/usr/bin/env", arguments: binPathArgs)
        guard result.status == 0 else {

            throw MacHooError.ipcTransportFailed(
                reason: "Failed to resolve SwiftPM bin path: \(result.stderr.trimmingCharacters(in: .whitespacesAndNewlines))"
            )

        }

        let binDir = result.stdout
            .split(whereSeparator: \.isNewline)
            .last
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !binDir.isEmpty else {

            throw MacHooError.ipcTransportFailed(reason: "SwiftPM --show-bin-path returned an empty path.")

        }

        return URL(fileURLWithPath: binDir, isDirectory: true)
            .appending(path: product, directoryHint: .notDirectory)

    }

    /// Locates the `machoo-sim` executable via explicit flag, env override, sibling binary, or `PATH`.
    static func resolveSimulatorBinaryURL(explicitPath: String?) throws -> URL {

        let fm = FileManager.default

        if let explicitPath, !explicitPath.isEmpty {

            let url = URL(fileURLWithPath: explicitPath).standardizedFileURL
            guard fm.isExecutableFile(atPath: url.path) else {

                throw MacHooError.ipcTransportFailed(
                    reason: "Missing simulator binary at \(url.path). Build 'machoo-sim' or pass a valid --sim-bin path."
                )

            }
            return url

        }

        if let envPath = ProcessInfo.processInfo.environment["MACHOO_SIM_BIN"], !envPath.isEmpty {

            let url = URL(fileURLWithPath: envPath).standardizedFileURL
            guard fm.isExecutableFile(atPath: url.path) else {

                throw MacHooError.ipcTransportFailed(
                    reason: "MACHOO_SIM_BIN points to a missing or non-executable file: \(url.path)."
                )

            }
            return url

        }

        // First look alongside the running `machoo` / `machoo-dev` binary (SwiftPM places all
        // executables in the same bin directory).
        if let rawArg0 = CommandLine.arguments.first, !rawArg0.isEmpty {

            let selfURL: URL
            if rawArg0.contains("/") {

                selfURL = URL(fileURLWithPath: rawArg0).resolvingSymlinksInPath()

            } else if let resolved = locateExecutableOnPATH(named: rawArg0) {

                selfURL = resolved.resolvingSymlinksInPath()

            } else {

                selfURL = URL(fileURLWithPath: rawArg0)

            }

            let sibling = selfURL.deletingLastPathComponent().appending(path: "machoo-sim", directoryHint: .notDirectory)
            if fm.isExecutableFile(atPath: sibling.path) {

                return sibling

            }

        }

        if let onPath = locateExecutableOnPATH(named: "machoo-sim") {

            return onPath

        }

        throw MacHooError.ipcTransportFailed(
            reason: "Missing dependency 'machoo-sim'. Build it with 'swift build --product machoo-sim' or set MACHOO_SIM_BIN / --sim-bin."
        )

    }

    private static func locateExecutableOnPATH(named name: String) -> URL? {

        guard let pathEnv = ProcessInfo.processInfo.environment["PATH"] else { return nil }
        let fm = FileManager.default
        for entry in pathEnv.split(separator: ":") {

            let candidate = URL(fileURLWithPath: String(entry), isDirectory: true)
                .appending(path: name, directoryHint: .notDirectory)
            if fm.isExecutableFile(atPath: candidate.path) {

                return candidate

            }

        }
        return nil

    }

    private static func runSimulatorSelfCheck(
        simulatorBinaryURL: URL,
        socketURL: URL,
        inspect: Bool,
        scenario: String?
    ) throws -> String {

        var args = ["--socket", socketURL.path]
        if inspect { args.append("--inspect") }
        if let scenario { args.append(contentsOf: ["--scenario", scenario]) }
        args.append("--self-check")

        var env = ProcessInfo.processInfo.environment
        env[MacHooSDK.socketPathEnvironmentKey] = socketURL.path

        let result = try runCapturedProcess(
            executablePath: simulatorBinaryURL.path,
            arguments: args,
            environment: env
        )
        guard result.status == 0 else {

            let detail = result.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw MacHooError.ipcTransportFailed(
                reason: "machoo-sim self-check failed (exit \(result.status)): \(detail.isEmpty ? result.stdout : detail)"
            )

        }

        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)

    }

    private struct CapturedProcessResult {
        let status: Int32
        let stdout: String
        let stderr: String
    }

    private static func runCapturedProcess(
        executablePath: String,
        arguments: [String],
        environment: [String: String]? = nil
    ) throws -> CapturedProcessResult {

        let process = Process()
        let outPipe = Pipe()
        let errPipe = Pipe()
        process.executableURL  = URL(fileURLWithPath: executablePath)
        process.arguments      = arguments
        if let environment { process.environment = environment }
        process.standardOutput = outPipe
        process.standardError  = errPipe

        // Drain stdout and stderr concurrently before waitUntilExit() so verbose child output can
        // never fill the 64 KiB kernel pipe buffer and deadlock.
        let group = DispatchGroup()
        final class Box: @unchecked Sendable { var data = Data() }
        let outBox = Box()
        let errBox = Box()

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

        return CapturedProcessResult(
            status: process.terminationStatus,
            stdout: String(decoding: outBox.data, as: UTF8.self),
            stderr: String(decoding: errBox.data, as: UTF8.self)
        )

    }

    private static func extractOptionValue(from args: [String], flags: [String]) -> String? {

        var index = 0
        while index < args.count {

            if flags.contains(args[index]), index + 1 < args.count {

                return args[index + 1]

            }
            index += 1

        }
        return nil

    }

    static func parseActivationTrigger(_ raw: String) -> ActivationTrigger? {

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
        case "urlRoute":      return .urlRoute
        case "launcherQuery": return .launcherQuery
        case "hotkey":        return .hotkey
        default:              return nil
        }

    }

}

// MARK: - Isolated Socket Allocation

/// Allocates a short, user-only (`0700`) isolated socket path so previews never touch the default host socket.
struct IsolatedSocketAllocation {

    let socketURL: URL
    let ownedTempDirectory: URL?

    static func allocate(explicitSocketPath: String?) throws -> IsolatedSocketAllocation {

        if let explicitSocketPath, !explicitSocketPath.isEmpty {

            let url = URL(fileURLWithPath: explicitSocketPath).standardizedFileURL
            var info = stat()
            guard lstat(url.path, &info) != 0, errno == ENOENT else {

                throw MacHooError.ipcTransportFailed(reason: "A preview requires an unused --socket path.")

            }
            // Darwin sockaddr_un.sun_path hard limit is 104 bytes including NUL terminator.
            guard url.path.utf8.count < 103 else {

                throw MacHooError.ipcTransportFailed(
                    reason: "Socket path exceeds Unix domain socket limit (102 bytes): \(url.path)"
                )

            }
            return IsolatedSocketAllocation(socketURL: url, ownedTempDirectory: nil)

        }

        // Keep path strictly under /tmp/mh-<pid>-<8hex>/sim.sock (~31 bytes) to stay well inside
        // Darwin's 104-byte sun_path budget while isolating permissions to mode 0700.
        let nonce = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased()
        let dir   = URL(fileURLWithPath: "/tmp/mh-\(getpid())-\(nonce)", isDirectory: true)
        guard Darwin.mkdir(dir.path, 0o700) == 0 else {

            throw MacHooError.ipcTransportFailed(
                reason: "Failed to create isolated socket directory \(dir.path): \(String(cString: strerror(errno)))"
            )

        }

        let socketURL = dir.appending(path: "sim.sock", directoryHint: .notDirectory)
        return IsolatedSocketAllocation(socketURL: socketURL, ownedTempDirectory: dir)

    }

    func cleanup() {

        guard let ownedTempDirectory else { return }
        try? FileManager.default.removeItem(at: ownedTempDirectory)

    }

}

// MARK: - Managed Simulator Lifecycle

/// Supervises a child `machoo-sim` process on an isolated Unix socket and guarantees signal-safe cleanup.
final class ManagedSimulatorSession {

    private let simulatorBinaryURL: URL
    private let socketURL: URL
    private let inspect: Bool
    private let headless: Bool
    private let scenario: String?
    private let cleanupDirectory: URL?
    private var process: Process?
    private var isStopped = false

    // MARK: - Lifecycle

    init(
        simulatorBinaryURL: URL,
        socketURL: URL,
        inspect: Bool,
        headless: Bool,
        scenario: String?,
        cleanupDirectory: URL?
    ) {

        self.simulatorBinaryURL = simulatorBinaryURL
        self.socketURL          = socketURL
        self.inspect            = inspect
        self.headless           = headless
        self.scenario           = scenario
        self.cleanupDirectory   = cleanupDirectory

    }

    deinit {

        stop()

    }

    // MARK: - Control

    /// Exit is a wakeup for the same supervisor that owns the runner, even if the window closes first.
    func startAndWaitForSocket(timeoutSeconds: TimeInterval, wake: ReloadWake) throws {

        var args = ["--socket", socketURL.path]
        if headless { args.append("--headless") }
        if inspect { args.append("--inspect") }
        if let scenario { args.append(contentsOf: ["--scenario", scenario]) }

        var env = ProcessInfo.processInfo.environment
        env[MacHooSDK.socketPathEnvironmentKey] = socketURL.path

        let child = Process()
        child.executableURL  = simulatorBinaryURL
        child.arguments      = args
        child.environment    = env
        child.standardOutput = FileHandle.standardOutput
        child.standardError  = FileHandle.standardError

        child.terminationHandler = { _ in wake.signal(stop: true) }
        try child.run()
        process = child

        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while Date() < deadline {

            var info = stat()
            if lstat(socketURL.path, &info) == 0,
               (info.st_mode & S_IFMT) == S_IFSOCK,
               info.st_uid == geteuid()
            {

                return

            }

            if wake.stopped, child.isRunning { return }
            if !child.isRunning {

                stop()
                throw MacHooError.ipcTransportFailed(
                    reason: "machoo-sim exited before binding isolated socket \(socketURL.path) (status \(child.terminationStatus))."
                )

            }

            Thread.sleep(forTimeInterval: 0.025)

        }

        stop()
        throw MacHooError.ipcTransportFailed(
            reason: "Timed out waiting for machoo-sim to bind isolated socket \(socketURL.path)."
        )

    }

    /// Only the CLI owner performs teardown. Returning from the watch loop also drains its runner.
    func stop() {

        guard !isStopped else { return }
        isStopped = true
        let child = process
        process = nil

        if let child, child.isRunning {

            child.terminate()
            let deadline = Date().addingTimeInterval(1.5)
            while child.isRunning && Date() < deadline {

                Thread.sleep(forTimeInterval: 0.02)

            }
            if child.isRunning {

                kill(child.processIdentifier, SIGKILL)
                child.waitUntilExit()

            }

        }

        cleanupSocketOnly()

    }

    // MARK: - Private Helpers


    private func cleanupSocketOnly() {

        guard let cleanupDirectory else { return }
        var info = stat()
        if lstat(socketURL.path, &info) == 0, (info.st_mode & S_IFMT) == S_IFSOCK {

            _ = unlink(socketURL.path)

        }
        try? FileManager.default.removeItem(at: cleanupDirectory)

    }

}
