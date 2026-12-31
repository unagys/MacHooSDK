import Foundation

// MARK: - Validation Limits

/// Defines structural, numeric, and payload size bounds enforced on remote declarative `MacHooViewNode` trees.
///
/// These constants keep host rendering lightweight, deterministic, and resilient against malformed or
/// runaway extension payloads.
public enum MacHooUIValidationLimits {

    // MARK: - Tree & Text Bounds

    /// Maximum permitted nesting depth from root to leaf.
    public static let maxDepth            = 12

    /// Maximum total `MacHooViewNode` instances permitted in a single surface tree.
    public static let maxNodes            = 128

    /// Maximum character count allowed in single-line text nodes and text fields.
    public static let maxTextLength       = 1_024

    /// Maximum character count allowed in Markdown nodes and multi-line text areas.
    public static let maxMarkdownLength   = 2_048

    /// Maximum character count allowed in control, node, action, and surface identifiers.
    public static let maxIdentifierLength = 128

    // MARK: - Media & Collection Bounds

    // 256 KiB raw decoded bytes (~349 KiB base64 on the wire): keeps inline raster assets from
    // bloating IPC buffers or spiking host Core Animation backing-store memory.
    /// Maximum decoded byte size permitted for an inline `.image` node (`256 KiB`).
    public static let maxImageBytes       = 262_144

    /// Maximum data points permitted in a `.sparkline` node.
    public static let maxSparklineSamples = 64

    /// Maximum vertical bars permitted in a `.waveform` node.
    public static let maxWaveformBars     = 48

    /// Maximum concentric rings permitted in an `.activityRings` node.
    public static let maxActivityRings    = 4

    /// Maximum columns permitted in a `.grid` node.
    public static let maxGridColumns      = 6

    /// Maximum selectable entries permitted in `.picker` and `.segmented` controls.
    public static let maxPickerOptions    = 32

    /// Maximum keyed replacements permitted in a single `MacHooNodePatch` batch.
    public static let maxPatchesPerBatch  = 32

    // MARK: - Numeric Bounds

    /// Minimum finite bound permitted for numeric controls (`-1e9`).
    public static let minNumericValue     = -1_000_000_000.0

    /// Maximum finite bound permitted for numeric controls (`1e9`).
    public static let maxNumericValue     = 1_000_000_000.0

    // Floor on range span and step increments so floating-point normalization never divides by
    // near-zero dust and produces NaN/Inf geometry or infinite stepper loops.
    /// Minimum permitted span (`max - min`) and discrete step increment (`1e-6`).
    public static let minNumericSpan      = 1e-6

}

// MARK: - Semantic Tokens

/// Represents an adaptive semantic color token resolved by the host to match macOS appearance,
/// contrast settings, and glass vibrancy.
///
/// Prefer semantic cases over `.custom(hex:)` so extension surfaces remain legible across Light Mode,
/// Dark Mode, and Increase Contrast without shipping host-specific themes.
public enum MacHooColorToken: Sendable, Hashable, Codable {

    // MARK: - Cases

    /// Primary high-contrast foreground color.
    case primary

    /// Secondary subdued foreground color.
    case secondary

    /// Tertiary low-emphasis foreground color.
    case tertiary

    /// System or host accent tint.
    case accent

    /// Positive status tint (success or healthy state).
    case positive

    /// Caution status tint (warning or attention state).
    case warning

    /// Destructive or error status tint.
    case destructive

    /// Informational status tint.
    case info

    /// Explicit 6-digit RGB or 8-digit RGBA hexadecimal color override.
    case custom(hex: String)

    // MARK: - Validation

    /// Validates that `.custom(hex:)` contains a well-formed 6- or 8-digit hexadecimal color literal.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` when `.custom(hex:)` is malformed.
    public func validate() throws(MacHooUIValidationError) {

        guard case .custom(let hex) = self else { return }

        try MacHooViewNode.validateHexColor(hex)

    }

}

/// Specifies the clock formatting mode for host-driven `.liveTimer` nodes that tick natively without IPC frames.
public enum MacHooTimerStyle: String, CaseIterable, Sendable, Hashable, Codable {

