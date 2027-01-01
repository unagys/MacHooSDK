# Persisted Extension Storage (`FilePluginStorage`)

`FilePluginStorage` provides bounded, atomic, crash-safe per-extension persistence conforming to `PluginStorage` on macOS 14+ (Swift 6.0+). Each plugin owns an already isolated directory containing its persisted store and cross-process advisory lock file, keeping extensions isolated from each other and from global `UserDefaults`.

## On-Disk Layout

Inside the isolated directory passed to `FilePluginStorage(pluginID:directory:limits:)`:

```text
<isolated-plugin-directory>/   # Created with 0700 if absent; symlinks rejected
├── storage.json               # Committed, SHA-256-checksummed store (0600)
├── .storage.lock              # Cross-process BSD flock(2) lock file (0600)
└── .storage.json.<UUID>.tmp   # Ephemeral staging file (0600); swept on commit
```

## Initialization & Namespace Isolation

```swift
let storage = try FilePluginStorage(
    pluginID: "com.example.timer",
    directory: isolatedPluginDataDirectory
)
```

`init(pluginID:directory:limits:)` enforces:

- **Strict namespace validation:** `pluginID` must pass `PluginManifest.validatePluginID(_:)` (lowercase ASCII reverse-DNS segments, 1–128 characters, no path separators, no combining scalars).
- **Isolated directory validation:** `directory` must be an absolute `file://` URL without `..` traversal components, must not be `/`, and must not be a symlink or non-directory node. The directory path is canonicalized via `F_GETPATH` so path aliases (such as `/var` vs `/private/var`) share one in-process lock key.
- **Namespace ownership binding:** If `storage.json` already exists in `directory` and belongs to a different `pluginID`, initialization throws `FilePluginStorageError.namespaceMismatch`. Every subsequent locked read and write re-verifies ownership.

## Legacy `PluginStorage` Compatibility

`FilePluginStorage` conforms to `PluginStorage` without changing the existing protocol or encoding:

- Typed values encoded via `PluginStorage.set(_:forKey:)` and `FilePluginStorageTransaction.set(_:forKey:)` use standard Foundation `JSONEncoder` / `JSONDecoder`.
- Raw bytes written via `setData(_:forKey:)` (including arbitrary binary payloads and empty `Data()`) are stored losslessly as Base64 inside the checksummed envelope.
- Blank keys throw `MacHooError.invalidStorageKey(_:)` to match `InMemoryPluginStorage` and `UserDefaultsPluginStorage`.
- **No silent destructive resets:** Non-throwing `PluginStorage` methods (`data(forKey:)`, `allKeys()`, `removeValue(forKey:)`, `removeAll()`) fail closed (`nil` / `[]` / no-op) if the store on disk is corrupted, truncated, oversized, or unsupported—leaving on-disk bytes completely untouched. Call throwing APIs (`readData(forKey:)`, `readValue(forKey:as:)`, `readAllKeys()`, `removeValueThrowing(forKey:)`, `removeAllThrowing()`, `verifyIntegrity()`) when explicit error reporting is needed.

## Transactions & Cross-Process Concurrency

```swift
let nextCount: Int = try storage.transaction { tx in
    let current = try tx.value(forKey: "runs", default: 0)
    try tx.set(current + 1, forKey: "runs")
    return current + 1
}

let snapshot = try storage.readTransaction { snap in
    try snap.value(forKey: "runs", default: 0)
}
```

- A directory mutex and a BSD `flock(2)` lock serialize cooperating writers. Use the supplied transaction or snapshot for every access within a callback. Nested calls to a file store on the same thread fail with `lockFailed`. Avoid synchronous dispatch to other threads from a transaction. The transaction must finish before another writer can proceed.
- **Atomic commit & rollback:** Mutations stage in memory inside `FilePluginStorageTransaction`. If the closure throws any error (including `CancellationError`), violates a size/count bound, or hits an I/O failure during commit, staged changes are discarded and the previous committed `storage.json` remains intact.
- **Crash safety:** Commits write to a unique sibling `.tmp` file opened with `O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC` at `0600`, flush with `F_FULLFSYNC` (falling back to `fsync`), verify the target is not a symlink, replace `storage.json` via atomic `rename(2)`, and `fsync` the parent directory. No-op transactions skip disk writes and keep `revision` unchanged.

## Bounded Reads & Writes (`FilePluginStorageLimits`)

| Limit | Default | Enforced |
| --- | --- | --- |
| `maxKeyBytes` | 256 B | Before read and write |
| `maxValueBytes` | 256 KiB | Before write and on load |
| `maxKeyCount` | 1,024 keys | Before write and on load |
| `maxTotalPayloadBytes` | 2 MiB | Before write and on load |
| `maxFileBytes` | 4 MiB | On open `fd` via `fstat` before reading into RAM, and on encoded JSON before writing |

Keys containing ASCII control characters (`< 0x20` or `0x7F`) are rejected before I/O.

## Integrity & Corruption Protection

