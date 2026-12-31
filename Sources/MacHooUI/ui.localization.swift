import Foundation

// MARK: - Localization Table

/// Resolves localized display strings for `MacHooUI` surfaces and manifests against a host BCP-47 locale identifier.
///
/// Lookup normalizes locale identifiers (for example `"id-ID"` -> `"id"`, `"zh-Hant-TW"` -> `"zh-Hant"` -> `"zh"`)
/// before falling back to `fallbackLocale` (defaulting to `"en"`) and finally to the first available entry.
public struct MacHooLocalizationTable: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Default language tag used when the requested host locale is absent.
    public let fallbackLocale: String

    /// Mapping from canonical language tag (e.g. `"en"`, `"id"`, `"ko"`, `"ja"`) to string key-value tables.
    public let tablesByLocale: [String: [String: String]]

    // MARK: - Lifecycle

    /// Creates a localization table.
    ///
    /// - Parameters:
    ///   - fallbackLocale: Default BCP-47 language tag used on lookup misses; defaults to `"en"`.
    ///   - tablesByLocale: Dictionary mapping locale identifiers to key-value localized strings.
    public init(
        fallbackLocale: String = "en",
        tablesByLocale: [String: [String: String]]
    ) {

        self.fallbackLocale = Self.normalizeLocaleTag(fallbackLocale)
        var normalized: [String: [String: String]] = [:]
        normalized.reserveCapacity(tablesByLocale.count)
        for (locale, entries) in tablesByLocale {

            normalized[Self.normalizeLocaleTag(locale)] = entries

        }
        self.tablesByLocale = normalized

    }

    // MARK: - Resolution

    /// Resolves `key` for `localeIdentifier`, falling back through language prefix and `fallbackLocale`.
    ///
    /// - Parameters:
    ///   - key: Stable localization key declared by the plugin.
    ///   - localeIdentifier: Host BCP-47 locale identifier such as `"en_US"`, `"id-ID"`, or `"ko"`.
    ///
    /// - Returns: The resolved localized string, or `nil` when `key` is missing from every fallback table.
    public func resolve(key: String, for localeIdentifier: String) -> String? {

        for candidate in Self.fallbackChain(for: localeIdentifier, fallback: fallbackLocale) {

            if let value = tablesByLocale[candidate]?[key] {

                return value

            }

        }
        return nil

    }

    /// Normalizes underscores and casing in a BCP-47 locale identifier (e.g. `"en_US"` -> `"en-us"`).
    ///
    /// - Parameter tag: Raw locale identifier string.
    ///
    /// - Returns: Lowercase hyphen-separated locale tag.
    public static func normalizeLocaleTag(_ tag: String) -> String {

        tag.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()

    }

    /// Computes an ordered deduplicated lookup chain from most specific tag to `fallback`.
    ///
    /// - Parameters:
    ///   - localeIdentifier: Preferred host locale identifier.
    ///   - fallback: Fallback locale tag checked after prefix candidates.
    ///
    /// - Returns: Ordered list of normalized locale tags to probe.
    public static func fallbackChain(for localeIdentifier: String, fallback: String = "en") -> [String] {

        var chain: [String] = []
        var seen = Set<String>()

        func appendUnique(_ tag: String) {

            guard !tag.isEmpty, seen.insert(tag).inserted else { return }
            chain.append(tag)

        }

        let normalized = normalizeLocaleTag(localeIdentifier)
        var segments   = normalized.split(separator: "-").map(String.init)
        while !segments.isEmpty {

            appendUnique(segments.joined(separator: "-"))
            segments.removeLast()

        }

        let normalizedFallback = normalizeLocaleTag(fallback)
        var fallbackSegments   = normalizedFallback.split(separator: "-").map(String.init)
        while !fallbackSegments.isEmpty {

            appendUnique(fallbackSegments.joined(separator: "-"))
            fallbackSegments.removeLast()

        }

        return chain

    }

}

// MARK: - Localized Text Value

/// Pairs a default fallback string with optional per-locale overrides for declarative `MacHooUI` content.
public struct MacHooLocalizedText: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Default string rendered when the host locale has no matching translation.
    public let defaultValue: String

    /// Optional map from BCP-47 locale tags to translated strings.
    public let translations: [String: String]

    // MARK: - Lifecycle

    /// Creates a localized text value.
    ///
    /// - Parameters:
    ///   - defaultValue: Fallback display text when no translation matches the host locale.
    ///   - translations: Optional map of locale tags (`"id"`, `"ko"`, `"ja"`, etc.) to translated strings.
    public init(_ defaultValue: String, translations: [String: String] = [:]) {

        self.defaultValue = defaultValue
        var normalized: [String: String] = [:]
        normalized.reserveCapacity(translations.count)
        for (locale, value) in translations {

            normalized[MacHooLocalizationTable.normalizeLocaleTag(locale)] = value

        }
        self.translations = normalized

    }

    // MARK: - Resolution

    /// Resolves the best translation for `localeIdentifier`, falling back to `defaultValue`.
    ///
    /// - Parameter localeIdentifier: Host BCP-47 locale identifier.
    ///
    /// - Returns: The matched localized string or `defaultValue`.
    public func resolve(for localeIdentifier: String) -> String {

        for candidate in MacHooLocalizationTable.fallbackChain(for: localeIdentifier) {

            if let value = translations[candidate] {

                return value

            }

        }
        return defaultValue

    }

    /// Validates that `defaultValue` and every translation stay within `maxLength` characters.
    ///
    /// - Parameter maxLength: Maximum character length allowed per string entry; defaults to `512`.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if any entry exceeds `maxLength` or locale table exceeds `32` languages.
    public func validate(maxLength: Int = 512) throws(MacHooUIValidationError) {

        guard translations.count <= 32 else {

            throw .invalidPayload(reason: "Localized text may declare at most 32 locale translations.")

        }
        guard defaultValue.count <= maxLength else {

            throw .invalidPayload(reason: "Localized defaultValue exceeds \(maxLength) characters.")

        }
        for (locale, text) in translations {

            guard !locale.isEmpty, locale.count <= 24 else {

                throw .invalidPayload(reason: "Invalid localization tag '\(locale)'.")

            }
            guard text.count <= maxLength else {

                throw .invalidPayload(reason: "Localized translation for '\(locale)' exceeds \(maxLength) characters.")

            }

        }

    }

}
