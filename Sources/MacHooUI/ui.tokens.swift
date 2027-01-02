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

    /// Maximum word-timed lyric lines carried in a single `.timedLyrics` node (`400`).
    public static let maxLyricLines        = 400

    /// Maximum timed word spans permitted inside one lyric line (`64`).
    public static let maxWordsPerLyricLine = 64

    /// Maximum right-click menu entries attached to a `.contextMenu` node (`16`).
    public static let maxContextMenuItems  = 16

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

// MARK: - Motion, Floating Placement & Surface Handoff Contracts (v2.0)

/// Suggests an interruptible, Reduced-Motion-safe native transition rendered on the host render server.
public enum MacHooTransitionHint: String, CaseIterable, Sendable, Hashable, Codable {

    /// Applies updates immediately without animation.
    case none

    /// Smooth host spring transition.
    case smooth

    /// Tabular numeric roll transition for counters, clocks, and gauges.
    case numericText

    /// Soft crossfade transition for artwork, badges, or metadata swaps.
    case crossfade

    /// Directional slide transition suited for track changes or card paging.
    case cardSlide

}

/// Identifies a standard size preset for interactive floating surfaces.
public enum MacHooFloatingSizePreset: String, CaseIterable, Sendable, Hashable, Codable {

    /// Compact single-row or mini pill footprint.
    case compact

    /// Balanced standard card footprint.
    case medium

    /// Expanded detail or multi-section card footprint.
    case large

}

/// Identifies which screen edge a floating surface can tuck into when stashed.
public enum MacHooEdgeStashSide: String, CaseIterable, Sendable, Hashable, Codable {

    /// Not stashed; full card is visible on screen.
    case none

    /// Tucked against the leading (left) display edge.
    case leading

    /// Tucked against the trailing (right) display edge.
    case trailing

}

/// Identifies the preferred window stacking level for a floating or pinned widget surface.
public enum MacHooFloatingWindowLevel: String, CaseIterable, Sendable, Hashable, Codable {

    /// Anchors below ordinary app windows at the desktop wallpaper layer.
    case desktop

    /// Participates at standard application window level.
    case normal

    /// Floats above standard application windows.
    case floating

    /// Elevates to status-panel level while visible.
    case status

}

