import Darwin
import Foundation

// MARK: - Dynamic Plugin Resource Bundle Resolver

/// Resolves SwiftPM resource bundles safely for dynamically loaded (`dlopen`) plugin binaries.
///
/// SwiftPM's synthesized `Bundle.module` accessor searches `Bundle.main` and build-time absolute
/// paths and calls `fatalError` when a dynamically loaded plugin sits inside a host app's
/// `Contents/PlugIns/.../Contents/MacOS/` folder with a sibling versioned `.bundle`. Calling
/// `MacHooResourceBundle.resolve(dsoHandle: #dsohandle, bundleName: ...)` locates the exact
/// sibling resource bundle (including versioned `_r<N>` hot-reload bundles) while rejecting
/// symlinked directories and never crashing on missing resources.
public enum MacHooResourceBundle {

    // MARK: - Public API

    /// Resolves a resource bundle adjacent to the Mach-O image identified by `dsoHandle`.
    ///
    /// Pass Swift's `#dsohandle` pointer from the calling plugin module.
    ///
    /// - Parameters:
    ///   - dsoHandle: Pointer to the calling module's Mach-O header (`#dsohandle`).
    ///   - bundleName: Unversioned resource bundle base name without `.bundle` suffix
    ///     (for example `"MyPackage_MyPlugin"`).
    ///   - fallback: Optional fallback closure invoked only when no sibling or nested bundle exists
    ///     next to the calling Mach-O image (for example in host unit-test bundles).
    /// - Returns: The resolved `Bundle`, or `nil` if no valid non-symlink bundle exists.
    public static func resolve(
        dsoHandle: UnsafeRawPointer,
        bundleName: String,
        fallback: (() -> Bundle?)? = nil
    ) -> Bundle? {

        guard sanitizedBundleName(bundleName) != nil else {

            return nil

        }

        var info = Dl_info()
        if dladdr(dsoHandle, &info) != 0, let rawPath = info.dli_fname {

            let imageURL = URL(fileURLWithPath: String(cString: rawPath)).standardizedFileURL
            if let resolved = resolve(imageURL: imageURL, bundleName: bundleName, fallback: nil) {

                return resolved

            }

        }

        return fallback?()

    }

    // MARK: - Internal Resolution (Directly Testable)

    static func resolve(
        imageURL: URL,
        bundleName: String,
        fallback: (() -> Bundle?)? = nil
    ) -> Bundle? {

        guard let cleanName = sanitizedBundleName(bundleName) else {

            return nil

        }

        let imageDir      = imageURL.deletingLastPathComponent()
        let contentsDir   = imageDir.lastPathComponent == "MacOS" ? imageDir.deletingLastPathComponent() : nil
        let resourcesDir  = contentsDir?.appendingPathComponent("Resources", isDirectory: true)
        let imageRevision = parseRevisionSuffix(from: imageURL.deletingPathExtension().lastPathComponent)

        var searchDirs: [URL] = []
        if isRegularDirectory(at: imageDir) {

            searchDirs.append(imageDir)

        }
        // Only search Contents/Resources when it is a real, non-symlink directory directly inside Contents.
        if let resourcesDir, isRegularDirectory(at: resourcesDir) {

            searchDirs.append(resourcesDir)

        }

        for dir in searchDirs {

            // 1. If the Mach-O image itself carries a version suffix (_r<N>), prefer the matching sibling first.
            if let rev = imageRevision {

                let matching = dir.appendingPathComponent("\(cleanName)_r\(rev).bundle", isDirectory: true)
                if let bundle = validatedBundle(at: matching) {

                    return bundle

                }

            }

            // 2. Exact unversioned `<bundleName>.bundle` sibling.
            let exact = dir.appendingPathComponent("\(cleanName).bundle", isDirectory: true)
            if let bundle = validatedBundle(at: exact) {

                return bundle

            }

            // 3. Versioned `<bundleName>_r<N>.bundle` sibling (exact prefix match + highest valid positive revision).
            let expectedPrefix = "\(cleanName)_r"
            if let entries = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {

                var bestRevision: UInt64 = 0
                var bestURL: URL?

                for name in entries {

                    guard name.hasPrefix(expectedPrefix), name.hasSuffix(".bundle") else { continue }
                    let stem    = String(name.dropLast(".bundle".count))
                    let revPart = stem.dropFirst(expectedPrefix.count)
                    guard let rev = UInt64(revPart), rev > 0, revPart == "\(rev)", rev > bestRevision else {

                        continue

                    }

                    let candidate = dir.appendingPathComponent(name, isDirectory: true)
                    if isRegularDirectory(at: candidate) {

                        bestRevision = rev
                        bestURL      = candidate

                    }

                }

                if let bestURL, let bundle = validatedBundle(at: bestURL) {

                    return bundle

                }

            }

        }

        return fallback?()

    }

    // MARK: - Helpers

    private static func sanitizedBundleName(_ raw: String) -> String? {

        let cleanName = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty,
              !cleanName.contains("/"),
              !cleanName.contains("\\"),
              !cleanName.contains(".."),
              !cleanName.contains("\0")
        else {

            return nil

        }
        return cleanName

    }

    private static func parseRevisionSuffix(from stem: String) -> UInt64? {

        guard let underscore = stem.lastIndex(of: "_") else { return nil }
        let lastSegment = stem[stem.index(after: underscore)...]
        guard lastSegment.first == "r",
              let value = UInt64(lastSegment.dropFirst()),
              value > 0,
              lastSegment == "r\(value)"
        else {

            return nil

        }

        return value

    }

    private static func isRegularDirectory(at url: URL) -> Bool {

        var st = stat()
        guard lstat(url.path, &st) == 0, (st.st_mode & S_IFMT) == S_IFDIR else {

            return false

        }

        let parentCanonical = url.deletingLastPathComponent().resolvingSymlinksInPath().path
        let expectedPath    = URL(fileURLWithPath: parentCanonical)
            .appendingPathComponent(url.lastPathComponent)
            .standardizedFileURL.path
        let resolvedPath    = url.resolvingSymlinksInPath().standardizedFileURL.path

        return resolvedPath == expectedPath

    }

    private static func validatedBundle(at url: URL) -> Bundle? {

        guard isRegularDirectory(at: url) else { return nil }
        return Bundle(url: url)

    }

}
