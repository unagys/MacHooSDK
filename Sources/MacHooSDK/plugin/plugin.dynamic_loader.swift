import Darwin
import Foundation

/// C-ABI factory signature exported by in-process development dynamic bundles compiled with versioned
/// module names (`-module-name <Feature>_r<N>`).
///
/// The exported symbol (`machoo_create_plugin`) returns a retained `Unmanaged<AnyObject>` wrapping
/// a `MacHooDynamicPluginBox` so the host can hot-swap entire SwiftUI views and `@Observable` types
/// inside a local dev process without restarting the host app.
public typealias MacHooDynamicPluginFactory = @convention(c) () -> UnsafeMutableRawPointer?

/// Type-erased main-actor box returned across the `@_cdecl("machoo_create_plugin")` boundary.
@MainActor
public final class MacHooDynamicPluginBox: NSObject {

    public let plugin: any MacHooPlugin

    public init(plugin: any MacHooPlugin) {

        self.plugin = plugin

    }

}

/// Loads a locally signed development `.dylib` / `.bundle` exposing `machoo_create_plugin`
/// and hot-swaps it live into a `MacHooRegistry`.
///
/// Note: Intended strictly for same-team local development builds. Production third-party plugins
/// should use out-of-process `.machooext` bundles over `MacHooIPCServer` for notarization,
/// ABI stability, and crash/memory isolation.
@MainActor
public enum MacHooDynamicBundleLoader {

    public static let defaultSymbolName = "machoo_create_plugin"

    public static func loadPlugin(
        from bundleURL: URL,
        symbolName: String = defaultSymbolName
    ) throws -> any MacHooPlugin {

        var info = stat()
        guard lstat(bundleURL.path, &info) == 0,
              (info.st_mode & S_IFMT) == S_IFREG,
              info.st_uid == geteuid()
        else {

            throw MacHooError.ipcTransportFailed(
                reason: "Refusing missing, symlinked, or non-user-owned dynamic library at \(bundleURL.path)."
            )

        }

        guard let handle = dlopen(bundleURL.path, RTLD_NOW | RTLD_LOCAL) else {

            let reason = dlerror().map { String(cString: $0) } ?? "unknown dlopen failure"
            throw MacHooError.ipcTransportFailed(reason: "dlopen failed: \(reason)")

        }

        guard let rawSymbol = dlsym(handle, symbolName) else {

            let reason = dlerror().map { String(cString: $0) } ?? "missing symbol \(symbolName)"
            throw MacHooError.ipcTransportFailed(reason: "dlsym(\(symbolName)) failed: \(reason)")

        }

        let factory = unsafeBitCast(rawSymbol, to: MacHooDynamicPluginFactory.self)
        guard let rawPointer = factory() else {

            throw MacHooError.ipcTransportFailed(reason: "\(symbolName) returned nil.")

        }

        let object = Unmanaged<AnyObject>.fromOpaque(rawPointer).takeRetainedValue()
        guard let box = object as? MacHooDynamicPluginBox else {

            throw MacHooError.ipcTransportFailed(reason: "\(symbolName) did not return MacHooDynamicPluginBox.")

        }

        return box.plugin

    }

    /// Loads the replacement dynamic library and performs an in-place stateful hot-swap inside `registry`.
    @discardableResult
    public static func hotSwap(
        pluginID: String,
        bundleURL: URL,
        in registry: MacHooRegistry
    ) async throws -> PluginHotSwapResult {

        let replacement = try loadPlugin(from: bundleURL)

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
