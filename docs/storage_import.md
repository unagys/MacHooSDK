# Environment Storage Opening & Legacy Import (`FilePluginStorage`)

`MacHooSDK` provides an opt-in API for opening an extension's isolated `FilePluginStorage` at the supervisor-supplied `MACHOO_DATA_DIR` (`MacHooSDK.dataDirectoryEnvironmentKey`) and running a plugin-ID-bound, allowlisted, insert-only migration from legacy scoped storage (`UserDefaultsPluginStorage` or another injected `PluginStorage`).

The default storage backend on `MacHooOutOfProcessRunner` remains `UserDefaultsPluginStorage(pluginID:)` for backward compatibility. Callers adopt `FilePluginStorage` explicitly by passing the resolved handle into `MacHooOutOfProcessRunner(plugin:socketURL:storage:)`.

## Runner Initialization Example

```swift
import MacHooSDK

let plan = PluginStorageLegacyImportPlan(
    schema: plugin.backupSchema,
    importVersion: 1
)

let resolved = try FilePluginStorage.openEnvironmentStorage(
    pluginID: plugin.manifest.id,
    importPlan: plan
)

let runner = MacHooOutOfProcessRunner(
    plugin: plugin,
    socketURL: socketURL,
    storage: resolved.storage
)
```

When a plugin needs to migrate keys outside `PluginBackupSchema` (such as custom `Codable` payloads or raw binary entries), pass explicit allowlisted keys instead:

```swift
let plan = PluginStorageLegacyImportPlan(
    allowlistedKeys: ["enabled", "mode", "custom_state"],
    importVersion: 1
)
```

Callers that want strict environment resolution without a standalone fallback can use `FilePluginStorage.openFromEnvironment(pluginID:environment:limits:importPlan:)`, which returns `nil` only when `MACHOO_DATA_DIR` is absent from `environment` and throws on every invalid location or failure. Existing `FilePluginStorage` handles can invoke `importLegacyStorage(using:)` and `legacyImportReceipt()` directly.

## Missing Directory vs. Invalid Supplied Location

| `MACHOO_DATA_DIR` state | `openFromEnvironment` | `openEnvironmentStorage` |
| --- | --- | --- |
| Absent (`environment["MACHOO_DATA_DIR"] == nil`) | Returns `nil` | Applies `missingDirectoryPolicy` (`.fallbackToLegacySource`, `.fallbackToStorage`, or `.failClosed`) |
| Empty or whitespace-only (`""`, `"   "`) | Throws `FilePluginStorageError.invalidDirectory` | Fails closed (throws; never falls back) |
| Relative path, `..` traversal, `/`, leading space, or ASCII control characters | Throws `FilePluginStorageError.invalidDirectory` | Fails closed (throws; never falls back) |
| Symbolic link directory, store file, or lock file | Throws `FilePluginStorageError.symlinkNotAllowed` | Fails closed (throws; never falls back) |
| Existing regular file or unwritable parent directory | Throws `FilePluginStorageError.invalidDirectory` / `.ioFailure` | Fails closed (throws; never falls back) |
| Existing `storage.json` owned by another `pluginID` | Throws `FilePluginStorageError.namespaceMismatch` | Fails closed (throws; never falls back) |
| Corrupted, truncated, oversized, or unsupported `storage.json` | Throws `FilePluginStorageError` | Fails closed (throws; never falls back) |

Namespace, limit, allowlist, schema, and source configuration are validated before environment fallback runs so invalid caller configurations fail immediately even in standalone development.

## Security, Isolation & Insert-Only Semantics

- **Plugin-ID binding:** `pluginID` must pass `PluginManifest.validatePluginID(_:)`. An injected `PluginStorage` source with `source.pluginID != pluginID` fails closed with `FilePluginStorageError.namespaceMismatch` before reading any key.
- **No global preference enumeration:** The importer never calls `UserDefaults.dictionaryRepresentation()` or `PluginStorage.allKeys()`. For `.userDefaults(suiteName:namespacePrefix:)`, only the exact allowlisted keys prefixed with `"<namespacePrefix>.<pluginID>."` are queried. Explicit global preference domain names (`NSGlobalDomain`, `Apple Global Domain`, `.GlobalPreferences`, `kCFPreferencesAnyApplication`) and unresolvable non-nil `suiteName` values fail closed instead of falling back to `UserDefaults.standard`. Note that preferring `.userDefaults(suiteName:)` over `.storage(UserDefaultsPluginStorage(...))` also enables failing closed on non-`Data` plist values under plugin-prefixed keys, because `UserDefaultsPluginStorage.data(forKey:)` collapses non-`Data` plist values to `nil`.
- **Insert-only protection:** Inside an exclusive `FilePluginStorage.transaction(_:)`, every allowlisted key already present in the target store is preserved untouched—including falsy or disabled values (`false`, `0`, `""`, empty `Data()`).
- **Read-only on legacy storage:** The importer never modifies or deletes legacy entries. Legacy storage remains intact so rolling back to an earlier release that still uses `UserDefaultsPluginStorage` continues to see pre-migration data.