    // WARNING: String raw values are persisted on the IPC wire; renaming any case breaks live compatibility.

    /// Elapsed or remaining `MM:SS` or `H:MM:SS` clock readout.
    case timer

    /// Relative human-readable distance such as `"2 min, 15 sec"`.
    case relative

    /// Signed offset relative to the current wall-clock time.
    case offset

}

/// Specifies semantic typography styles mapped directly to native macOS system fonts by the host.
public enum MacHooFontStyle: String, CaseIterable, Sendable, Hashable, Codable {

    /// Prominent numeric or card title style.
    case title

    /// Section or header headline style.
    case headline

    /// Secondary subheadline style.
    case subheadline

    /// Default body copy style.
    case body

    /// Compact caption and metadata style.
    case caption

    /// Fixed-width monospaced font for code and identifiers.
    case monospaced

    /// Proportional system font with tabular monospaced digits to prevent jitter during live updates.
    case monospacedDigit

}

/// Specifies font weights permitted in remote declarative views.
///
/// Weights are intentionally capped at `.semibold` so extension content respects native macOS
/// typographic hierarchy.
public enum MacHooFontWeight: String, CaseIterable, Sendable, Hashable, Codable {

    // Deliberately omits .bold/.heavy/.black so third-party widgets can't visually scream over system chrome.

    /// Standard regular weight.
    case regular

    /// Subtle medium emphasis weight.
    case medium

    /// Strongest permitted emphasis weight.
    case semibold

}

/// Specifies alignment modes for `.vstack`, `.hstack`, and `.zstack` layout containers.
public enum MacHooStackAlignment: String, CaseIterable, Sendable, Hashable, Codable {

    /// Aligns children to the leading edge (respecting layout direction).
    case leading

    /// Centers children along the cross axis.
    case center

    /// Aligns children to the trailing edge (respecting layout direction).
    case trailing

    /// Aligns children to the top edge.
    case top

    /// Aligns children to the bottom edge.
    case bottom

}

/// Specifies the scrollable axis for `.scroll` containers.
public enum MacHooAxis: String, CaseIterable, Sendable, Hashable, Codable {

    /// Scrolls content horizontally.
    case horizontal

    /// Scrolls content vertically.
    case vertical

}

/// Specifies the semantic visual prominence and intent of interactive buttons.
public enum MacHooActionRole: String, CaseIterable, Sendable, Hashable, Codable {

    /// Standard neutral button styling.
    case standard

    /// Prominent accented primary action styling.
    case primary

    /// Destructive action styling signaling irreversible or dangerous effects.
    case destructive

}

// MARK: - Structured Control Items

/// Represents a selectable option displayed inside declarative `.picker` and `.segmented` controls.
public struct MacHooPickerOption: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Stable option identifier echoed in selection callbacks.
    public let id: String

    /// Human-readable label shown to the user.
    public let label: String

    // MARK: - Initialization

    /// Creates a picker or segmented control option.
    ///
    /// - Parameters:
    ///   - id: Unique option identifier within the owning control.
    ///   - label: Display text between `1` and `128` characters.
    public init(id: String, label: String) {

        self.id    = id
        self.label = label

    }

}

/// Describes a single concentric progress ring inside an `.activityRings` node.
public struct MacHooRingItem: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Normalized completion fraction within `0...1`.
    public let value: Double

    /// Semantic color token used to stroke the ring.
    public let color: MacHooColorToken

    /// Optional short accessibility or legend label up to `64` characters.
    public let label: String?

    // MARK: - Initialization

    /// Creates an activity ring descriptor.
    ///
    /// - Parameters:
    ///   - value: Normalized progress fraction within `0...1`.
    ///   - color: Semantic color token for the ring stroke. Defaults to `.accent`.
    ///   - label: Optional accessibility or legend caption. Defaults to `nil`.
    public init(value: Double, color: MacHooColorToken = .accent, label: String? = nil) {

        self.value = value
        self.color = color
        self.label = label

    }

}