/// Declares interactive placement, resizing, multi-display snapping, edge stashing, and dialog anchoring
/// behavior for floating surfaces (`.floatingPopover` and `.pinnedMiniWidget`).
///
/// Hosts own the physical window chrome, hit-test region (restricted to visible card bounds), and alert
/// anchor geometry so dialogs and confirmations always center on the visible card rather than an oversized
/// transparent hosting canvas.
public struct MacHooFloatingSurfacePolicy: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Permits the user to drag the surface across displays with host-managed snapping.
    public let isDraggable: Bool

    /// Size presets offered to the user for resizing this surface without losing layer identity.
    public let supportedSizePresets: [MacHooFloatingSizePreset]

    /// Currently active size preset.
    public let activeSizePreset: MacHooFloatingSizePreset

    /// Permits stashing the surface into leading/trailing display edges and restoring via click or inward pull.
    public let allowsEdgeStash: Bool

    /// Current requested edge stash state.
    public let stashSide: MacHooEdgeStashSide

    /// Preserves the user's dragged position and display anchor across `surface.patch` and hot-reload restarts.
    public let preservesPositionOnUpdate: Bool

    /// Restricts pointer hit-testing strictly to the visible card bounds rather than transparent shadow padding.
    public let hitTestVisibleCardOnly: Bool

    /// Anchors host-presented alerts, popovers, and menus to the visual card center instead of the outer window center.
    public let anchorDialogsToVisualCard: Bool

    /// Preferred host window stacking level when idle (for example `.desktop` for wallpaper widgets).
    public let windowLevel: MacHooFloatingWindowLevel

    /// Elevates the surface transiently while hovered so desktop-level widgets remain interactive on demand.
    public let allowsHoverElevation: Bool

    /// Permits trackpad pinch magnification gestures to resize the floating surface smoothly.
    public let allowsPinchResize: Bool

    /// Overrides the host's default full-screen Space policy.
    public let fullScreenAuxiliary: Bool?

    /// Requests a noninteractive, media-derived desktop background on the card's display.
    public let desktopBackdrop: Bool?

    // MARK: - Lifecycle

    /// Creates an interactive floating surface behavior policy.
    ///
    /// - Parameters:
    ///   - isDraggable: Pass `true` to allow user dragging and multi-display edge snapping.
    ///   - supportedSizePresets: Allowed size presets; defaults to `[.compact, .medium, .large]`.
    ///   - activeSizePreset: Initial active size preset; defaults to `.medium`.
    ///   - allowsEdgeStash: Pass `true` to allow left/right edge stashing and click/pull restore.
    ///   - stashSide: Initial stash edge; defaults to `.none`.
    ///   - preservesPositionOnUpdate: Pass `true` to retain user placement across patches and hot-reloads.
    ///   - hitTestVisibleCardOnly: Pass `true` to pass through clicks outside the visible card bounds.
    ///   - anchorDialogsToVisualCard: Pass `true` to center native sheets/alerts on the visible card rect.
    ///   - windowLevel: Preferred idle window stacking level; defaults to `.floating`.
    ///   - allowsHoverElevation: Pass `true` to let the host temporarily elevate a desktop widget on hover.
    ///   - allowsPinchResize: Pass `true` to allow trackpad pinch resizing.
    public init(
        isDraggable: Bool = true,
        supportedSizePresets: [MacHooFloatingSizePreset] = [.compact, .medium, .large],
        activeSizePreset: MacHooFloatingSizePreset = .medium,
        allowsEdgeStash: Bool = true,
        stashSide: MacHooEdgeStashSide = .none,
        preservesPositionOnUpdate: Bool = true,
        hitTestVisibleCardOnly: Bool = true,
        anchorDialogsToVisualCard: Bool = true,
        windowLevel: MacHooFloatingWindowLevel = .floating,
        allowsHoverElevation: Bool = false,
        allowsPinchResize: Bool = false,
        fullScreenAuxiliary: Bool? = nil,
        desktopBackdrop: Bool? = nil
    ) {

        self.isDraggable               = isDraggable
        self.supportedSizePresets      = supportedSizePresets.isEmpty ? [activeSizePreset] : supportedSizePresets
        self.activeSizePreset          = activeSizePreset
        self.allowsEdgeStash           = allowsEdgeStash
        self.stashSide                 = stashSide
        self.preservesPositionOnUpdate = preservesPositionOnUpdate
        self.hitTestVisibleCardOnly    = hitTestVisibleCardOnly
        self.anchorDialogsToVisualCard = anchorDialogsToVisualCard
        self.windowLevel               = windowLevel
        self.allowsHoverElevation      = allowsHoverElevation
        self.allowsPinchResize         = allowsPinchResize
        self.fullScreenAuxiliary       = fullScreenAuxiliary
        self.desktopBackdrop           = desktopBackdrop

    }

    private enum CodingKeys: String, CodingKey {

        case isDraggable, supportedSizePresets, activeSizePreset, allowsEdgeStash, stashSide
        case preservesPositionOnUpdate, hitTestVisibleCardOnly, anchorDialogsToVisualCard
        case windowLevel, allowsHoverElevation, allowsPinchResize, fullScreenAuxiliary, desktopBackdrop

    }

    /// Decodes a floating surface policy while defaulting newly added optional v2 fields cleanly.
    public init(from decoder: any Decoder) throws {

        let c = try decoder.container(keyedBy: CodingKeys.self)
        let active                    = try c.decodeIfPresent(MacHooFloatingSizePreset.self, forKey: .activeSizePreset) ?? .medium
        let presets                   = try c.decodeIfPresent([MacHooFloatingSizePreset].self, forKey: .supportedSizePresets) ?? [.compact, .medium, .large]
        self.isDraggable               = try c.decodeIfPresent(Bool.self, forKey: .isDraggable) ?? true
        self.supportedSizePresets      = presets.isEmpty ? [active] : presets
        self.activeSizePreset          = active
        self.allowsEdgeStash           = try c.decodeIfPresent(Bool.self, forKey: .allowsEdgeStash) ?? true
        self.stashSide                 = try c.decodeIfPresent(MacHooEdgeStashSide.self, forKey: .stashSide) ?? .none
        self.preservesPositionOnUpdate = try c.decodeIfPresent(Bool.self, forKey: .preservesPositionOnUpdate) ?? true
        self.hitTestVisibleCardOnly    = try c.decodeIfPresent(Bool.self, forKey: .hitTestVisibleCardOnly) ?? true
        self.anchorDialogsToVisualCard = try c.decodeIfPresent(Bool.self, forKey: .anchorDialogsToVisualCard) ?? true
        self.windowLevel               = try c.decodeIfPresent(MacHooFloatingWindowLevel.self, forKey: .windowLevel) ?? .floating
        self.allowsHoverElevation      = try c.decodeIfPresent(Bool.self, forKey: .allowsHoverElevation) ?? false
        self.allowsPinchResize         = try c.decodeIfPresent(Bool.self, forKey: .allowsPinchResize) ?? false
        self.fullScreenAuxiliary       = try c.decodeIfPresent(Bool.self, forKey: .fullScreenAuxiliary)
        self.desktopBackdrop           = try c.decodeIfPresent(Bool.self, forKey: .desktopBackdrop)

    }

}

