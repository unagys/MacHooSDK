import Foundation

/// Declares portable preference keys stored in `PluginStorage` so hosts can back up and restore
/// plugin settings without hardcoding plugin internals.
public struct PluginBackupSchema: Sendable, Hashable, Codable {

    /// Boolean preference keys.
    public let boolKeys: [String]

    /// Integer preference keys.
    public let intKeys: [String]

    /// Floating-point preference keys.
    public let doubleKeys: [String]

    /// String preference keys.
    public let stringKeys: [String]

    /// String-array preference keys.
    public let stringListKeys: [String]

    /// Binary or JSON blob preference keys.
    public let blobKeys: [String]

    /// Empty schema for plugins with no portable preferences.
    public static let empty = PluginBackupSchema()

    /// Creates a backup schema declaration.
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

    /// Union of every declared preference key across all value categories.
    public var allKeys: Set<String> {

        Set(boolKeys + intKeys + doubleKeys + stringKeys + stringListKeys + blobKeys)

    }

    /// `true` when no keys are declared.
    public var isEmpty: Bool {

        allKeys.isEmpty

    }

}
