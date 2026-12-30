import Foundation

/// Lightweight source fingerprint watcher for `machoo-dev dev` live hot-reload sessions.
struct SourceDirectoryWatcher: Sendable {

    let rootURL: URL
    let ignoredDirectories: Set<String> = [".build", ".git", ".swiftpm", "DerivedData"]

    func fingerprint() -> [String: Date] {

        var snapshot: [String: Date] = [:]
        let manager = FileManager.default
        guard let enumerator = manager.enumerator(
            at: rootURL,
            includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {

            return snapshot

        }

        while let item = enumerator.nextObject() as? URL {

            if let values = try? item.resourceValues(forKeys: [.isDirectoryKey, .contentModificationDateKey]) {

                if values.isDirectory == true {

                    if ignoredDirectories.contains(item.lastPathComponent) {

                        enumerator.skipDescendants()

                    }
                    continue

                }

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