/// Optional presentation hints. Unspecified fields preserve the original node appearance.
public struct MacHooPresentation: Codable, Sendable, Hashable {

    public enum Dialog: String, Codable, Sendable, Hashable {

        case popover
        case alert

    }

    public let fillWidth: Bool?
    public let fillHeight: Bool?
    public let liquidGlass: Bool?
    public let replaceSymbols: Bool?
    public let compactProgress: Bool?
    public let liveSpectrum: Bool?
    public let lyricLines: Int?
    public let lyricSeekActionID: String?
    public let swipeLeftActionID: String?
    public let swipeRightActionID: String?
    public let backdropData: String?
    public let dialog: Dialog?

    public init(
        fillWidth: Bool? = nil,
        fillHeight: Bool? = nil,
        liquidGlass: Bool? = nil,
        replaceSymbols: Bool? = nil,
        compactProgress: Bool? = nil,
        liveSpectrum: Bool? = nil,
        lyricLines: Int? = nil,
        lyricSeekActionID: String? = nil,
        swipeLeftActionID: String? = nil,
        swipeRightActionID: String? = nil,
        backdropData: String? = nil,
        dialog: Dialog? = nil
    ) {

        self.fillWidth            = fillWidth
        self.fillHeight           = fillHeight
        self.liquidGlass          = liquidGlass
        self.replaceSymbols       = replaceSymbols
        self.compactProgress      = compactProgress
        self.liveSpectrum         = liveSpectrum
        self.lyricLines           = lyricLines
        self.lyricSeekActionID    = lyricSeekActionID
        self.swipeLeftActionID    = swipeLeftActionID
        self.swipeRightActionID   = swipeRightActionID
        self.backdropData         = backdropData
        self.dialog               = dialog

    }

    public var actionIDs: [String] {

        [lyricSeekActionID, swipeLeftActionID, swipeRightActionID].compactMap { $0 }

    }

}

/// Declares an opt-in handoff claim allowing an extension surface to replace a built-in host surface cleanly
/// while active, automatically restoring the host surface on disconnect or failure so duplicate UI never appears.
public struct MacHooSurfaceHandoffPolicy: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Host-defined surface domain being claimed (for example `"floatingMediaPlayer"` or `"airdrop"`).
    public let domain: String

    /// Indicates whether auxiliary host surfaces (such as Lock Screen media controls) must remain active.
    public let preserveAuxiliaryHostSurfaces: Bool

    // MARK: - Lifecycle

    /// Creates an opt-in surface handoff policy.
    ///
    /// - Parameters:
    ///   - domain: Non-empty single-line domain identifier agreed upon with the host.
    ///   - preserveAuxiliaryHostSurfaces: Pass `true` to keep companion system surfaces (e.g. Lock Screen) intact.
    public init(domain: String, preserveAuxiliaryHostSurfaces: Bool = true) {

        self.domain                        = domain
        self.preserveAuxiliaryHostSurfaces = preserveAuxiliaryHostSurfaces

    }

    /// Validates that `domain` is a non-empty single-line identifier.
    ///
    /// - Throws: `MacHooUIValidationError.invalidPayload(reason:)` if `domain` is invalid.
    public func validate() throws(MacHooUIValidationError) {

        try MacHooViewNode.validateIdentifier(domain, field: "handoffPolicy.domain")

    }

}

