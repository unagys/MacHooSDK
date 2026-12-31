import Darwin
import Foundation
import MacHooSDK

// MARK: - Standalone Project Templates

/// Enumerates the 8 standalone extension templates supported by `machoo create`.
enum MacHooProjectTemplate: String, CaseIterable, Sendable, Codable {

    case blank
    case notch
    case floating
    case desktopWidget = "desktop-widget"
    case music
    case menuBar = "menu-bar"
    case automation
    case settings

    // MARK: - CLI Parsing

    /// Comma-separated list of canonical template identifiers for help and error diagnostics.
    static var allCaseNames: String {

        Self.allCases.map(\.rawValue).joined(separator: ", ")

    }

    /// Parses a canonical template identifier or common hyphen/underscore/space alias.
    init?(cliValue: String) {

        let normalized = cliValue
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .replacingOccurrences(of: "_", with: "-")
            .replacingOccurrences(of: " ", with: "-")

        switch normalized {
        case "blank", "empty", "minimal":
            self = .blank
        case "notch", "activity", "island":
            self = .notch
        case "floating", "popover", "card":
            self = .floating
        case "desktop-widget", "desktopwidget", "widget":
            self = .desktopWidget
        case "music", "media", "player":
            self = .music
        case "menu-bar", "menubar":
            self = .menuBar
        case "automation", "launcher", "mcp", "ondemand":
            self = .automation
        case "settings", "preferences":
            self = .settings
        default:
            return nil
        }

    }

    // MARK: - Template Metadata

    var summaryDescription: String {

        switch self {
        case .blank:         "Minimal notch activity with action routing and hot-reload state."
        case .notch:         "Camera-safe notch activity and expanded panel with keyed patching."
        case .floating:      "Draggable floating glass card with size presets and edge stashing."
        case .desktopWidget: "Desktop-level pinned mini-widget reacting to host system stats."
        case .music:         "Wire 1.7 floating media card with progress, lyrics, and correlated commands."
        case .menuBar:       "Menu bar extra with segmented status control and hot-reload state."
        case .automation:    "On-demand extension contributing live Launcher search, MCP tool, and URL routes."
        case .settings:      "Live declarative Settings form backed by @MacHooSetting and PluginBackupSchema."
        }

    }

    var category: PluginCategory {

        switch self {
        case .blank:         .utilities
        case .notch:         .productivity
        case .floating:      .utilities
        case .desktopWidget: .system
        case .music:         .media
        case .menuBar:       .utilities
        case .automation:    .developer
        case .settings:      .utilities
        }

    }

    var symbolName: String {

        switch self {
        case .blank:         "sparkles"
        case .notch:         "sparkle"
        case .floating:      "rectangle.on.rectangle"
        case .desktopWidget: "macwindow.on.rectangle"
        case .music:         "music.note"
        case .menuBar:       "menubar.rectangle"
        case .automation:    "bolt.circle"
        case .settings:      "slider.horizontal.3"
        }

    }

    var defaultPermissions: [PluginPermission] {

        switch self {
        case .blank:
            [.ipc]
        case .notch:
            [.ipc, .expandedPanel]
        case .floating:
            [.ipc, .floatingPopover]
        case .desktopWidget:
            [.ipc, .pinnedMiniWidget, .systemStats]
        case .music:
            [.ipc, .mediaRead, .mediaControl, .mediaLyrics, .audioDevice, .floatingPopover]
        case .menuBar:
            [.ipc, .menuBarExtra]
        case .automation:
            [.ipc, .launcher, .mcpTools, .urlRoutes]
        case .settings:
            [.ipc, .settingsForm]
        }

    }

    var defaultActivationPolicy: PluginActivationPolicy {

        switch self {
        case .automation:
            .onDemand(triggers: [.launcherQuery, .urlRoute], idleTimeoutSeconds: 60)
        default:
            .alwaysOn
        }

    }

    var defaultBackupSchema: PluginBackupSchema {

        switch self {
        case .settings:
            PluginBackupSchema(
                boolKeys: ["enabled"],
                doubleKeys: ["refreshInterval"],
                stringKeys: ["accentHex"]
            )
        default:
            .empty
        }

    }

    var defaultScenario: String {

        switch self {
        case .blank:         "blank"
        case .notch:         "notch-activity"
        case .floating:      "floating-card"
        case .desktopWidget: "desktop-widget"
        case .music:         "media-playing"
        case .menuBar:       "menu-bar"
        case .automation:    "automation"
        case .settings:      "settings"
        }

    }

    var defaultSurfaceKind: NotchSurfaceKind {

        switch self {
        case .floating, .desktopWidget, .music:
            .floating
        default:
            .dynamicIsland
        }

    }

    var defaultKeywords: [String] {

        switch self {
        case .blank:         ["extension", "starter"]
        case .notch:         ["notch", "island", "panel"]
        case .floating:      ["floating", "card", "popover"]
        case .desktopWidget: ["widget", "desktop", "stats"]
        case .music:         ["music", "media", "lyrics"]
        case .menuBar:       ["menubar", "status"]
        case .automation:    ["launcher", "mcp", "automation"]
        case .settings:      ["settings", "preferences"]
        }

    }

}

// MARK: - Project Scaffolder

/// Generates complete standalone SwiftPM extension projects without clobbering existing files.
enum MacHooProjectScaffolder {

    // MARK: - Public SDK Constants

    /// Public `MacHooSDK` repository URL embedded in generated `Package.swift` manifests.
    static let publicSDKRepositoryURL = "https://github.com/unagys/MacHooSDK.git"

    /// Reachable public `MacHooSDK` 2.2 (wire 1.7) revision pinned for remote builds when `MACHOO_LOCAL_SDK` is unset.
    static let pinnedPublicSDKRevision = "f74ae81b94531d91c7a15cea92c0270033e7cad5"

    // MARK: - Options

    /// Parameters customizing newly created standalone extension projects.
    struct CreateOptions: Sendable {

        let slug: String
        let template: MacHooProjectTemplate
        let destinationDirectory: URL?
        let displayName: String?
        let pluginID: String?
        let author: String?
        let activationOverride: PluginActivationPolicy?

    }

    // MARK: - Creation

