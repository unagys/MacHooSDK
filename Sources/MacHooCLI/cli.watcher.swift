import CoreServices
import Foundation

/// One coalescing wakeup for file changes, subprocess exits and shutdown. Idle sessions do no timed work.
final class ReloadWake: @unchecked Sendable {

    private let condition = NSCondition()
    private var pending = false
    private var shutdown = false

    var stopped: Bool {

        condition.lock()
        defer { condition.unlock() }
        return shutdown

    }

    func signal(stop: Bool = false) {

        condition.lock()
        shutdown = shutdown || stop
        pending = true
        condition.broadcast()
        condition.unlock()

    }

    func wait(fallback: Bool) {

        condition.lock()
        defer { condition.unlock() }
        while !pending && !shutdown {

            if fallback {

                _ = condition.wait(until: Date().addingTimeInterval(2))
                break

            }
            condition.wait()

        }
        pending = false

    }

}

/// Watch directories, including the parent of a watched file, so atomic replacements cannot orphan a watch.
final class SourceDirectoryWatcher {

    struct Stamp: Equatable {

        let modified: Date?
        let identity: UInt64
        let size: Int

    }

    private let paths: [URL]
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "dev.machoo.source-events", qos: .utility)
    var fallback: Bool { stream == nil }

    init(paths: [URL], wake: ReloadWake) {

        self.paths = Array(Set(paths.map { $0.standardizedFileURL.resolvingSymlinksInPath() }))
        let directories = Set(self.paths.map {

            (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                ? $0.path : $0.deletingLastPathComponent().path

        })
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(wake).toOpaque(),
            retain: { pointer in

                guard let pointer else { return nil }
                return UnsafeRawPointer(Unmanaged<ReloadWake>.fromOpaque(pointer).retain().toOpaque())

            },
            release: { pointer in

                if let pointer { Unmanaged<ReloadWake>.fromOpaque(pointer).release() }

            }, copyDescription: nil
        )
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagWatchRoot)
        guard let handle = FSEventStreamCreate(nil, { _, context, count, raw, flags, _ in

            guard let context else { return }
            let entries = raw.assumingMemoryBound(to: UnsafePointer<CChar>.self)
            for index in 0..<count {

                let path = String(cString: entries[index])
                if flags[index] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0
                    || (!path.contains("/.build/") && !path.contains("/.git/") && !path.contains("/.swiftpm/")) {

                    Unmanaged<ReloadWake>.fromOpaque(context).takeUnretainedValue().signal()
                    return

                }

            }

        }, &context, Array(directories) as CFArray, FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags)
        else { return }
        FSEventStreamSetDispatchQueue(handle, queue)
        if FSEventStreamStart(handle) {

            stream = handle

        } else {

            FSEventStreamInvalidate(handle)
            FSEventStreamRelease(handle)

        }

    }

    deinit {

        if let stream {

            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)

        }

    }

    func fingerprint() -> [String: Stamp] {

        var result: [String: Stamp] = [:]
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .contentModificationDateKey, .fileSizeKey, .fileResourceIdentifierKey]
        func record(_ item: URL) {

            guard let values = try? item.resourceValues(forKeys: keys), values.isDirectory != true else { return }
            let identity = (values.fileResourceIdentifier as? NSObject)?.hash ?? 0
            result[item.path] = Stamp(
                modified: values.contentModificationDate, identity: UInt64(bitPattern: Int64(identity)),
                size: values.fileSize ?? 0
            )

        }
        for root in paths {

            // Drop cached URL metadata between generations, especially for Package.swift and atomic saves.
            let url = URL(fileURLWithPath: root.path)
            guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else {

                record(url)
                continue

            }
            guard let entries = FileManager.default.enumerator(
                at: url, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]
            ) else { continue }
            while let item = entries.nextObject() as? URL {

                if item.lastPathComponent == "DerivedData" { entries.skipDescendants(); continue }
                if ["swift", "json", "xcstrings", "strings", "plist", "png", "jpg", "pdf", "resolved", "metal"]
                    .contains(item.pathExtension.lowercased()) { record(item) }

            }

        }
        return result

    }

}
