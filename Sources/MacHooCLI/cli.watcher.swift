import Foundation

/// Captures modification-timestamp snapshots of tracked source files for `machoo-dev dev` sessions.
struct SourceDirectoryWatcher: Sendable {

    // MARK: - Properties

    /// Root directory traversed when computing a source fingerprint.
    let rootURL: URL

    /// Directory basenames pruned from traversal so build caches never trigger rebuilds.
    let ignoredDirectories: Set<String> = [".build", ".git", ".swiftpm", "DerivedData"]

    // MARK: - Fingerprinting

    /// Returns a map of tracked source file paths to their last content modification dates.
    ///
    /// Tracks `.swift`, `.json`, and `.xcstrings` files under `rootURL` while skipping hidden entries
    /// and directories listed in `ignoredDirectories`.
    ///
    /// - Returns: A dictionary keyed by absolute file path whose values are file modification timestamps.
    func fingerprint() -> [String: Date] {

        var snapshot: [String: Date] = [:]
        let manager = FileManager.default
        // Prefetching `isDirectoryKey` and `contentModificationDateKey` lets Foundation pull both
        // out of `getattrlistbulk` instead of issuing an extra `stat()` syscall per source file.
        guard let enumerator = manager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {

            return snapshot

        }

        while let item = enumerator.nextObject() as? URL {

            // Silently drop transient ENOENT failures when an editor or `swift build` unlinks a
            // scratch file between directory enumeration and metadata lookup.
            if let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey]) {

                if values.isDirectory == true {

                    // `.skipsHiddenFiles` already filters dot-dirs, so `skipDescendants()` here
                    // mainly stops us from statting tens of thousands of `DerivedData` objects
                    // (and keeps dot-dir pruning intact if `.skipsHiddenFiles` is ever dropped).
                    if ignoredDirectories.contains(item.lastPathComponent) {

                        enumerator.skipDescendants()

                    }
                    continue

                }

                // Tracks `mtime` rather than hashing file contents to keep 450 ms polls cheap;
                // APFS nanosecond mtimes catch normal saves, though in-place writes preserving
                // timestamps won't trigger a rebuild.
                let ext = item.pathExtension.lowercased()
                if ext == "swift" || ext == "json" || ext == "xcstrings",
                   let modified = values.contentModificationDate
                {

                    snapshot[item.path] = modified

                }

            }

        }

        return snapshot

    }

}
