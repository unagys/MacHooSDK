import Foundation

// MARK: - Plugin Backup Schema

/// Declares portable preference keys stored in `PluginStorage` for host backup and restore.
///
/// Hosts inspect this schema to export and import plugin settings without hardcoding plugin internals.
public struct PluginBackupSchema: Sendable, Hashable, Codable {

    // MARK: - Key Declarations

    /// Lists boolean preference keys included in backups.
    public let boolKeys: [String]

    /// Lists integer preference keys included in backups.
    public let intKeys: [String]

    /// Lists floating-point preference keys included in backups.
    public let doubleKeys: [String]

    /// Lists string preference keys included in backups.
    public let stringKeys: [String]

    /// Lists string-array preference keys included in backups.
    public let stringListKeys: [String]

    /// Lists binary or JSON blob preference keys included in backups.
    public let blobKeys: [String]

    // MARK: - Presets

    /// Provides an empty schema for plugins with no portable preferences.
    public static let empty = PluginBackupSchema()

    // MARK: - Initialization

    /// Creates a backup schema declaration.
    ///
    /// - Parameters:
    ///   - boolKeys: Boolean preference keys.
    ///   - intKeys: Integer preference keys.
    ///   - doubleKeys: Floating-point preference keys.
    ///   - stringKeys: String preference keys.
    ///   - stringListKeys: String-array preference keys.
    ///   - blobKeys: Binary or JSON blob preference keys.
    public init(
        boolKeys: [String] = [],
        intKeys: [String] = [],
        doubleKeys: [String] = [],
        stringKeys: [String] = [],
        stringListKeys: [String] = [],
        blobKeys: [String] = []
    ) {

        self.boolKeys       = boolKeys
        self.intKeys        = intKeys
        self.doubleKeys     = doubleKeys
        self.stringKeys     = stringKeys
        self.stringListKeys = stringListKeys
        self.blobKeys       = blobKeys

    }

    // MARK: - Derived Properties

    /// Returns the union of every declared preference key across all value categories.
    public var allKeys: Set<String> {

        Set(boolKeys + intKeys + doubleKeys + stringKeys + stringListKeys + blobKeys)

    }

    /// Indicates whether the schema declares zero portable preference keys.
    public var isEmpty: Bool {

        allKeys.isEmpty

    }

}
