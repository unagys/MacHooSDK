import Foundation

// MARK: - Protocol Version

/// Represents the semantic version of the `MacHooSDK` out-of-process IPC wire protocol.
///
/// Encodes as a plain `"MAJOR.MINOR.PATCH"` JSON string so external Swift, Rust, TypeScript,
/// Python, and shell clients can negotiate compatibility without custom parsers.
public struct MacHooProtocolVersion: Sendable, Hashable, Comparable, CustomStringConvertible {

    // MARK: - Properties

    /// The major protocol version; breaking wire changes increment `major`.
    public let major: Int

    /// The minor protocol version; backwards-compatible additions increment `minor`.
    public let minor: Int

    /// The patch protocol version; non-breaking clarifications increment `patch`.
    public let patch: Int

    /// The current wire protocol version spoken by this release of `MacHooSDK`.
    public static let current = MacHooProtocolVersion(major: 1, minor: 8, patch: 0)

    /// Host-resolved nodes were introduced in wire 1.8.
    public var supportsBindings: Bool { major == 1 && minor >= 8 }

    /// Returns the canonical `"MAJOR.MINOR.PATCH"` representation.
    public var description: String {

        "\(major).\(minor).\(patch)"

    }

    // MARK: - Lifecycle

    /// Creates a protocol version from numeric components, clamping negative values to `0`.
    ///
    /// - Parameters:
    ///   - major: The major version component.
    ///   - minor: The minor version component.
    ///   - patch: The patch version component.
    public init(major: Int, minor: Int, patch: Int) {

        // Clamp negatives so callers cannot construct "-1.0.0" and poison Codable round-trips.
        self.major = max(0, major)
        self.minor = max(0, minor)
        self.patch = max(0, patch)

    }

    /// Parses a strict `"MAJOR.MINOR.PATCH"` version string.
    ///
    /// Rejects leading zeros on multi-digit components, sign prefixes, non-ASCII digits,
    /// and pre-release or build metadata suffixes.
    ///
    /// - Parameter string: The raw semantic version string to parse.
    ///
    /// - Returns: A parsed `MacHooProtocolVersion`, or `nil` if `string` is malformed.
    public init?(_ string: String) {

        // Preserve empty segments so pathological inputs like "1..0" or ".1.0" fail fast instead
        // of quietly collapsing into three bogus parts.
        let parts = string.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }

        var numbers: [Int] = []
        numbers.reserveCapacity(3)

        for part in parts {

            guard !part.isEmpty else { return nil }
            if part.count > 1 && part.first == "0" { return nil }
            guard let value = Int(part), value >= 0 else { return nil }
            // Swift's Int("+1") happily succeeds, so verify every scalar is strictly ASCII '0'...'9'.
            guard part.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) else { return nil }

            numbers.append(value)

        }

        self.major = numbers[0]
        self.minor = numbers[1]
        self.patch = numbers[2]

    }

    // MARK: - Compatibility & Comparison

    /// Returns `true` when this client version is wire-compatible with `hostVersion`.
    ///
    /// Compatibility requires matching `major` versions and a client `minor` less than or equal
    /// to `hostVersion.minor` so newer clients cannot send payloads unknown to an older host.
    ///
    /// - Parameter hostVersion: The host's supported protocol version; defaults to `.current`.
    ///
    /// - Returns: `true` if `major == hostVersion.major` and `minor <= hostVersion.minor`.
    public func isCompatible(with hostVersion: MacHooProtocolVersion = .current) -> Bool {

        major == hostVersion.major && minor <= hostVersion.minor

    }

    /// Compares two protocol versions lexicographically by `major`, `minor`, and `patch`.
    ///
    /// - Parameters:
    ///   - lhs: The left-hand version to compare.
    ///   - rhs: The right-hand version to compare.
    ///
    /// - Returns: `true` if `lhs` precedes `rhs`.
    public static func < (lhs: Self, rhs: Self) -> Bool {

        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }

        return lhs.patch < rhs.patch

    }

}

// MARK: - Codable

extension MacHooProtocolVersion: Codable {

    /// Decodes a protocol version from a single `"MAJOR.MINOR.PATCH"` string container.
    ///
    /// - Parameter decoder: The decoder to read from.
    ///
    /// - Throws: `DecodingError.dataCorruptedError` if the decoded string is not a valid version.
    public init(from decoder: any Decoder) throws {

        let container = try decoder.singleValueContainer()
        let raw       = try container.decode(String.self)

        guard let parsed = MacHooProtocolVersion(raw) else {

            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid MacHooProtocolVersion string '\(raw)'."
            )

        }

        self = parsed

    }

    /// Encodes this protocol version as a single `"MAJOR.MINOR.PATCH"` string value.
    ///
    /// - Parameter encoder: The encoder to write to.
    ///
    /// - Throws: Any encoding error thrown by the underlying single-value container.
    public func encode(to encoder: any Encoder) throws {

        var container = encoder.singleValueContainer()
        try container.encode(description)

    }

}