    /// Creates a standalone SwiftPM extension project, refusing to overwrite existing files or non-empty directories.
    ///
    /// - Parameter options: Creation options specifying slug, template, destination, and manifest overrides.
    ///
    /// - Returns: The resolved project descriptor rooted at the newly created directory.
    static func create(_ options: CreateOptions) throws -> ResolvedMacHooProject {

        let identity = try MacHooProjectIdentity(
            rawSlug: options.slug,
            displayName: options.displayName,
            pluginID: options.pluginID
        )

        let destination = (options.destinationDirectory
            ?? URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
                .appending(path: identity.canonicalSlug, directoryHint: .isDirectory))
            .standardizedFileURL

        try ensureDestinationWillNotClobber(destination)

        let activation = options.activationOverride ?? options.template.defaultActivationPolicy
        let descriptor = MacHooProjectDescriptor(
            slug: identity.canonicalSlug,
            template: options.template.rawValue,
            package: .init(
                packageName: identity.packageName,
                libraryTarget: identity.libraryTarget,
                executableProduct: identity.executableProduct,
                testTarget: identity.testTarget,
                watchDirectory: "Sources",
                launchArguments: []
            ),
            manifest: .init(
                id: identity.pluginID,
                name: identity.displayName,
                version: "0.1.0",
                summary: "\(identity.displayName) — \(options.template.summaryDescription)",
                author: options.author,
                homepageURL: nil,
                category: options.template.category,
                symbolName: options.template.symbolName,
                minimumSDKVersion: MacHooSDK.version,
                requiredPermissions: options.template.defaultPermissions,
                keywords: options.template.defaultKeywords,
                activationPolicy: activation
            ),
            bundle: .init(
                bundleName: identity.bundleName,
                outputDirectory: "dist",
                backupSchema: options.template.defaultBackupSchema,
                idleTimeoutSeconds: 300,
                maxMemoryMB: 64,
                licenseFile: "LICENSE.txt",
                readmeFile: "README.md"
            ),
            preview: .init(
                scenario: options.template.defaultScenario,
                surfaceKind: options.template.defaultSurfaceKind
            )
        )
        try descriptor.validate()

        let files: [(relativePath: String, data: Data)] = [
            ("Package.swift", Data(renderPackageSwift(identity: identity).utf8)),
            (MacHooProjectDescriptor.fileName, try descriptor.encodedJSON()),
            ("Sources/\(identity.libraryTarget)/\(identity.canonicalSlug).plugin.swift",
             Data(renderPluginSource(identity: identity, descriptor: descriptor, template: options.template).utf8)),
            ("Sources/\(identity.executableProduct)/runner.runtime.swift",
             Data(renderRunnerRuntimeSwift().utf8)),
            ("Sources/\(identity.executableProduct)/runner.entry.swift",
             Data(renderRunnerEntrySwift(identity: identity).utf8)),
            ("Tests/\(identity.testTarget)/\(identity.canonicalSlug).tests.swift",
             Data(renderTestsSwift(identity: identity, descriptor: descriptor, template: options.template).utf8)),
            ("README.md", Data(renderReadme(identity: identity, descriptor: descriptor, template: options.template).utf8)),
            ("LICENSE.txt", Data(renderMITLicense(author: options.author ?? identity.displayName).utf8)),
            (".gitignore", Data(renderGitignore().utf8))
        ]

        // Pre-flight every destination file path before writing a single byte so partial failures never
        // clobber pre-existing work inside an explicitly targeted directory.
        for file in files {

            let target = destination.appending(path: file.relativePath, directoryHint: .notDirectory)
            var info = stat()
            if lstat(target.path, &info) == 0 {

                throw MacHooError.invalidManifest(
                    reason: "Refusing to overwrite existing file at \(target.path)."
                )

            }

        }

        let fm = FileManager.default
        try fm.createDirectory(at: destination, withIntermediateDirectories: true)

        for file in files {

            let target = destination.appending(path: file.relativePath, directoryHint: .notDirectory)
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try writeExclusive(file.data, to: target)

        }

        let descriptorURL = destination.appending(path: MacHooProjectDescriptor.fileName, directoryHint: .notDirectory)
        return try ResolvedMacHooProject.load(descriptorURL: descriptorURL)

    }

    // MARK: - Exclusive File Writing & No-Clobber

    /// Rejects non-directory targets, symlinks, and non-empty directories before scaffolding starts.
    static func ensureDestinationWillNotClobber(_ destination: URL) throws {

        var info = stat()
        guard lstat(destination.path, &info) == 0 else { return }

        guard (info.st_mode & S_IFMT) == S_IFDIR else {

            throw MacHooError.invalidManifest(
                reason: "Refusing to overwrite existing file or symlink at \(destination.path)."
            )

        }

        let existing = try FileManager.default.contentsOfDirectory(atPath: destination.path)
        if !existing.isEmpty {

            throw MacHooError.invalidManifest(
                reason: "Refusing to scaffold into non-empty directory \(destination.path). Choose an empty directory or a new slug."
            )

        }

    }

    /// Writes `data` using `O_CREAT | O_EXCL | O_NOFOLLOW` so existing files and symlinks can never be clobbered.
    static func writeExclusive(_ data: Data, to destination: URL) throws {

        let fd = Darwin.open(destination.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else {

            throw MacHooError.ipcTransportFailed(
                reason: "Refusing to write \(destination.path): \(String(cString: strerror(errno)))"
            )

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
                if n > 0 {

                    written += n

                } else if errno == EINTR {

                    continue

                } else {

                    _ = Darwin.unlink(destination.path)
                    throw MacHooError.ipcTransportFailed(
                        reason: "Failed writing \(destination.path): \(String(cString: strerror(errno)))"
                    )

                }

            }
        }

        Darwin.close(fd)
        closed = true

    }

    // MARK: - Package & Runner Renderers

    private static func renderPackageSwift(identity: MacHooProjectIdentity) -> String {

        """
        // swift-tools-version: 6.0

        import Foundation
        import PackageDescription

        let localSDKPath = ProcessInfo.processInfo.environment["MACHOO_LOCAL_SDK"]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .flatMap { $0.isEmpty ? nil : $0 }

        let sdkPackageIdentity: String = {
            if let localSDKPath {
                return URL(fileURLWithPath: localSDKPath).standardizedFileURL.lastPathComponent
            }
            return "MacHooSDK"
        }()

        let sdkDependency: Package.Dependency = {
            if let localSDKPath {
                return .package(path: localSDKPath)
            }
            return .package(
                url: "\(publicSDKRepositoryURL)",
                revision: "\(pinnedPublicSDKRevision)"
            )
        }()

        let package = Package(
            name: "\(identity.packageName)",
            platforms: [
                .macOS(.v14)
            ],
            products: [
                .library(name: "\(identity.libraryTarget)", targets: ["\(identity.libraryTarget)"]),
                .executable(name: "\(identity.executableProduct)", targets: ["\(identity.executableProduct)"])
            ],
            dependencies: [
                sdkDependency
            ],
            targets: [
                .target(
                    name: "\(identity.libraryTarget)",
                    dependencies: [
                        .product(name: "MacHooSDK", package: sdkPackageIdentity)
                    ]
                ),
                .executableTarget(
                    name: "\(identity.executableProduct)",
                    dependencies: [
                        .target(name: "\(identity.libraryTarget)"),
                        .product(name: "MacHooSDK", package: sdkPackageIdentity)
                    ]
                ),
                .testTarget(
                    name: "\(identity.testTarget)",
                    dependencies: [
                        .target(name: "\(identity.libraryTarget)"),
                        .product(name: "MacHooSDK", package: sdkPackageIdentity),
                        .product(name: "MacHooSDKTesting", package: sdkPackageIdentity)
                    ]
                )
            ]
        )
        """

    }

