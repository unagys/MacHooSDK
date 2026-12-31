import Darwin
import Foundation

// MARK: - Dynamic Plugin C-ABI Contract

/// Defines the C-ABI factory signature exported by in-process development dynamic bundles.
///
/// Bundles compiled with versioned module names (`-module-name <Feature>_r<N>`) export
/// `machoo_create_plugin`, returning a retained `Unmanaged<AnyObject>` pointer wrapping a
/// `MacHooDynamicPluginBox` so the host can hot-swap SwiftUI views and `@Observable` types
/// inside a local development process without restarting.
public typealias MacHooDynamicPluginFactory = @convention(c) () -> UnsafeMutableRawPointer?

/// Boxes a `MacHooPlugin` existential as an Objective-C-compatible reference object for C-ABI transport.
///
/// Exported `@_cdecl("machoo_create_plugin")` entry points wrap their plugin instance in this box
/// before converting it with `Unmanaged.passRetained(_:).toOpaque()`.
@MainActor
public final class MacHooDynamicPluginBox: NSObject {

    // SAFETY: Swift protocol existentials (`any MacHooPlugin`) are multi-word witness-table containers
    // that cannot traverse `@convention(c)` as a single raw pointer; subclassing NSObject gives us a
    // single retained pointer compatible with `Unmanaged<AnyObject>.fromOpaque(_:)`.

    // MARK: - Properties

    /// Holds the boxed plugin instance returned across the dynamic loader boundary.
    public let plugin: any MacHooPlugin

    // MARK: - Initialization

    /// Creates a C-ABI transport box around a plugin instance.
    ///
    /// - Parameter plugin: The plugin instance to expose across the dynamic boundary.
    public init(plugin: any MacHooPlugin) {

        self.plugin = plugin

    }

}

// MARK: - Dynamic Bundle Loader

/// Loads a locally signed development `.dylib` or `.bundle` exposing `machoo_create_plugin` and hot-swaps it into a `MacHooRegistry`.
///
/// Intended strictly for same-team local development builds. Production third-party plugins should
/// ship as out-of-process `.machooext` bundles over `MacHooIPCServer` for notarization, ABI stability,
/// and crash or memory isolation.
@MainActor
public enum MacHooDynamicBundleLoader {

    // MARK: - Constants

    /// Defines the default C symbol name resolved via `dlsym` when loading a development bundle.
    public static let defaultSymbolName = "machoo_create_plugin"

    // MARK: - Loading

    /// Opens a user-owned local dynamic library and instantiates its exported `MacHooPlugin`.
    ///
    /// - Parameters:
    ///   - bundleURL: File URL of the compiled `.dylib` or bundle binary to load.
    ///   - symbolName: Exported C factory symbol name; defaults to `defaultSymbolName`.
    /// - Returns: The newly instantiated `MacHooPlugin` returned by the factory.
    /// - Throws: `MacHooError.ipcTransportFailed` if ownership checks, `dlopen`, `dlsym`, or unboxing fail.
    public static func loadPlugin(
        from bundleURL: URL,
        symbolName: String = defaultSymbolName
    ) throws -> any MacHooPlugin {

        // SAFETY: Reject symlinks and binaries not owned by geteuid() before touching dyld so a
        // local hot-reload watcher can never be tricked into dlopen-ing a rogue /tmp binary.
        var info = stat()
        guard lstat(bundleURL.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == geteuid()
        else {

            throw MacHooError.ipcTransportFailed(
                reason: "Refusing missing, symlinked, or non-user-owned dynamic library at \(bundleURL.path)."
            )

        }

        // HERE BE DRAGONS: RTLD_LOCAL prevents symbol collisions between versioned hot-reload
        // revisions (_r1, _r2, ...) in dyld's flat namespace, and RTLD_NOW forces unresolved
        // symbols to blow up here instead of crashing lazily mid-frame. We intentionally never
        // dlclose() — macOS dyld permanently pins Swift/ObjC images once metadata is registered,
        // and attempting to unload live Swift protocol conformances ends in SIGSEGV.
        guard let handle = dlopen(bundleURL.path, RTLD_NOW | RTLD_LOCAL) else {

            let reason = dlerror().map { String(cString: $0) } ?? "unknown dlopen failure"
            throw MacHooError.ipcTransportFailed(reason: "dlopen failed: \(reason)")

        }

        guard let rawSymbol = dlsym(handle, symbolName) else {

            let reason = dlerror().map { String(cString: $0) } ?? "missing symbol \(symbolName)"
            throw MacHooError.ipcTransportFailed(reason: "dlsym(\(symbolName)) failed: \(reason)")

        }

        // SAFETY: dlsym returns an untyped pointer to executable code; unsafeBitCast to the
        // exact @convention(c) signature is load-bearing. ABI mismatch here corrupts registers.
        let factory = unsafeBitCast(rawSymbol, to: MacHooDynamicPluginFactory.self)
        guard let rawPointer = factory() else {

            throw MacHooError.ipcTransportFailed(reason: "\(symbolName) returned nil.")

        }

        // SAFETY: Balances Unmanaged.passRetained(box).toOpaque() on the plugin side. If a plugin
        // accidentally returns passUnretained(), takeRetainedValue() will over-release on exit.
        let object = Unmanaged<AnyObject>.fromOpaque(rawPointer).takeRetainedValue()
        guard let box = object as? MacHooDynamicPluginBox else {

            throw MacHooError.ipcTransportFailed(reason: "\(symbolName) did not return MacHooDynamicPluginBox.")

        }

        return box.plugin

    }

    // MARK: - Hot Swapping

    /// Loads a replacement dynamic library and performs an in-place stateful hot-swap inside `registry`.
    ///
    /// If `pluginID` is not yet registered, this method registers and enables the loaded plugin
    /// cleanly instead of failing.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the plugin to replace or register.
    ///   - bundleURL: File URL of the replacement dynamic library.
    ///   - registry: Host registry managing the plugin's lifecycle and state handoff.
    /// - Returns: A `PluginHotSwapResult` summarizing the reload generation and restored state.
    /// - Throws: `MacHooError` or plugin activation errors if loading, registration, or swapping fails.
    @discardableResult
    public static func hotSwap(
        pluginID: String,
        bundleURL: URL,
        in registry: MacHooRegistry
    ) async throws -> PluginHotSwapResult {

        let replacement = try loadPlugin(from: bundleURL)

        // First-load fallback lets dev file-watchers call hotSwap() unconditionally on iteration 0
        // and iteration 47 without maintaining parallel bootstrap code paths.
        if registry.plugin(id: pluginID) == nil {

            try registry.register(replacement)
            try await registry.enable(pluginID: replacement.manifest.id)
            return PluginHotSwapResult(
                pluginID: replacement.manifest.id,
                generation: registry.reloadGeneration,
                restoredState: false,
                activeActivityCount: registry.activities(for: replacement.manifest.id).count
            )

        }

        return try await registry.hotSwap(pluginID: pluginID, with: replacement)

    }

}