Each committed `storage.json` carries a `formatVersion`, `pluginID`, `schemaVersion`, monotonic `revision`, Base64 entries, and a canonical length-prefixed SHA-256 `checksumSHA256` covering all metadata and entries sorted by UTF-8 key order.

- Truncated (`0`-byte) files, malformed JSON, invalid Base64, tampered metadata/values, and unknown future `formatVersion` values throw `FilePluginStorageError` (`corruptedStore` or `unsupportedFormatVersion`) and are never silently overwritten.
- `storage.json`, `.storage.lock`, and staging temp files are opened with `O_NOFOLLOW` and verified with `fstat` (`S_IFREG`) to reject symlinks, FIFOs, and directories.

## Idempotent Versioned Migrations

```swift
let report = try storage.migrate(using: [
    PluginStorageMigration(targetVersion: 1, summary: "Rename legacy key") { tx in
        if let legacy = try tx.value(forKey: "old_key", as: String.self) {
            try tx.set(legacy, forKey: "new_key")
            try tx.removeValue(forKey: "old_key")
        }
    },
    PluginStorageMigration(targetVersion: 2, summary: "Normalize threshold") { tx in
        let threshold = try tx.value(forKey: "threshold", default: 20)
        try tx.set(max(5, min(50, threshold)), forKey: "threshold")
    }
])
```

- Target versions must be positive (`>= 1`), unique, and strictly ascending.
- Pending steps (`targetVersion > committedSchemaVersion`) execute inside a single serialized atomic batch. Any error or interruption rolls back every step in that batch so the committed `schemaVersion` and data remain at the last committed version.
- Re-running `migrate(using:)` once committed is a no-op (`report.appliedVersions == []`, no disk write).
- If the on-disk `schemaVersion` is newer than the highest version in `migrations`, `migrate(using:)` throws `FilePluginStorageError.unsupportedSchemaVersion` instead of downgrading.
- Clearing values via `removeAll()` / `removeAllThrowing()` preserves `schemaVersion`.

## Schema-Filtered Backup & Restore

```swift
let backup = try storage.exportBackup(
    schema: plugin.backupSchema,
    disabledKeys: ["experimental_flag"]
)

let report = try targetStorage.restoreBackup(
    backup,
    schema: plugin.backupSchema,
    disabledKeys: ["experimental_flag"],
    mode: .replaceSchemaKeys
)
```

- **Schema allow-list:** Only keys declared in `PluginBackupSchema` (and not listed in `disabledKeys`) are exported or restored. Values are validated against their declared category (`boolKeys`, `intKeys`, `doubleKeys`, `stringKeys`, `stringListKeys`, `blobKeys`).
- **Disabled & local keys preserved:** Keys omitted from `schema` (machine-local caches, tokens, ephemeral state) and keys in `disabledKeys` are excluded from export, skipped on restore (`report.skippedKeys`), and preserved untouched in storage even under `.replaceSchemaKeys`.
- **Integrity & namespace checks:** `PluginStorageBackup` carries its own canonical SHA-256 digest verified by `verifyIntegrity()` and rejects cross-namespace restores (`namespaceMismatch`).

Restore requires the same schema version on both sides, including for a replacement. To import older data,
restore into a disposable store at its original schema, run the extension's migrations there, validate the
result and export the upgraded snapshot before applying it to the active store. A plan with no steps supports
schema zero only. Reopen a storage handle whenever its directory moves.

## Verify settings across process restarts

From a checkout containing [SettingsRestart](../Tests/SettingsRestart/Sources/SettingsRestart/probe.swift),
run this standalone test on macOS as a regular user.

```sh
swift run --package-path Tests/SettingsRestart SettingsRestart
```

The package uses the SDK in this checkout. It is separate from the root test suite.
Each stage opens the same disposable store in a new process. The test migrates legacy values,
rejects invalid edits, persists a valid edit and restores selected keys while retaining a local value
and an excluded setting. It then checks that an aborted migration, a write to a read-only directory
and a different plugin ID leave the committed bytes unchanged. Each failure is followed by a fresh read.

Look for `SettingsRestart passed` and exit status zero. The test does not open an installed extension's
store or require a running host. It exercises the public storage and form APIs in this checkout.
Check that your project's selected SDK revision contains these APIs before using them.

## Limitations

- **Synchronous transactions:** `transaction(_:)` takes a synchronous closure so kernel `flock(2)` locks are never held across async suspension points.
- **Advisory locking:** `flock(2)` serializes cooperating `FilePluginStorage` instances and processes using `.storage.lock`; uncoordinated external processes editing `storage.json` directly are detected via SHA-256 verification and `fstat` bounds rather than prevented by mandatory OS locks.
- **Whole-store rewrite per commit:** Designed for bounded extension settings and structured state (default `<= 4 MiB`), not high-throughput multi-gigabyte databases or streaming logs.
- **Explicit corruption recovery:** Because silent destructive resets are prohibited, recovering from a confirmed corrupted `storage.json` requires explicit caller or operator intervention (for example, quarantining or removing the damaged file after inspecting `verifyIntegrity()`).
