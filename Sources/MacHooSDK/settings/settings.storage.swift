import Foundation

// MARK: - Plugin Storage Protocol

/// Defines scoped key-value persistence dedicated to a single plugin namespace.
///
/// Plugins read and write exclusively through their assigned `PluginStorage` instead of global
/// `UserDefaults`, guaranteeing namespace isolation and clean teardown.
public protocol PluginStorage: Sendable {

    // MARK: - Namespace

    /// Identifies the owning plugin in reverse-DNS format for this storage namespace.
    var pluginID: String { get }

    // MARK: - Raw Byte Storage

    /// Returns the raw encoded bytes stored under `key`, or `nil` if absent.
    ///
    /// - Parameter key: Namespace-local storage key to look up.
    /// - Returns: Stored bytes for `key`, or `nil` when no value exists.
    func data(forKey key: String) -> Data?

    /// Writes raw bytes under `key`, or removes the entry when `data` is `nil`.
    ///
    /// - Parameters:
    ///   - data: Raw bytes to store, or `nil` to delete the existing entry.
    ///   - key: Non-empty namespace-local storage key.
    /// - Throws: `MacHooError.invalidStorageKey` if `key` is blank, or a backend persistence error.
    func setData(_ data: Data?, forKey key: String) throws

    /// Removes the value stored under `key`.
    ///
    /// - Parameter key: Namespace-local storage key to delete.
    func removeValue(forKey key: String)

    /// Returns all keys currently stored inside this plugin's namespace.
    ///
    /// - Returns: A set of namespace-local keys without any host prefix.
    func allKeys() -> Set<String>

    /// Removes all stored values belonging exclusively to this plugin.
    func removeAll()

}

// MARK: - Typed Convenience API

public extension PluginStorage {

    /// Checks whether a value is currently stored under `key`.
    ///
    /// - Parameter key: Namespace-local storage key to inspect.
    /// - Returns: `true` when raw data exists for `key`; otherwise `false`.
    func contains(key: String) -> Bool {

        data(forKey: key) != nil

    }

    /// Encodes and stores an `Encodable` value under `key` as JSON.
    ///
    /// - Parameters:
    ///   - value: Value to JSON-encode and persist.
    ///   - key: Non-empty namespace-local storage key.
    /// - Throws: `MacHooError.invalidStorageKey` if `key` is blank, or `MacHooError.storageCodingFailed` if encoding fails.
    func set<Value: Encodable>(_ value: Value, forKey key: String) throws {

        try validateStorageKey(key)

        do {

            let encoded = try JSONEncoder().encode(value)
            try setData(encoded, forKey: key)

        } catch let error as MacHooError {

            // Preserve structured MacHooError cases from setData() instead of masking them as coding failures.
            throw error

        } catch {

            throw MacHooError.storageCodingFailed(
                key: key,
                underlyingDescription: error.localizedDescription
            )

        }

    }

    /// Decodes a stored `Decodable` value under `key`, or returns `nil` if absent.
    ///
    /// - Parameters:
    ///   - key: Non-empty namespace-local storage key.
    ///   - type: Expected decoded type; inferred automatically from context when omitted.
    /// - Returns: The decoded value, or `nil` when `key` is unset.
    /// - Throws: `MacHooError.invalidStorageKey` if `key` is blank, or `MacHooError.storageCodingFailed` if decoding fails.
    func value<Value: Decodable>(
        forKey key: String,
        as type: Value.Type = Value.self
    ) throws -> Value? {

        try validateStorageKey(key)
        guard let raw = data(forKey: key) else { return nil }

        do {

            return try JSONDecoder().decode(Value.self, from: raw)

        } catch {

            throw MacHooError.storageCodingFailed(
                key: key,
                underlyingDescription: error.localizedDescription
            )

        }

    }

    /// Decodes a stored value under `key`, returning `defaultValue` when the key is unset.
    ///
    /// - Parameters:
    ///   - key: Non-empty namespace-local storage key.
    ///   - defaultValue: Fallback value returned when `key` has no stored entry.
    /// - Returns: The decoded value, or `defaultValue` when `key` is absent.
    /// - Throws: `MacHooError.invalidStorageKey` if `key` is blank, or `MacHooError.storageCodingFailed` if decoding fails.
    func value<Value: Decodable>(
        forKey key: String,
        default defaultValue: Value
    ) throws -> Value {

        try value(forKey: key, as: Value.self) ?? defaultValue

    }

}

// MARK: - Key Validation