    private static func renderRunnerRuntimeSwift() -> String {

        """
        import Darwin
        import Foundation
        import MacHooSDK

        /// Hosts a `MacHooPlugin` over local Unix socket IPC with hot-reload (`SIGUSR1`) and clean shutdown signals.
        @MainActor
        enum ExtensionRuntime {

            static func run(
                _ plugin: any MacHooPlugin,
                arguments: [String] = Array(CommandLine.arguments.dropFirst())
            ) async throws {

                var socketURL = MacHooSDK.defaultSocketURL
                if let index = arguments.firstIndex(of: "--socket"), index + 1 < arguments.count {

                    socketURL = URL(fileURLWithPath: arguments[index + 1])

                }

                let runner = MacHooOutOfProcessRunner(plugin: plugin, socketURL: socketURL)
                try await runner.start()

                let gate = ShutdownGate()
                let preparingForReload = await withCheckedContinuation { continuation in
                    gate.arm(runner: runner, continuation: continuation)
                }

                await runner.stop(preparingForReload: preparingForReload)

            }

        }

        @MainActor
        private final class ShutdownGate {

            private var continuation: CheckedContinuation<Bool, Never>?
            private var sources: [any DispatchSourceSignal] = []

            func arm(
                runner: MacHooOutOfProcessRunner,
                continuation: CheckedContinuation<Bool, Never>
            ) {

                self.continuation = continuation

                let previousDisconnect = runner.client.onDisconnect
                runner.client.onDisconnect = { [weak self] in
                    previousDisconnect?()
                    self?.finish(preparingForReload: false)
                }

                for (sig, reload) in [(SIGUSR1, true), (SIGTERM, false), (SIGINT, false)] {

                    Darwin.signal(sig, SIG_IGN)
                    let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
                    source.setEventHandler { [weak self] in
                        Task { @MainActor in
                            self?.finish(preparingForReload: reload)
                        }
                    }
                    source.resume()
                    sources.append(source)

                }

            }

            func finish(preparingForReload: Bool) {

                guard let continuation else { return }
                self.continuation = nil
                for source in sources { source.cancel() }
                sources.removeAll()
                continuation.resume(returning: preparingForReload)

            }

        }
        """

    }

    private static func renderRunnerEntrySwift(identity: MacHooProjectIdentity) -> String {

        """
        import Darwin
        import Foundation
        import \(identity.libraryTarget)

        @main
        struct \(identity.executableProduct)Main {

            @MainActor
            static func main() async {

                do {

                    try await ExtensionRuntime.run(\(identity.pluginTypeName)())

                } catch {

                    fputs("[\(identity.canonicalSlug)] Error: \\(error.localizedDescription)\\n", stderr)
                    exit(1)

                }

            }

        }
        """

    }

    // MARK: - Plugin Source Renderers (8 Standalone Templates)

    private static func renderManifestExpression(_ manifest: MacHooProjectDescriptor.ManifestConfig) -> String {

        let idLit      = MacHooProjectIdentity.swiftStringLiteral(manifest.id)
        let nameLit    = MacHooProjectIdentity.swiftStringLiteral(manifest.name)
        let verLit     = MacHooProjectIdentity.swiftStringLiteral(manifest.version)
        let sumLit     = MacHooProjectIdentity.swiftStringLiteral(manifest.summary)
        let symLit     = MacHooProjectIdentity.swiftStringLiteral(manifest.symbolName)
        let minSDKLit  = MacHooProjectIdentity.swiftStringLiteral(manifest.minimumSDKVersion)
        let perms      = manifest.requiredPermissions.map { ".\($0.rawValue)" }.joined(separator: ", ")
        let keywords   = manifest.keywords.map { MacHooProjectIdentity.swiftStringLiteral($0) }.joined(separator: ", ")
        let activation = renderActivationPolicyExpression(manifest.activationPolicy)
        let authorLine = manifest.author.map { "\n        author: \(MacHooProjectIdentity.swiftStringLiteral($0))," } ?? ""

        return """
        PluginManifest(
                id: \(idLit),
                name: \(nameLit),
                version: \(verLit),
                summary: \(sumLit),\(authorLine)
                category: .\(manifest.category.rawValue),
                symbolName: \(symLit),
                minimumSDKVersion: \(minSDKLit),
                requiredPermissions: [\(perms)],
                keywords: [\(keywords)],
                activationPolicy: \(activation)
            )
        """

    }

    private static func renderActivationPolicyExpression(_ policy: PluginActivationPolicy) -> String {

        switch policy {
        case .alwaysOn:
            return ".alwaysOn"
        case .onDemand(let triggers, let idleTimeoutSeconds):
            let renderedTriggers = triggers.map { trigger -> String in
                switch trigger {
                case .launcherQuery:               return ".launcherQuery"
                case .urlRoute:                    return ".urlRoute"
                case .hotkey:                      return ".hotkey"
                case .fileDrop(let utis):
                    let list = utis.map { MacHooProjectIdentity.swiftStringLiteral($0) }.joined(separator: ", ")
                    return ".fileDrop(utis: [\(list)])"
                case .schedule(let interval):      return ".schedule(intervalSeconds: \(interval))"
                case .systemEvent(let kind):       return ".systemEvent(\(MacHooProjectIdentity.swiftStringLiteral(kind)))"
                case .extensionIntent(let intent): return ".extensionIntent(\(MacHooProjectIdentity.swiftStringLiteral(intent)))"
                }
            }.joined(separator: ", ")
            return ".onDemand(triggers: [\(renderedTriggers)], idleTimeoutSeconds: \(Int(idleTimeoutSeconds.rounded())))"
        }

    }