## Transactional Versioned Receipt (No Duplicate Store)

The import receipt (`PluginStorageLegacyImportReceipt`) is persisted inside the same checksummed `storage.json` under `FilePluginStorage.legacyImportReceiptKey` (`"__machoo.storage.legacy_import.receipt"`) inside the same `FilePluginStorage.transaction(_:)` that stages the imported entries.

- **Atomic with data:** Either all inserted legacy keys and the receipt commit together via one `F_FULLFSYNC` + `rename(2)` replacement, or neither commits.
- **No separate state file:** No sidecar receipt file or duplicate store is created in `MACHOO_DATA_DIR`.
- **Preserves plugin `schemaVersion`:** Legacy import records the observed `storeSchemaVersion` inside the receipt without mutating `FilePluginStorage.schemaVersion`, leaving plugin-owned `migrate(using:)` plans and `exportBackup` / `restoreBackup` schema versions unaffected.
- **Concurrency & idempotence:** Steady-state launches inspect the receipt under a shared `readTransaction` (`LOCK_SH`). If a valid receipt already satisfies `receipt.importVersion >= plan.importVersion`, the call returns `.alreadyImported` with zero disk writes and zero legacy source reads. Concurrent first-time callers double-check the receipt inside `transaction(_:)` (`LOCK_EX`), so at most one commits `.imported` and all others observe `.alreadyImported`.
- **Upgrades without resurrection:** Bumping `importVersion` (for example `1 -> 2`) to import newly allowlisted keys skips every key recorded in the prior receipt's `evaluatedKeys`. A key that was evaluated in v1 and later deleted or edited in `FilePluginStorage` is never resurrected from untouched legacy storage.
- **Rollback safety:**
  - Rolling back to a legacy `UserDefaultsPluginStorage` release leaves `storage.json` intact; re-upgrading sees the committed receipt and protects current `FilePluginStorage` entries from older legacy values.
  - Rolling back to an extension binary with a lower `importVersion` (same receipt `formatVersion`) is a read-only `.alreadyImported` no-op that leaves the newer receipt and newer entries untouched.
  - Rolling back across an incompatible receipt `formatVersion` fails closed with `FilePluginStorageError.unsupportedFormatVersion`.
  - Rolling back across an incompatible store `schemaVersion` fails closed with `FilePluginStorageError.unsupportedSchemaVersion` when `maxSupportedSchemaVersion` is set (and via `FilePluginStorage.migrate(using:)`).

## Failure Modes & Recovery

| Failure mode | Behavior | On-disk / source effect | Recovery |
| --- | --- | --- | --- |
| Invalid `MACHOO_DATA_DIR` (empty, relative, traversal, symlink, file, unwritable) | Throws `FilePluginStorageError` | Target untouched; no fallback | Fix supervisor or environment path |
| Corrupt, truncated, oversized, or future-format target `storage.json` | Throws `FilePluginStorageError` before reading source | Target bytes untouched; no silent reset | Inspect via `verifyIntegrity()` and quarantine/replace damaged file explicitly |
| Corrupt receipt, wrong `receipt.pluginID`, or future `receipt.formatVersion` | Throws `FilePluginStorageError` (`.corruptedStore`, `.namespaceMismatch`, or `.unsupportedFormatVersion`) | Target entries and receipt untouched | Upgrade binary (future format) or explicitly inspect/repair store |
| Corrupt injected `FilePluginStorage` source | Detected via source `readTransaction`; throws `FilePluginStorageError` | Target untouched; no receipt committed | Repair or quarantine legacy file store before retrying |
| Non-`Data` plist entry in legacy `UserDefaults` for an allowlisted key missing from target | Throws `FilePluginStorageError.corruptedStore` | Target untouched; no receipt committed | Clean or remove the malformed legacy key, or pre-populate the key in target |
| Typed value mismatch under `PluginBackupSchema` or error in `validateEntry` (including `CancellationError`) | Transaction rolls back all staged keys and receipt | Target bytes & revision unchanged; source untouched | Fix corrupt source value or retry after transient cancellation |
| Quota exceeded (`maxValueBytes`, `maxKeyCount`, `maxTotalPayloadBytes`, `maxFileBytes`) or read-only target directory | Transaction rolls back all staged keys and receipt; zero leaked `.tmp` files | Target bytes & revision unchanged; source untouched | Adjust `FilePluginStorageLimits`, prune oversized legacy entries, or restore directory permissions |
| Target store `schemaVersion > maxSupportedSchemaVersion` | Throws `FilePluginStorageError.unsupportedSchemaVersion` | Target untouched | Run a binary supporting that schema version |
| Self-import (`source` is `FilePluginStorage` at the same canonical directory as target) | Throws `FilePluginStorageError.invalidMigrationPlan` | Target untouched | Point `source` at a distinct legacy store |