/// Validates that a plugin storage key is neither empty nor composed solely of whitespace.
///
/// - Parameter key: Candidate namespace-local storage key.
/// - Throws: `MacHooError.invalidStorageKey` when `key` is blank after trimming whitespace and newlines.
func validateStorageKey(_ key: String) throws(MacHooError) {

    if key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

        throw .invalidStorageKey(key)

    }

}

// MARK: - In-Memory Storage Vault

/// Provides thread-safe in-memory storage partitioned by `pluginID`.
public final class InMemoryStorageVault: @unchecked Sendable {

    // MARK: - Properties

    // SAFETY: @unchecked Sendable relies on routing every access to `namespaces` through `lock`.
    // Keep critical sections pure dictionary work — never invoke external callbacks while holding `lock`.
    private let lock = NSLock()
    private var namespaces: [String: [String: Data]] = [:]

    // MARK: - Initialization

    /// Creates an empty in-memory storage vault.
    public init() {}

    // MARK: - Namespace Access

    /// Returns an `InMemoryPluginStorage` handle isolated to `pluginID`.
    ///
    /// - Parameter pluginID: Reverse-DNS identifier of the plugin namespace.
    /// - Returns: A scoped storage handle backed by this vault.
    public func storage(for pluginID: String) -> InMemoryPluginStorage {

        InMemoryPluginStorage(pluginID: pluginID, vault: self)

    }

    // MARK: - Vault Operations

    fileprivate func data(pluginID: String, key: String) -> Data? {

        lock.withLock {
            namespaces[pluginID]?[key]
        }

    }

    fileprivate func setData(_ data: Data?, pluginID: String, key: String) {

        lock.withLock {

            if let data {

                namespaces[pluginID, default: [:]][key] = data

            } else {

                _ = namespaces[pluginID]?.removeValue(forKey: key)

            }

        }

    }

    fileprivate func removeValue(pluginID: String, key: String) {

        lock.withLock {
            _ = namespaces[pluginID]?.removeValue(forKey: key)
        }

    }

    fileprivate func allKeys(pluginID: String) -> Set<String> {

        lock.withLock {
            Set(namespaces[pluginID]?.keys ?? [:].keys)
        }

    }

    fileprivate func removeAll(pluginID: String) {

        lock.withLock {
            _ = namespaces.removeValue(forKey: pluginID)
        }

    }

}

// MARK: - In-Memory Plugin Storage

/// Implements `PluginStorage` in memory, scoped to a single plugin namespace.
public final class InMemoryPluginStorage: PluginStorage, Sendable {

    // MARK: - Properties

    /// Identifies the owning plugin in reverse-DNS format for this namespace.
    public let pluginID: String

    private let vault: InMemoryStorageVault

    // MARK: - Initialization

    /// Creates an in-memory storage namespace for `pluginID`.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the owning plugin.
    ///   - vault: Backing vault storing partitioned namespaces; creates an isolated vault by default.
    public init(pluginID: String, vault: InMemoryStorageVault = InMemoryStorageVault()) {

        self.pluginID = pluginID
        self.vault    = vault

    }

    // MARK: - PluginStorage

    /// Returns the raw bytes stored under `key`, or `nil` if absent.
    ///
    /// - Parameter key: Namespace-local storage key to look up.
    /// - Returns: Stored bytes for `key`, or `nil` when unset.
    public func data(forKey key: String) -> Data? {

        vault.data(pluginID: pluginID, key: key)

    }

    /// Writes raw bytes under `key`, or removes the entry when `data` is `nil`.
    ///
    /// - Parameters:
    ///   - data: Raw bytes to persist, or `nil` to remove the entry.
    ///   - key: Non-empty namespace-local storage key.
    /// - Throws: `MacHooError.invalidStorageKey` if `key` is blank.
    public func setData(_ data: Data?, forKey key: String) throws {

        try validateStorageKey(key)
        vault.setData(data, pluginID: pluginID, key: key)

    }

    /// Removes the value stored under `key`.
    ///
    /// - Parameter key: Namespace-local storage key to delete.
    public func removeValue(forKey key: String) {

        vault.removeValue(pluginID: pluginID, key: key)

    }

    /// Returns all keys currently stored inside this plugin's namespace.
    ///
    /// - Returns: A set of namespace-local keys.
    public func allKeys() -> Set<String> {

        vault.allKeys(pluginID: pluginID)

    }

    /// Removes all stored values belonging exclusively to this plugin.
    public func removeAll() {

        vault.removeAll(pluginID: pluginID)

    }

}