    private static func renderPluginSource(
        identity: MacHooProjectIdentity,
        descriptor: MacHooProjectDescriptor,
        template: MacHooProjectTemplate
    ) -> String {

        let manifestExpr = renderManifestExpression(descriptor.manifest)
        let titleLit     = MacHooProjectIdentity.swiftStringLiteral(identity.displayName)
        let slugLit      = MacHooProjectIdentity.swiftStringLiteral(identity.canonicalSlug)
        let typeName     = identity.pluginTypeName
        let toolPrefix   = identity.canonicalSlug.replacingOccurrences(of: "-", with: "_")

        switch template {

        case .blank:
            return """
            import Foundation
            import MacHooSDK

            /// Minimal standalone `MacHooSDK` extension with action routing and hot-reload state preservation.
            @MainActor
            public final class \(typeName): MacHooDeclarativePlugin {

                public let manifest = \(manifestExpr)

                public private(set) var pingCount = 0

                public init() {}

                public var actionRoutes: [MacHooActionRoute] {

                    MacHooActionRoute("ping") { [weak self] _, context in
                        guard let self else { return }
                        self.pingCount += 1
                        try self.publishActivity(in: context)
                    }

                }

                public func activate(in context: any MacHooHostContext) async throws {

                    try publishActivity(in: context)

                }

                public func captureReloadState() -> Data? {

                    try? JSONEncoder().encode(["pingCount": pingCount])

                }

                public func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

                    guard let state = try? JSONDecoder().decode([String: Int].self, from: data),
                          let count = state["pingCount"]
                    else { return }
                    pingCount = count
                    try? publishActivity(in: context)

                }

                private func publishActivity(in context: any MacHooHostContext) throws {

                    try context.publish(
                        NotchActivity(
                            id: "status",
                            pluginID: manifest.id,
                            cameraCutoutLayout: .flankCamera,
                            content: NotchContent(
                                title: \(titleLit),
                                subtitle: pingCount == 0 ? "Ready" : "Pinged \\(pingCount)×",
                                symbolName: "sparkles",
                                badgeText: pingCount == 0 ? "Ready" : "\\(pingCount)",
                                actions: [NotchContentAction(id: "ping", title: "Ping", role: .primary)]
                            )
                        )
                    )

                }

            }
            """

        case .notch:
            return """
            import Foundation
            import MacHooSDK

            /// Camera-safe notch activity and expanded panel using keyed atomic surface patches.
            @MainActor
            public final class \(typeName): MacHooDeclarativePlugin {

                public let manifest = \(manifestExpr)

                public private(set) var isRunning = false
                public private(set) var toggleCount = 0

                public init() {}

                public var actionRoutes: [MacHooActionRoute] {

                    MacHooActionRoute("toggle") { [weak self] _, context in
                        guard let self else { return }
                        self.isRunning.toggle()
                        self.toggleCount += 1
                        try self.publishActivity(in: context)
                        try await self.patchStatus(in: context)
                    }

                }

                public func activate(in context: any MacHooHostContext) async throws {

                    try publishActivity(in: context)
                    try await publishPanel(in: context)

                }

                public func captureReloadState() -> Data? {

                    try? JSONEncoder().encode(["running": isRunning ? 1 : 0, "count": toggleCount])

                }

                public func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

                    guard let state = try? JSONDecoder().decode([String: Int].self, from: data) else { return }
                    isRunning   = (state["running"] ?? 0) == 1
                    toggleCount = state["count"] ?? 0
                    try? publishActivity(in: context)
                    try? await publishPanel(in: context)

                }

                private func statusNode() -> MacHooViewNode {

                    MacHooText(
                        isRunning ? "Active · \\(toggleCount) runs" : "Paused · \\(toggleCount) runs",
                        style: .subheadline,
                        weight: .medium
                    )

                }

                private func publishActivity(in context: any MacHooHostContext) throws {

                    try context.publish(
                        NotchActivity(
                            id: "session",
                            pluginID: manifest.id,
                            style: isRunning ? .live : .standard,
                            cameraCutoutLayout: .flankCamera,
                            content: NotchContent(
                                title: \(titleLit),
                                subtitle: isRunning ? "Active" : "Paused",
                                symbolName: isRunning ? "bolt.fill" : "sparkle",
                                badgeText: isRunning ? "ON" : "OFF",
                                actions: [NotchContentAction(id: "toggle", title: isRunning ? "Pause" : "Start", role: .primary)]
                            )
                        )
                    )

                }

                private func publishPanel(in context: any MacHooHostContext) async throws {

                    let node = MacHooVStack(spacing: 10) {
                        MacHooTemplates.cameraSafeHeader(
                            title: \(titleLit),
                            subtitle: "Camera-cutout safe expanded panel",
                            symbolName: "sparkle",
                            badgeText: isRunning ? "LIVE" : "IDLE"
                        )
                        statusNode().keyed("status-label")
                        MacHooButton(id: "toggle", title: isRunning ? "Pause" : "Start", symbolName: "playpause", role: .primary)
                    }
                    try await context.capabilities.surfaces.publishSurface(
                        SurfaceUpsertPayload(
                            pluginID: manifest.id,
                            surfaceID: "panel",
                            kind: .expandedPanel,
                            title: \(titleLit),
                            cameraCutoutLayout: .belowCamera,
                            node: node
                        )
                    )

                }

                private func patchStatus(in context: any MacHooHostContext) async throws {

                    try await context.capabilities.surfaces.patchSurface(
                        SurfacePatchPayload(
                            pluginID: manifest.id,
                            surfaceID: "panel",
                            kind: .expandedPanel,
                            patches: [MacHooNodePatch(targetNodeID: "status-label", replacement: statusNode())]
                        )
                    )

                }

            }
            """

        case .floating:
            return """
            import Foundation
            import MacHooSDK

            /// Interactive draggable floating card supporting size presets and edge stashing.
            @MainActor
            public final class \(typeName): MacHooDeclarativePlugin {

                public let manifest = \(manifestExpr)

                public private(set) var sizePreset: MacHooFloatingSizePreset = .medium

                public init() {}

                public var actionRoutes: [MacHooActionRoute] {

                    MacHooActionRoute("cycle-size") { [weak self] _, context in
                        guard let self else { return }
                        self.sizePreset = switch self.sizePreset {
                        case .compact: .medium
                        case .medium:  .large
                        case .large:   .compact
                        }
                        try await self.publishCard(in: context)
                    }

                }

                public func activate(in context: any MacHooHostContext) async throws {

                    try await publishCard(in: context)

                }

                public func captureReloadState() -> Data? {

                    try? JSONEncoder().encode(sizePreset)

                }

                public func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

                    guard let restored = try? JSONDecoder().decode(MacHooFloatingSizePreset.self, from: data) else { return }
                    sizePreset = restored
                    try? await publishCard(in: context)

                }

                private func publishCard(in context: any MacHooHostContext) async throws {

                    let card = MacHooViewNode.presentation(
                        style: MacHooPresentation(fillWidth: true, liquidGlass: true),
                        child: MacHooGlassCard {
                            MacHooTemplates.statusRow(
                                title: \(titleLit),
                                subtitle: "Preset: \\(sizePreset.rawValue)",
                                symbolName: "rectangle.on.rectangle",
                                badgeText: sizePreset.rawValue.uppercased()
                            )
                            MacHooButton(id: "cycle-size", title: "Cycle Size", symbolName: "arrow.up.left.and.arrow.down.right", role: .primary)
                        }
                    )
                    try await context.capabilities.surfaces.publishSurface(
                        SurfaceUpsertPayload(
                            pluginID: manifest.id,
                            surfaceID: "card",
                            kind: .floatingPopover,
                            title: \(titleLit),
                            preferredWidth: sizePreset == .compact ? 240 : (sizePreset == .medium ? 320 : 400),
                            node: card,
                            floatingPolicy: MacHooFloatingSurfacePolicy(
                                isDraggable: true,
                                supportedSizePresets: [.compact, .medium, .large],
                                activeSizePreset: sizePreset,
                                allowsEdgeStash: true,
                                preservesPositionOnUpdate: true,
                                hitTestVisibleCardOnly: true,
                                anchorDialogsToVisualCard: true,
                                windowLevel: .floating
                            )
                        )
                    )

                }

            }
            """

        case .desktopWidget:
            return """
            import Foundation
            import MacHooSDK

            /// Desktop-level pinned mini-widget that observes host-multiplexed system statistics.
            @MainActor
            public final class \(typeName): MacHooDeclarativePlugin {

                public let manifest = \(manifestExpr)

                public private(set) var latestStats: SystemStatsSnapshot?
                private var statsSubscription: MacHooSubscription?

                public init() {}

                public var actionRoutes: [MacHooActionRoute] {

                    MacHooActionRoute("refresh") { [weak self] _, context in
                        guard let self else { return }
                        self.latestStats = context.capabilities.systemStats.currentStats
                        try await self.publishWidget(in: context)
                    }

                }

                public func activate(in context: any MacHooHostContext) async throws {

                    latestStats = context.capabilities.systemStats.currentStats
                    statsSubscription = context.capabilities.systemStats.onStatsChanged.connect { [weak self] sample in
                        guard let self else { return }
                        self.latestStats = sample
                        Task { @MainActor in try? await self.publishWidget(in: context) }
                    }
                    try await publishWidget(in: context)

                }

                public func deactivate() async {

                    statsSubscription?.disconnect()
                    statsSubscription = nil

                }

                private func publishWidget(in context: any MacHooHostContext) async throws {

                    let cpuLabel = latestStats.map { "\\(Int($0.cpuPercent.rounded()))%" } ?? "--"
                    let memLabel = latestStats.map {
                        String(format: "%.1f / %.0f GB", $0.memoryUsedMB / 1024.0, $0.memoryTotalMB / 1024.0)
                    } ?? "Waiting for sample"
                    let node = MacHooVStack(spacing: 8) {
                        MacHooTemplates.metricTile(
                            id: "cpu-value",
                            title: \(titleLit),
                            value: cpuLabel,
                            subtitle: memLabel,
                            symbolName: "cpu"
                        )
                        MacHooButton(id: "refresh", title: "Refresh", symbolName: "arrow.clockwise")
                    }
                    try await context.capabilities.surfaces.publishSurface(
                        SurfaceUpsertPayload(
                            pluginID: manifest.id,
                            surfaceID: "desktop-widget",
                            kind: .pinnedMiniWidget,
                            title: \(titleLit),
                            preferredWidth: 220,
                            node: node,
                            floatingPolicy: MacHooFloatingSurfacePolicy(
                                isDraggable: true,
                                supportedSizePresets: [.compact, .medium],
                                activeSizePreset: .compact,
                                allowsEdgeStash: true,
                                preservesPositionOnUpdate: true,
                                windowLevel: .desktop,
                                allowsHoverElevation: true,
                                allowsPinchResize: true
                            )
                        )
                    )

                }

            }
            """

        case .music:
            return """
            import Foundation
            import MacHooSDK

            /// Floating media card exercising MacHooSDK 2.2 (wire 1.7) playback snapshots, timed lyrics, and correlated controls.
            @MainActor
            public final class \(typeName): MacHooDeclarativePlugin {

                public let manifest = \(manifestExpr)

                public private(set) var playback: MediaPlaybackSnapshot?
                public private(set) var lyrics: MediaLyricsSnapshot?
                public private(set) var outputDevice: AudioDeviceSnapshot?
                private var subscriptions: [MacHooSubscription] = []

                public init() {}

                public var actionRoutes: [MacHooActionRoute] {

                    MacHooActionRoute("media.playPause") { [weak self] _, context in
                        try await self?.sendMedia(.playPause, in: context)
                    }
                    MacHooActionRoute("media.next") { [weak self] _, context in
                        try await self?.sendMedia(.nextTrack, in: context)
                    }
                    MacHooActionRoute("media.previous") { [weak self] _, context in
                        try await self?.sendMedia(.previousTrack, in: context)
                    }
                    MacHooActionRoute("media.seek") { [weak self] action, context in
                        guard let raw = action.parameters["seconds"], let seconds = Double(raw), seconds.isFinite else { return }
                        try await self?.sendMedia(.seek(positionSeconds: max(0, seconds)), in: context)
                    }

                }

                public func activate(in context: any MacHooHostContext) async throws {

                    playback     = context.capabilities.media.currentPlayback
                    lyrics       = context.capabilities.media.currentLyrics
                    outputDevice = context.capabilities.audioDevice.currentOutput

                    subscriptions = [
                        context.capabilities.media.onPlaybackChanged.connect { [weak self] sample in
                            guard let self else { return }
                            self.playback = sample
                            Task { @MainActor in try? await self.publishCard(in: context) }
                        },
                        context.capabilities.media.onLyricsChanged.connect { [weak self] sample in
                            guard let self else { return }
                            self.lyrics = sample
                            Task { @MainActor in try? await self.publishCard(in: context) }
                        },
                        context.capabilities.audioDevice.onAudioDeviceChanged.connect { [weak self] audio in
                            guard let self else { return }
                            self.outputDevice = audio
                            Task { @MainActor in try? await self.publishCard(in: context) }
                        }
                    ]
                    try await publishCard(in: context)

                }

                public func deactivate() async {

                    for sub in subscriptions { sub.disconnect() }
                    subscriptions.removeAll()

                }

                private func sendMedia(_ action: MediaControlAction, in context: any MacHooHostContext) async throws {

                    let request = MediaCommandRequest(
                        expectedTrackID: playback?.trackID,
                        expectedSessionID: playback?.sessionID,
                        action: action
                    )
                    _ = try await context.capabilities.media.sendCommand(request)

                }

                private func publishCard(in context: any MacHooHostContext) async throws {

                    let trackTitle = playback?.title ?? "Nothing Playing"
                    let artistLine = playback?.artist ?? (outputDevice?.outputDeviceName ?? "Waiting for media")
                    let card = MacHooViewNode.presentation(
                        style: MacHooPresentation(
                            fillWidth: true,
                            liquidGlass: true,
                            compactProgress: true,
                            lyricLines: 2,
                            lyricSeekActionID: "media.seek",
                            swipeLeftActionID: "media.next",
                            swipeRightActionID: "media.previous"
                        ),
                        child: MacHooVStack(spacing: 10) {
                            MacHooHStack(spacing: 10) {
                                MacHooMediaArtwork(
                                    imageData: playback?.artworkData,
                                    motionReference: playback?.artworkMotionReference,
                                    size: 56,
                                    cornerRadius: 10
                                )
                                MacHooVStack(spacing: 2, alignment: .leading) {
                                    MacHooText(trackTitle, style: .headline, weight: .semibold, lineLimit: 1)
                                    MacHooText(artistLine, style: .caption, weight: .regular, lineLimit: 1)
                                }
                            }
                            if let sample = playback, sample.duration > 0 {
                                MacHooMediaProgress(
                                    clockAnchor: Date(timeIntervalSince1970: sample.clockAnchorEpoch ?? Date().timeIntervalSince1970),
                                    elapsedAtAnchor: sample.elapsed,
                                    duration: sample.duration,
                                    playbackRate: sample.playbackRate ?? (sample.isPlaying ? 1.0 : 0.0),
                                    isPlaying: sample.isPlaying,
                                    seekActionID: sample.canSeek == true ? "media.seek" : nil
                                )
                            }
                            if let sample = playback, let lyrics, !lyrics.lines.isEmpty {
                                MacHooTimedLyrics(
                                    lines: lyrics.lines,
                                    clockAnchor: Date(timeIntervalSince1970: sample.clockAnchorEpoch ?? Date().timeIntervalSince1970),
                                    elapsedAtAnchor: sample.elapsed,
                                    playbackRate: sample.playbackRate ?? (sample.isPlaying ? 1.0 : 0.0),
                                    isPlaying: sample.isPlaying,
                                    showRomanization: lyrics.hasRomanization
                                )
                            }
                            MacHooTemplates.actionBar([
                                MacHooButton(id: "media.previous", title: "Prev", symbolName: "backward.fill"),
                                MacHooButton(
                                    id: "media.playPause",
                                    title: playback?.isPlaying == true ? "Pause" : "Play",
                                    symbolName: playback?.isPlaying == true ? "pause.fill" : "play.fill",
                                    role: .primary
                                ),
                                MacHooButton(id: "media.next", title: "Next", symbolName: "forward.fill")
                            ])
                        }
                    )
                    try await context.capabilities.surfaces.publishSurface(
                        SurfaceUpsertPayload(
                            pluginID: manifest.id,
                            surfaceID: "music-card",
                            kind: .floatingPopover,
                            title: \(titleLit),
                            preferredWidth: 320,
                            node: card,
                            floatingPolicy: MacHooFloatingSurfacePolicy(
                                isDraggable: true,
                                allowsEdgeStash: true,
                                windowLevel: .floating,
                                fullScreenAuxiliary: true
                            )
                        )
                    )

                }

            }
            """

        case .menuBar:
            return """
            import Foundation
            import MacHooSDK

            /// Menu bar extra with segmented mode switching and hot-reload state preservation.
            @MainActor
            public final class \(typeName): MacHooDeclarativePlugin {

                public let manifest = \(manifestExpr)

                public private(set) var mode = "ready"

                public init() {}

                public var actionRoutes: [MacHooActionRoute] {

                    MacHooActionRoute("set-mode") { [weak self] action, context in
                        guard let self else { return }
                        let candidate = action.parameters["value"] ?? action.parameters["selectedID"] ?? "ready"
                        guard ["ready", "busy", "away"].contains(candidate) else { return }
                        self.mode = candidate
                        try await self.publishMenuBar(in: context)
                    }
                    MacHooActionRoute("reset") { [weak self] _, context in
                        guard let self else { return }
                        self.mode = "ready"
                        try await self.publishMenuBar(in: context)
                    }

                }

                public func activate(in context: any MacHooHostContext) async throws {

                    try await publishMenuBar(in: context)

                }

                public func captureReloadState() -> Data? {

                    try? JSONEncoder().encode(["mode": mode])

                }

                public func restoreReloadState(_ data: Data, in context: any MacHooHostContext) async {

                    guard let state = try? JSONDecoder().decode([String: String].self, from: data),
                          let restored = state["mode"]
                    else { return }
                    mode = restored
                    try? await publishMenuBar(in: context)

                }

                private func publishMenuBar(in context: any MacHooHostContext) async throws {

                    let node = MacHooVStack(spacing: 10) {
                        MacHooTemplates.statusRow(
                            title: \(titleLit),
                            subtitle: "Current mode: \\(mode)",
                            symbolName: "menubar.rectangle",
                            badgeText: mode.uppercased()
                        )
                        MacHooSegmented(
                            key: "mode",
                            options: [
                                MacHooPickerOption(id: "ready", label: "Ready"),
                                MacHooPickerOption(id: "busy", label: "Busy"),
                                MacHooPickerOption(id: "away", label: "Away")
                            ],
                            selectedID: mode,
                            actionID: "set-mode"
                        )
                        MacHooButton(id: "reset", title: "Reset Status", symbolName: "arrow.counterclockwise")
                    }
                    try await context.capabilities.surfaces.publishSurface(
                        SurfaceUpsertPayload(
                            pluginID: manifest.id,
                            surfaceID: "menubar",
                            kind: .menuBarExtra,
                            title: \(titleLit),
                            symbolName: "menubar.rectangle",
                            badgeText: mode.uppercased(),
                            node: node
                        )
                    )

                }

            }
            """

        case .automation:
            return """
            import Foundation
            import MacHooSDK

            /// On-demand automation extension exposing Launcher search, an MCP tool, and deep-link URL routes.
            @MainActor
            public final class \(typeName): MacHooDeclarativePlugin {

                public let manifest = \(manifestExpr)

                public private(set) var runCount = 0
                public private(set) var lastRoutePath: String?
                private var subscriptions: [MacHooSubscription] = []

                public init() {}

                public var actionRoutes: [MacHooActionRoute] {

                    MacHooActionRoute("run") { [weak self] _, _ in
                        self?.runCount += 1
                    }

                }

                public var declarativeMCPTools: [MacHooDeclarativeMCPTool] {

                    MacHooDeclarativeMCPTool(
                        name: "\(toolPrefix)_status",
                        title: "\(identity.displayName) Status",
                        description: "Returns execution count and last URL route for \(identity.displayName)."
                    ) { [weak self] event, _ in
                        let count = self?.runCount ?? 0
                        let route = self?.lastRoutePath ?? "none"
                        return MCPToolResultPayload(
                            pluginID: self?.manifest.id ?? \(MacHooProjectIdentity.swiftStringLiteral(descriptor.manifest.id)),
                            invocationID: event.invocationID,
                            toolName: event.toolName,
                            contentText: "runs=\\(count), lastRoute=\\(route)"
                        )
                    }

                }

                public func activate(in context: any MacHooHostContext) async throws {

                    try await context.capabilities.surfaces.syncContributions(
                        ContributionSyncPayload(
                            pluginID: manifest.id,
                            launcherItems: [
                                LauncherItemContribution(
                                    id: "run",
                                    title: "Run \(identity.displayName)",
                                    subtitle: "Trigger automation action",
                                    keywords: [\(slugLit), "automation"],
                                    symbolName: "bolt.circle",
                                    actionID: "run",
                                    category: .developer
                                )
                            ],
                            mcpTools: declarativeMCPTools.map(\\.contribution),
                            supportsLiveLauncherQuery: true
                        )
                    )

                    subscriptions = [
                        context.capabilities.surfaces.onLauncherQuery.connect { [weak self] query in
                            guard let self else { return }
                            let item = LauncherDynamicResult(
                                id: "match-\\(query.queryID)",
                                title: "Run \(identity.displayName): \\(query.query)",
                                subtitle: "Executed \\(self.runCount) times",
                                symbolName: "bolt.circle",
                                actionID: "run"
                            )
                            let reply = LauncherQueryResultPayload(
                                pluginID: self.manifest.id,
                                queryID: query.queryID,
                                results: [item]
                            )
                            Task { @MainActor in try? await context.capabilities.surfaces.submitLauncherResults(reply) }
                        },
                        context.capabilities.surfaces.onMCPToolInvoked.connect { [weak self] event in
                            guard let self else { return }
                            Task { @MainActor in _ = try? await self.dispatchDeclarativeMCPInvocation(event, in: context) }
                        },
                        context.capabilities.urlRoutes.onURLRoute.connect { [weak self] route in
                            guard let self else { return }
                            self.lastRoutePath = route.path
                            self.runCount += 1
                        }
                    ]

                }

                public func deactivate() async {

                    for sub in subscriptions { sub.disconnect() }
                    subscriptions.removeAll()

                }

            }
            """

        case .settings:
            return """
            import Foundation
            import MacHooSDK

            /// Declarative Settings form backed by scoped `@MacHooSetting` persistence and `PluginBackupSchema`.
            @MainActor
            public final class \(typeName): MacHooDeclarativePlugin {

                public let manifest = \(manifestExpr)

                @MacHooSetting(key: "enabled", title: "Enable \(identity.displayName)")
                public var isEnabled: Bool = true

                @MacHooSetting(key: "refreshInterval", title: "Refresh Interval")
                public var refreshInterval: Double = 30

                @MacHooSetting(key: "accentHex", title: "Accent Color")
                public var accentHex: String = "#0A84FF"

                public var backupSchema: PluginBackupSchema {

                    PluginBackupSchema(
                        boolKeys: ["enabled"],
                        doubleKeys: ["refreshInterval"],
                        stringKeys: ["accentHex"]
                    )

                }

                public init() {}

                public var actionRoutes: [MacHooActionRoute] {

                    MacHooActionRoute("settings.toggle") { [weak self] action, context in
                        guard let self else { return }
                        if let raw = action.parameters["value"] {
                            self.isEnabled = (raw.lowercased() == "true" || raw == "1")
                        } else {
                            self.isEnabled.toggle()
                        }
                        try await self.publishForm(in: context)
                    }
                    MacHooActionRoute("settings.interval") { [weak self] action, context in
                        guard let self, let raw = action.parameters["value"], let value = Double(raw), value.isFinite else { return }
                        self.refreshInterval = max(5, min(300, value))
                        try await self.publishForm(in: context)
                    }
                    MacHooActionRoute("settings.accent") { [weak self] action, context in
                        guard let self, let hex = action.parameters["value"], hex.count == 7 || hex.count == 9 else { return }
                        self.accentHex = hex
                        try await self.publishForm(in: context)
                    }

                }

                public func activate(in context: any MacHooHostContext) async throws {

                    $isEnabled.bind(context.storage)
                    $refreshInterval.bind(context.storage)
                    $accentHex.bind(context.storage)
                    try await publishForm(in: context)

                }

                private func publishForm(in context: any MacHooHostContext) async throws {

                    let form = MacHooVStack(spacing: 10) {
                        MacHooToggle(key: "enabled", title: "Enable \(identity.displayName)", isOn: isEnabled, actionID: "settings.toggle")
                        MacHooStepper(
                            key: "refreshInterval",
                            title: "Refresh Interval",
                            value: refreshInterval,
                            min: 5,
                            max: 300,
                            step: 5,
                            unit: "s",
                            actionID: "settings.interval"
                        )
                        MacHooColorPicker(key: "accentHex", title: "Accent Color", hexValue: accentHex, actionID: "settings.accent")
                    }
                    try await context.capabilities.surfaces.publishSurface(
                        SurfaceUpsertPayload(
                            pluginID: manifest.id,
                            surfaceID: "settings",
                            kind: .settingsForm,
                            title: "\(identity.displayName) Settings",
                            node: form
                        )
                    )

                }

            }
            """

        }

    }