// MARK: - Word-Timed Lyrics Data (Zero-IPC Host Rendering)

/// Represents a single timed word or syllable span rendered natively by the host's lyric timeline engine.
public struct MacHooTimedLyricWord: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Visible word or syllable text.
    public let text: String

    /// Start timestamp in seconds from track beginning.
    public let startSeconds: Double

    /// End timestamp in seconds from track beginning.
    public let endSeconds: Double

    // MARK: - Lifecycle

    /// Creates a timed lyric word span.
    ///
    /// - Parameters:
    ///   - text: Word or syllable string.
    ///   - startSeconds: Finite start time in seconds (`>= 0`).
    ///   - endSeconds: Finite end time in seconds (`>= startSeconds`).
    public init(text: String, startSeconds: Double, endSeconds: Double) {

        self.text         = text
        self.startSeconds = startSeconds
        self.endSeconds   = endSeconds

    }

}

/// Represents one word-timed lyric line with optional romanization rendered locally at display refresh rate.
public struct MacHooTimedLyricLine: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Stable line identifier used for smooth scroll and highlight continuity across resizes.
    public let id: String

    /// Start timestamp in seconds from track beginning.
    public let startSeconds: Double

    /// End timestamp in seconds from track beginning.
    public let endSeconds: Double

    /// Full plain line text used as fallback or accessibility label.
    public let text: String

    /// Optional romanized or phonetic transliteration rendered beneath `text`.
    public let romanization: String?

    /// Ordered timed word/syllable spans for word-by-word highlight without per-frame IPC.
    public let words: [MacHooTimedLyricWord]

    /// Ordered timed pronunciation/romanization spans aligned with `words` for interlinear ruby layout.
    public let romanizationWords: [MacHooTimedLyricWord]

    /// Optional BCP-47 locale identifier describing `romanization` (for example `"ko-Latn"` or `"ja-Latn"`).
    public let romanizationLocale: String?

    /// Vocalist alignment lane (`0` = leading/primary vocal, `1` = trailing/duet vocal).
    public let vocalLane: Int

    /// Indicates whether this line is a supporting/background vocal line.
    public let isBackgroundVocal: Bool

    /// Optional identifier of the lead line this background vocal accompanies.
    public let parentLineID: String?

    /// Indicates an instrumental interlude span (`startSeconds...endSeconds`) rather than sung lyrics.
    public let isInstrumental: Bool

    // MARK: - Lifecycle

    /// Creates a timed lyric line.
    ///
    /// - Parameters:
    ///   - id: Unique line identifier within the track.
    ///   - startSeconds: Finite line start time in seconds.
    ///   - endSeconds: Finite line end time in seconds.
    ///   - text: Full line text.
    ///   - romanization: Optional romanization line; defaults to `nil`.
    ///   - words: Optional word/syllable timing spans; defaults to `[]`.
    ///   - romanizationWords: Optional word/syllable-timed romanization spans; defaults to `[]`.
    ///   - romanizationLocale: Optional BCP-47 locale tag for romanization; defaults to `nil`.
    ///   - vocalLane: Vocalist alignment lane (`0` primary, `1` duet/opposite); defaults to `0`.
    ///   - isBackgroundVocal: Whether this line is a background/supporting vocal; defaults to `false`.
    ///   - parentLineID: Lead line ID for background vocals; defaults to `nil`.
    ///   - isInstrumental: Whether this span marks an instrumental interlude; defaults to `false`.
    public init(
        id: String,
        startSeconds: Double,
        endSeconds: Double,
        text: String,
        romanization: String? = nil,
        words: [MacHooTimedLyricWord] = [],
        romanizationWords: [MacHooTimedLyricWord] = [],
        romanizationLocale: String? = nil,
        vocalLane: Int = 0,
        isBackgroundVocal: Bool = false,
        parentLineID: String? = nil,
        isInstrumental: Bool = false
    ) {

        self.id                 = id
        self.startSeconds       = startSeconds
        self.endSeconds         = endSeconds
        self.text               = text
        self.romanization       = romanization
        self.words              = words
        self.romanizationWords  = romanizationWords
        self.romanizationLocale = romanizationLocale
        self.vocalLane          = max(0, vocalLane)
        self.isBackgroundVocal  = isBackgroundVocal
        self.parentLineID       = parentLineID
        self.isInstrumental     = isInstrumental

    }

    public init(from decoder: any Decoder) throws {

        let container          = try decoder.container(keyedBy: CodingKeys.self)
        let id                 = try container.decode(String.self, forKey: .id)
        let startSeconds       = try container.decode(Double.self, forKey: .startSeconds)
        let endSeconds         = try container.decode(Double.self, forKey: .endSeconds)
        let text               = try container.decode(String.self, forKey: .text)
        let romanization       = try container.decodeIfPresent(String.self, forKey: .romanization)
        let words              = try container.decodeIfPresent([MacHooTimedLyricWord].self, forKey: .words) ?? []
        let romanizationWords  =
            try container.decodeIfPresent([MacHooTimedLyricWord].self, forKey: .romanizationWords) ?? []
        let romanizationLocale = try container.decodeIfPresent(String.self, forKey: .romanizationLocale)
        let vocalLane          = try container.decodeIfPresent(Int.self, forKey: .vocalLane) ?? 0
        let isBackgroundVocal  = try container.decodeIfPresent(Bool.self, forKey: .isBackgroundVocal) ?? false
        let parentLineID       = try container.decodeIfPresent(String.self, forKey: .parentLineID)
        let isInstrumental     = try container.decodeIfPresent(Bool.self, forKey: .isInstrumental) ?? false

        self.init(
            id: id,
            startSeconds: startSeconds,
            endSeconds: endSeconds,
            text: text,
            romanization: romanization,
            words: words,
            romanizationWords: romanizationWords,
            romanizationLocale: romanizationLocale,
            vocalLane: vocalLane,
            isBackgroundVocal: isBackgroundVocal,
            parentLineID: parentLineID,
            isInstrumental: isInstrumental
        )

    }

}