## What Legacy Sources Can and Cannot Guarantee

### Guarantees

- **Strict key-prefix scoping (`.userDefaults`):** Only `"<namespacePrefix>.<pluginID>.<allowlistedKey>"` entries are inspected; unrelated host or sibling plugin keys are never enumerated or read.
- **Immutability of source data:** Neither `.userDefaults` nor `.storage` sources are ever written to or cleared during import.
- **Consistent snapshot reads for injected `FilePluginStorage` sources:** When the injected source is itself a `FilePluginStorage`, candidate keys are read inside one `readTransaction`, verifying source SHA-256 integrity and bounds before staging writes on the target.

### Non-Guarantees & Known Limitations

- **No cross-key atomicity or locking in `UserDefaults`:** `UserDefaults` / `cfprefsd` does not offer multi-key read snapshots or `flock(2)` coordination with legacy writers. If another process mutates the legacy `UserDefaults` domain concurrently with a first-time import, the importer can observe a mixed subset across keys.
- **No cryptographic integrity checksum in `UserDefaults`:** Unlike `FilePluginStorage`, `UserDefaults` plists have no SHA-256 envelope. If a plist is externally corrupted such that `cfprefsd` drops it or returns `nil`, `UserDefaults.object(forKey:)` is indistinguishable from an absent key.
- **Search-list inheritance in `UserDefaults`:** `UserDefaults.object(forKey:)` consults the Foundation search list (including `NSArgumentDomain` and `NSGlobalDomain`). Namespace prefixing (`"dev.machoo.plugin.<pluginID>."`) isolates plugin keys from host preferences, but launch-argument overrides matching that exact prefix will still be visible.
- **Sandbox visibility of `UserDefaults`:** Inside a Seatbelt sandbox profile that denies access to `cfprefsd` or `~/Library/Preferences`, `UserDefaults` lookups return `nil` without throwing, which looks identical to an empty legacy store. Ensure legacy `UserDefaults` import runs while the source domain is readable, or inject a readable `PluginStorage`.
- **Opaque raw bytes without schema validation:** Without `PluginBackupSchema` or `validateEntry`, `PluginStorage` entries are opaque `Data` blobs. Size and count bounds are still enforced by `FilePluginStorageLimits`, but semantic JSON/type corruption is only detected when a schema or entry validator is supplied.
- **Receipt storage overhead and `removeAll()`:** Because the receipt lives inside `storage.json` with no duplicate store, it consumes 1 key slot and a small bounded JSON entry under `FilePluginStorageLimits`, and appears in `allKeys()` (it is automatically excluded from `exportBackup(schema:)` and preserved by `restoreBackup`). Calling `removeAll()` / `removeAllThrowing()` clears all entries in `storage.json`, including the receipt; while legacy `UserDefaults` data remains on disk, callers implementing "reset to defaults" should overwrite explicit defaults or remove only domain keys inside a transaction rather than calling `removeAll()`.

## Resetting preferences

The import receipt is local to an installation. A backup schema that explicitly includes its reserved
key fails validation before export or restore. A full store erase also clears local migration history.
For a preference reset, replace only the selected schema keys with an empty backup at the current version.
Exclude any activation or permission choices the reset must preserve.

```swift
let defaults = try PluginStorageBackup(
    pluginID: storage.pluginID, schemaVersion: storage.schemaVersion(), entries: [:]
)
try storage.restoreBackup(
    defaults, schema: settingsSchema, disabledKeys: ["enabled"], mode: .replaceSchemaKeys
)
```

The next launch reads the original receipt and leaves those removed preferences at their defaults.
If another process upgrades the schema between the read and the reset, the restore fails atomically.

## Removal Criteria

Legacy `UserDefaults` import for an extension (and eventually the legacy import helper itself) may be retired only after **all** of the following hold:

1. **Full adoption of `MACHOO_DATA_DIR`:** Every supported supervisor and release runner supplies a valid isolated `MACHOO_DATA_DIR` for the extension and passes `FilePluginStorage` to `MacHooOutOfProcessRunner`.
2. **Migration window elapsed:** Sufficient release cycles have shipped with `importLegacyStorage` enabled so active installations have committed a `PluginStorageLegacyImportReceipt` inside `storage.json` (verifiable via `legacyImportReceipt()`).
3. **Rollback floor past cutover:** No supported rollback version still reads or writes `UserDefaultsPluginStorage` as primary storage for that extension.
4. **Backup & reset parity verified:** Schema-filtered backup/restore (`exportBackup` / `restoreBackup`) and explicit preference reset flows operate exclusively on `FilePluginStorage` without relying on untouched legacy `UserDefaults`.
5. **Deprecation & cleanup:** Remove the extension's `importPlan` opt-in first (keeping `openFromEnvironment` / `openEnvironmentStorage` with `importPlan: nil` to continue opening `MACHOO_DATA_DIR`), then deprecate and remove legacy import APIs only in a planned breaking SDK major release.