    // MARK: - Test Renderers

    private static func renderTestsSwift(
        identity: MacHooProjectIdentity,
        descriptor: MacHooProjectDescriptor,
        template: MacHooProjectTemplate
    ) -> String {

        let typeName = identity.pluginTypeName
        let suiteLit = MacHooProjectIdentity.swiftStringLiteral("\(identity.displayName) Plugin")
        let idLit    = MacHooProjectIdentity.swiftStringLiteral(descriptor.manifest.id)
        let toolName = "\(identity.canonicalSlug.replacingOccurrences(of: "-", with: "_"))_status"

        let templateTests: String
        switch template {

        case .blank:
            templateTests = """
                @Test("Publishes activity, handles ping action, and preserves state across hot-swap")
                @MainActor
                func testLifecycleAndHotSwap() async throws {

                    let harness = PluginTestHarness()
                    let v1      = \(typeName)()
                    try await harness.load(v1)
                    #expect(v1.manifest.id == \(idLit))
                    #expect(harness.registry.activity(pluginID: v1.manifest.id, id: "status")?.cameraCutoutLayout == .flankCamera)

                    try await harness.send(actionID: "ping", to: v1.manifest.id, activityID: "status")
                    #expect(v1.pingCount == 1)

                    let v2     = \(typeName)()
                    let result = try await harness.hotSwap(pluginID: v1.manifest.id, with: v2)
                    #expect(result.restoredState)
                    #expect(v2.pingCount == 1)

                    await harness.tearDown()

                }
            """

        case .notch:
            templateTests = """
                @Test("Publishes camera-safe notch activity and patches expanded panel")
                @MainActor
                func testNotchAndPanelPatch() async throws {

                    let harness = PluginTestHarness()
                    let v1      = \(typeName)()
                    try await harness.load(v1)

                    let activity = try #require(harness.registry.activity(pluginID: v1.manifest.id, id: "session"))
                    #expect(activity.cameraCutoutLayout == .flankCamera)
                    let surface = try #require(harness.capabilities.publishedSurfaces.first { $0.kind == .expandedPanel })
                    #expect(surface.cameraCutoutLayout == .belowCamera)
                    try surface.validate()

                    try await harness.send(actionID: "toggle", to: v1.manifest.id, activityID: "session")
                    #expect(v1.isRunning)
                    #expect(harness.capabilities.patchedSurfaces.count == 1)

                    let v2 = \(typeName)()
                    _ = try await harness.hotSwap(pluginID: v1.manifest.id, with: v2)
                    #expect(v2.isRunning && v2.toggleCount == 1)

                    await harness.tearDown()

                }
            """

        case .floating:
            templateTests = """
                @Test("Publishes floating popover policy, cycles presets, and preserves state on hot-swap")
                @MainActor
                func testFloatingCardLifecycle() async throws {

                    let harness = PluginTestHarness()
                    let v1      = \(typeName)()
                    try await harness.load(v1)

                    let surface = try #require(harness.capabilities.publishedSurfaces.first { $0.kind == .floatingPopover })
                    try surface.validate()
                    #expect(surface.floatingPolicy?.isDraggable == true)
                    #expect(surface.floatingPolicy?.activeSizePreset == .medium)

                    try await harness.send(actionID: "cycle-size", to: v1.manifest.id, activityID: "card")
                    #expect(v1.sizePreset == .large)

                    let v2 = \(typeName)()
                    _ = try await harness.hotSwap(pluginID: v1.manifest.id, with: v2)
                    #expect(v2.sizePreset == .large)

                    await harness.tearDown()

                }
            """

        case .desktopWidget:
            templateTests = """
                @Test("Publishes desktop-level pinned mini-widget and reacts to system stats")
                @MainActor
                func testDesktopWidgetStats() async throws {

                    let harness = PluginTestHarness()
                    let plugin  = \(typeName)()
                    try await harness.load(plugin)

                    let surface = try #require(harness.capabilities.publishedSurfaces.first { $0.kind == .pinnedMiniWidget })
                    try surface.validate()
                    #expect(surface.floatingPolicy?.windowLevel == .desktop)
                    #expect(surface.floatingPolicy?.allowsHoverElevation == true)

                    harness.capabilities.simulateSystemStats(
                        SystemStatsSnapshot(cpuPercent: 42, memoryUsedMB: 8_192, memoryTotalMB: 16_384)
                    )
                    try await Task.sleep(for: .milliseconds(30))
                    #expect(plugin.latestStats?.cpuPercent == 42)

                    await harness.tearDown()

                }
            """

        case .music:
            templateTests = """
                @Test("Renders wire 1.7 media snapshot with lyrics and sends correlated media commands")
                @MainActor
                func testMusicMediaCard() async throws {

                    let harness = PluginTestHarness()
                    let plugin  = \(typeName)()
                    try await harness.load(plugin)

                    let sample = MediaPlaybackSnapshot(
                        isPlaying: true,
                        title: "Night Drive",
                        artist: "Signal Trio",
                        duration: 180,
                        elapsed: 30,
                        trackID: "trk-1",
                        clockAnchorEpoch: 1_750_000_000,
                        playbackRate: 1.0,
                        sessionID: "sess-1",
                        canSeek: true
                    )
                    harness.capabilities.simulateMediaPlayback(sample)
                    harness.capabilities.simulateMediaLyrics(
                        MediaLyricsSnapshot(
                            trackID: "trk-1",
                            lines: [MacHooTimedLyricLine(id: "l1", startSeconds: 0, endSeconds: 40, text: "First line")]
                        )
                    )
                    try await Task.sleep(for: .milliseconds(30))

                    let surface = try #require(harness.capabilities.publishedSurfaces.first { $0.surfaceID == "music-card" })
                    try surface.validate()

                    try await harness.send(actionID: "media.playPause", to: plugin.manifest.id)
                    try await harness.send(actionID: "media.seek", to: plugin.manifest.id, parameters: ["seconds": "45"])
                    #expect(harness.capabilities.sentMediaCommandRequests.count == 2)
                    #expect(harness.capabilities.sentMediaCommandRequests.first?.expectedTrackID == "trk-1")
                    #expect(harness.capabilities.sentMediaCommandRequests.first?.expectedSessionID == "sess-1")

                    await harness.tearDown()

                }
            """

        case .menuBar:
            templateTests = """
                @Test("Publishes menu bar extra, switches mode, and preserves state on hot-swap")
                @MainActor
                func testMenuBarModeSwitch() async throws {

                    let harness = PluginTestHarness()
                    let v1      = \(typeName)()
                    try await harness.load(v1)

                    let surface = try #require(harness.capabilities.publishedSurfaces.first { $0.kind == .menuBarExtra })
                    try surface.validate()

                    try await harness.send(actionID: "set-mode", to: v1.manifest.id, parameters: ["value": "busy"])
                    #expect(v1.mode == "busy")

                    let v2 = \(typeName)()
                    _ = try await harness.hotSwap(pluginID: v1.manifest.id, with: v2)
                    #expect(v2.mode == "busy")

                    await harness.tearDown()

                }
            """

        case .automation:
            templateTests = """
                @Test("Declares on-demand policy and handles Launcher queries, MCP calls, and URL routes")
                @MainActor
                func testAutomationContributions() async throws {

                    let harness = PluginTestHarness()
                    let plugin  = \(typeName)()
                    try await harness.load(plugin)

                    if case .onDemand(let triggers, _) = plugin.manifest.effectiveActivationPolicy {
                        #expect(triggers.contains(.launcherQuery))
                        #expect(triggers.contains(.urlRoute))
                    } else {
                        Issue.record("Expected on-demand activation policy.")
                    }

                    #expect(harness.capabilities.syncedContributions.first?.mcpTools.first?.name == "\(toolName)")

                    harness.capabilities.simulateURLRoute(URLRouteEvent(pluginID: plugin.manifest.id, path: "ping"))
                    harness.capabilities.simulateLauncherQuery(LauncherQueryEvent(queryID: "q-1", query: "hello"))
                    harness.capabilities.simulateMCPInvocation(
                        MCPToolInvocationEvent(invocationID: "inv-1", toolName: "\(toolName)")
                    )
                    try await Task.sleep(for: .milliseconds(40))

                    #expect(plugin.runCount == 1)
                    #expect(plugin.lastRoutePath == "ping")
                    #expect(harness.capabilities.submittedLauncherResults.first?.queryID == "q-1")
                    #expect(harness.capabilities.submittedMCPResults.first?.invocationID == "inv-1")

                    await harness.tearDown()

                }
            """

        case .settings:
            templateTests = """
                @Test("Publishes settings form and persists @MacHooSetting values across restart")
                @MainActor
                func testSettingsPersistence() async throws {

                    let harness = PluginTestHarness()
                    let v1      = \(typeName)()
                    try await harness.load(v1)

                    let surface = try #require(harness.capabilities.publishedSurfaces.first { $0.kind == .settingsForm })
                    try surface.validate()
                    #expect(v1.backupSchema.allKeys == Set(["enabled", "refreshInterval", "accentHex"]))

                    try await harness.send(actionID: "settings.toggle", to: v1.manifest.id, parameters: ["value": "false"])
                    try await harness.send(actionID: "settings.interval", to: v1.manifest.id, parameters: ["value": "90"])
                    try await harness.send(actionID: "settings.accent", to: v1.manifest.id, parameters: ["value": "#34C759"])
                    #expect(v1.isEnabled == false && v1.refreshInterval == 90 && v1.accentHex == "#34C759")

                    let v2 = \(typeName)()
                    _ = try await harness.hotSwap(pluginID: v1.manifest.id, with: v2)
                    #expect(v2.isEnabled == false && v2.refreshInterval == 90 && v2.accentHex == "#34C759")

                    await harness.tearDown()

                }
            """

        }

        return """
        import Foundation
        import Testing
        import MacHooSDK
        import MacHooSDKTesting
        import \(identity.libraryTarget)

        @Suite(\(suiteLit))
        struct \(identity.swiftPrefix)PluginTests {

            @Test("Validates manifest metadata")
            @MainActor
            func testManifestValidates() throws {

                let plugin = \(typeName)()
                try plugin.manifest.validate()
                #expect(plugin.manifest.id == \(idLit))

            }

        \(templateTests)

        }
        """

    }