// MARK: - UserDefaults Plugin Storage

/// Implements `PluginStorage` on top of `UserDefaults` with a per-plugin key prefix (`"dev.machoo.plugin.<pluginID>."`).
public final class UserDefaultsPluginStorage: PluginStorage, @unchecked Sendable {

    // MARK: - Properties

    /// Identifies the owning plugin in reverse-DNS format for this namespace.
    public let pluginID: String

    private let suiteName: String?
    private let keyPrefix: String
    // SAFETY: UserDefaults is documented thread-safe by Foundation yet stays non-Sendable in Swift 6;
    // `lock` also serializes multi-step enumerate-and-delete sweeps (`allKeys`, `removeAll`) against
    // concurrent mutations from the same plugin.
    private let lock = NSLock()

    // MARK: - Initialization

    /// Creates a `UserDefaults`-backed storage namespace isolated to `pluginID`.
    ///
    /// - Parameters:
    ///   - pluginID: Reverse-DNS identifier of the owning plugin.
    ///   - suiteName: Optional `UserDefaults` suite name; uses `UserDefaults.standard` when `nil`.
    ///   - namespacePrefix: Top-level key prefix prepended before `pluginID`.
    public init(
        pluginID: String,
        suiteName: String? = nil,
        namespacePrefix: String = "dev.machoo.plugin"
    ) {

        self.pluginID  = pluginID
        self.suiteName = suiteName
        self.keyPrefix = "\(namespacePrefix).\(pluginID)."

    }

    // MARK: - Private Helpers

    private func resolveDefaults() -> UserDefaults {

        // HACK: Resolving UserDefaults(suiteName:) lazily avoids storing a non-Sendable reference
        // on a Sendable type, and note the classic CFPreferences trap: passing the app's own bundle
        // identifier as `suiteName` returns `nil`, silently dropping us back to `.standard`.
        if let suiteName, let suite = UserDefaults(suiteName: suiteName) {

            return suite

        }

        return .standard

    }

    private func namespacedKey(_ key: String) -> String {

        "\(keyPrefix)\(key)"

    }

    // MARK: - PluginStorage

    /// Returns the raw bytes stored under `key`, or `nil` if absent.
    ///
    /// - Parameter key: Namespace-local storage key to look up.
    /// - Returns: Stored bytes for `key`, or `nil` when unset.
    public func data(forKey key: String) -> Data? {

        lock.withLock {
            resolveDefaults().data(forKey: namespacedKey(key))
        }

    }

    /// Writes raw bytes under `key`, or removes the entry when `data` is `nil`.
    ///
    /// - Parameters:
    ///   - data: Raw bytes to persist, or `nil` to remove the entry.
    ///   - key: Non-empty namespace-local storage key.
    /// - Throws: `MacHooError.invalidStorageKey` if `key` is blank.
    public func setData(_ data: Data?, forKey key: String) throws {

        try validateStorageKey(key)

        lock.withLock {

            let defaults = resolveDefaults()
            let fullKey  = namespacedKey(key)

            if let data {

                defaults.set(data, forKey: fullKey)

            } else {

                defaults.removeObject(forKey: fullKey)

            }

        }

    }

    /// Removes the value stored under `key`.
    ///
    /// - Parameter key: Namespace-local storage key to delete.
    public func removeValue(forKey key: String) {

        lock.withLock {
            resolveDefaults().removeObject(forKey: namespacedKey(key))
        }

    }

    /// Returns all keys currently stored inside this plugin's namespace.
    ///
    /// - Returns: A set of namespace-local keys with the internal prefix stripped.
    public func allKeys() -> Set<String> {

        // WARNING: dictionaryRepresentation() flattens the entire UserDefaults search list
        // (persistent, global, registration, and CLI argument domains). Strict `keyPrefix` filtering
        // prevents leaking host keys, though launch-argument overrides still appear even after removeAll().
        lock.withLock {

            let representation = resolveDefaults().dictionaryRepresentation()
            var result         = Set<String>()

            for key in representation.keys where key.hasPrefix(keyPrefix) {

                result.insert(String(key.dropFirst(keyPrefix.count)))

            }

            return result

        }

    }

    /// Removes all stored values belonging exclusively to this plugin.
    public func removeAll() {

        lock.withLock {

            let defaults       = resolveDefaults()
            let representation = defaults.dictionaryRepresentation()

            for key in representation.keys where key.hasPrefix(keyPrefix) {

                defaults.removeObject(forKey: key)

            }

        }

    }

}