// MARK: - Context Menu & Date Picker Tokens (v2.1)

/// Describes a single native macOS context menu action item attached to a `.contextMenu` node.
public struct MacHooMenuItem: Sendable, Hashable, Codable, Identifiable {

    // MARK: - Properties

    /// Stable item identifier within the enclosing menu.
    public let id: String

    /// Human-readable menu item title.
    public let title: String

    /// Optional SF Symbol name rendered beside `title`.
    public let symbolName: String?

    /// Semantic action prominence (`.standard`, `.primary`, or `.destructive`).
    public let role: MacHooActionRole

    /// Action identifier dispatched back to the plugin when clicked.
    public let actionID: String

    /// Optional string key-value parameters forwarded alongside `actionID`.
    public let parameters: [String: String]

    // MARK: - Lifecycle

    /// Creates a native context menu item descriptor.
    ///
    /// - Parameters:
    ///   - id: Unique menu item identifier within the enclosing menu.
    ///   - title: Menu title between `1` and `128` characters.
    ///   - symbolName: Optional SF Symbol name; defaults to `nil`.
    ///   - role: Semantic prominence; defaults to `.standard`.
    ///   - actionID: Action identifier dispatched on click.
    ///   - parameters: Optional string parameters; defaults to `[:]`.
    public init(
        id: String,
        title: String,
        symbolName: String? = nil,
        role: MacHooActionRole = .standard,
        actionID: String,
        parameters: [String: String] = [:]
    ) {

        self.id         = id
        self.title      = title
        self.symbolName = symbolName
        self.role       = role
        self.actionID   = actionID
        self.parameters = parameters

    }

}

/// Selects which date and time components a declarative `.datePicker` displays.
public enum MacHooDatePickerComponents: String, CaseIterable, Sendable, Hashable, Codable {

    /// Displays calendar date controls only.
    case date

    /// Displays clock hour and minute controls only.
    case time

    /// Displays both calendar date and clock time controls.
    case dateAndTime

}