    // MARK: - Docs & Support File Renderers

    private static func renderReadme(
        identity: MacHooProjectIdentity,
        descriptor: MacHooProjectDescriptor,
        template: MacHooProjectTemplate
    ) -> String {

        """
        # \(identity.displayName)

        Standalone `MacHooSDK` extension generated from the `\(template.rawValue)` template.

        - **Plugin ID:** `\(descriptor.manifest.id)`
        - **Executable:** `\(descriptor.package.executableProduct)`
        - **Bundle:** `\(descriptor.bundle.outputDirectory)/\(descriptor.bundle.bundleName)`

        ## Quick Commands

        ```bash
        # Build and test
        machoo build
        machoo test

        # Interactive isolated simulator preview / inspector
        machoo preview
        machoo inspect
        machoo simulate

        # Live hot-reload against a running host socket
        machoo dev

        # Package and validate .machooext bundle
        machoo pack
        machoo validate
        ```

        ## Local SDK Development

        Set `MACHOO_LOCAL_SDK=/path/to/MacHooSDK` to build against a local `MacHooSDK` checkout.
        When `MACHOO_LOCAL_SDK` is unset, `Package.swift` resolves the public `MacHooSDK` package at the pinned revision.
        """

    }

    private static func renderMITLicense(author: String) -> String {

        """
        MIT License

        Copyright (c) \(Calendar(identifier: .gregorian).component(.year, from: Date())) \(author)

        Permission is hereby granted, free of charge, to any person obtaining a copy
        of this software and associated documentation files (the "Software"), to deal
        in the Software without restriction, including without limitation the rights
        to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
        copies of the Software, and to permit persons to whom the Software is
        furnished to do so, subject to the following conditions:

        The above copyright notice and this permission notice shall be included in all
        copies or substantial portions of the Software.

        THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
        IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
        FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
        AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
        LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
        OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
        SOFTWARE.
        """

    }

    private static func renderGitignore() -> String {

        """
        .build/
        .swiftpm/
        dist/
        *.machooext/
        .DS_Store
        """

    }

}
