import SwiftUI

// MARK: - Presentation Tier

/// Defines the visual presentation tiers supported by notch and Dynamic Island hosts.
public enum NotchPresentationTier: String, CaseIterable, Sendable, Hashable, Codable {

    /// Represents minimal flanking indicators beside the notch or camera cutout when collapsed.
    case compact

    /// Represents a transient pill or banner surface for alerts, progress, or status updates.
    case banner

    /// Represents a full interactive panel opened by the user.
    case expanded

}

// MARK: - Activity Priority

/// Defines the scheduling priority used by hosts when multiple activities compete for visibility.
public enum NotchActivityPriority: Int, CaseIterable, Comparable, Sendable, Hashable, Codable {

    // Raw values leave numeric gaps so future tiers can be inserted without invalidating persisted payloads.

    /// Indicates a background informational indicator.
    case low = 0

    /// Indicates a standard ongoing plugin activity.
    case normal = 50

    /// Indicates an active user-initiated session such as a timer, call, or recording.
    case high = 75

    /// Indicates a time-sensitive alert requiring immediate attention.
    case urgent = 100

    // MARK: - Comparable

    /// Compares two activity priorities by their underlying raw priority weight.
    ///
    /// - Parameters:
    ///   - lhs: The left-hand priority to compare.
    ///   - rhs: The right-hand priority to compare.
    /// - Returns: `true` when `lhs` has a lower scheduling priority than `rhs`.
    public static func < (lhs: Self, rhs: Self) -> Bool {

        lhs.rawValue < rhs.rawValue

    }

}

// MARK: - Activity Style

/// Defines the visual chrome hint communicated to the host renderer.
public enum NotchActivityStyle: String, CaseIterable, Sendable, Hashable, Codable {

    /// Applies the default neutral dark notch chrome.
    case standard

    /// Applies accent-tinted styling to highlight an active session.
    case accent

    /// Applies continuous live telemetry or media styling.
    case live

    /// Applies prominent transient alert styling.
    case alert

}

// MARK: - Activity State

/// Defines the lifecycle state of an individual notch activity.
public enum NotchActivityState: String, CaseIterable, Sendable, Hashable, Codable {

    /// Indicates the activity is currently active and eligible for display.
    case active

    /// Indicates the activity is temporarily paused while remaining pinned or resumable.
    case paused

    /// Indicates the activity has finished and may show a brief completion banner before clearing.
    case completed

    /// Indicates the activity has been dismissed and is no longer presented.
    case dismissed

}

// MARK: - Notch Activity

/// Describes a plugin's live presence across notch and Dynamic Island presentation tiers.
///
/// Provide declarative `content` for native host rendering and IPC compatibility, or attach custom
/// SwiftUI `NotchViewSlot` builders for `compactLeading`, `compactTrailing`, `banner`, and `expanded`.
public struct NotchActivity: Sendable, Identifiable {

    // MARK: - Identity & Classification

    /// Identifies the activity uniquely within its owning plugin.
    public let id: String

    /// Identifies the owning plugin in reverse-DNS format.
    public let pluginID: String

    /// Determines display priority relative to competing activities.
    public var priority: NotchActivityPriority

    /// Hints which visual chrome style the host should apply.
    public var style: NotchActivityStyle

    /// Reflects the current activity lifecycle state.
    public var state: NotchActivityState

    /// Specifies how the activity cooperates with a top-center camera cutout.
    public var cameraCutoutLayout: CameraCutoutLayout

    // MARK: - Content & Custom Slots

    /// Holds optional declarative content rendered natively or used as a fallback for tiers without custom slots.
    public var content: NotchContent?

    /// Lists the presentation tiers explicitly requested by this activity.
    public var supportedTiers: Set<NotchPresentationTier>

    /// Holds an optional custom SwiftUI view rendered on the leading side of the compact tier.
    public var compactLeading: NotchViewSlot?

    /// Holds an optional custom SwiftUI view rendered on the trailing side of the compact tier.
    public var compactTrailing: NotchViewSlot?

    /// Holds an optional custom SwiftUI view rendered in the transient banner tier.
    public var banner: NotchViewSlot?

    /// Holds an optional custom SwiftUI view rendered in the expanded panel tier.
    public var expanded: NotchViewSlot?

    // MARK: - Metadata

    /// Stores lightweight string metadata attached to the activity.
    public var metadata: [String: String]

    /// Records the timestamp of the latest activity update.
    public var updatedAt: Date

    // MARK: - Computed Properties

    /// Returns a host-unique key scoping `id` to `pluginID` so separate plugins never collide.
    public var qualifiedID: String {

        // Dot-scoping prevents flat host registries from colliding when two unrelated plugins
        // inevitably both name their lone activity "main" or "timer".
        "\(pluginID).\(id)"

    }

    /// Indicates whether at least one custom SwiftUI `NotchViewSlot` is attached.
    public var hasCustomViews: Bool {

        compactLeading != nil || compactTrailing != nil || banner != nil || expanded != nil

    }

    // MARK: - Initialization

    /// Creates a notch activity descriptor.
    ///
    /// - Parameters:
    ///   - id: Plugin-local identifier unique within the owning plugin.
    ///   - pluginID: Reverse-DNS identifier of the plugin that owns this activity.
    ///   - priority: Scheduling priority relative to competing activities.
    ///   - style: Visual chrome hint communicated to the host renderer.
    ///   - state: Initial lifecycle state of the activity.
    ///   - cameraCutoutLayout: Placement policy relative to a top-center camera cutout.
    ///   - content: Optional declarative content for native host rendering and IPC fallback.
    ///   - supportedTiers: Presentation tiers this activity can occupy.
    ///   - compactLeading: Optional custom view slot for the compact leading region.
    ///   - compactTrailing: Optional custom view slot for the compact trailing region.
    ///   - banner: Optional custom view slot for the transient banner tier.
    ///   - expanded: Optional custom view slot for the expanded panel tier.
    ///   - metadata: Auxiliary key-value metadata attached to the activity.
    ///   - updatedAt: Timestamp of the most recent update.
    public init(
        id: String,
        pluginID: String,
        priority: NotchActivityPriority = .normal,
        style: NotchActivityStyle = .standard,
        state: NotchActivityState = .active,
        cameraCutoutLayout: CameraCutoutLayout = .automatic,
        content: NotchContent? = nil,
        supportedTiers: Set<NotchPresentationTier> = [.compact, .banner, .expanded],
        compactLeading: NotchViewSlot? = nil,
        compactTrailing: NotchViewSlot? = nil,
        banner: NotchViewSlot? = nil,
        expanded: NotchViewSlot? = nil,
        metadata: [String: String] = [:],
        updatedAt: Date = Date()
    ) {

        self.id                 = id
        self.pluginID           = pluginID
        self.priority           = priority
        self.style              = style
        self.state              = state
        self.cameraCutoutLayout = cameraCutoutLayout
        self.content            = content
        self.supportedTiers     = supportedTiers
        self.compactLeading     = compactLeading
        self.compactTrailing    = compactTrailing
        self.banner             = banner
        self.expanded           = expanded
        self.metadata           = metadata
        self.updatedAt          = updatedAt

    }

    // MARK: - Slot Builders

    /// Returns a copy with a custom SwiftUI view attached to the compact leading slot.
    ///
    /// Automatically inserts `.compact` into `supportedTiers`.
    ///
    /// - Parameter view: Main-actor SwiftUI view builder for the compact leading region.
    /// - Returns: A copy of the activity with `compactLeading` populated.
    public func compactLeading<Content: View>(
        @ViewBuilder _ view: @escaping @MainActor @Sendable () -> Content
    ) -> Self {

        // Auto-enabling the tier prevents the classic "attached a view, forgot supportedTiers,
        // stared at an empty notch for forty minutes" debugging loop.
        var copy = self
        copy.compactLeading = NotchViewSlot(view)
        copy.supportedTiers.insert(.compact)

        return copy

    }

    /// Returns a copy with a custom SwiftUI view attached to the compact trailing slot.
    ///
    /// Automatically inserts `.compact` into `supportedTiers`.
    ///
    /// - Parameter view: Main-actor SwiftUI view builder for the compact trailing region.
    /// - Returns: A copy of the activity with `compactTrailing` populated.
    public func compactTrailing<Content: View>(
        @ViewBuilder _ view: @escaping @MainActor @Sendable () -> Content
    ) -> Self {

        var copy = self
        copy.compactTrailing = NotchViewSlot(view)
        copy.supportedTiers.insert(.compact)

        return copy

    }

    /// Returns a copy with a custom SwiftUI view attached to the transient banner slot.
    ///
    /// Automatically inserts `.banner` into `supportedTiers`.
    ///
    /// - Parameter view: Main-actor SwiftUI view builder for the banner surface.
    /// - Returns: A copy of the activity with `banner` populated.
    public func banner<Content: View>(
        @ViewBuilder _ view: @escaping @MainActor @Sendable () -> Content
    ) -> Self {

        var copy = self
        copy.banner = NotchViewSlot(view)
        copy.supportedTiers.insert(.banner)

        return copy

    }

    /// Returns a copy with a custom SwiftUI view attached to the expanded panel slot.
    ///
    /// Automatically inserts `.expanded` into `supportedTiers`.
    ///
    /// - Parameter view: Main-actor SwiftUI view builder for the expanded panel.
    /// - Returns: A copy of the activity with `expanded` populated.
    public func expanded<Content: View>(
        @ViewBuilder _ view: @escaping @MainActor @Sendable () -> Content
    ) -> Self {

        var copy = self
        copy.expanded = NotchViewSlot(view)
        copy.supportedTiers.insert(.expanded)

        return copy

    }

    // MARK: - Validation

    /// Validates required identifiers, presentation tiers, and declarative content bounds.
    ///
    /// - Throws: `MacHooError.invalidActivity` when identifiers, tiers, or content are invalid, or
    ///   `MacHooError.invalidManifest` when `pluginID` is not a valid reverse-DNS identifier.
    public func validate() throws(MacHooError) {

        if id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {

            throw .invalidActivity(reason: "Activity id must not be empty.")

        }

        try PluginManifest.validatePluginID(pluginID)

        if supportedTiers.isEmpty {

            throw .invalidActivity(reason: "Activity must declare at least one supported presentation tier.")

        }

        // Rejecting content-less shells upfront keeps the host from allocating window chrome for an empty box.
        if content == nil && !hasCustomViews {

            throw .invalidActivity(
                reason: "Activity must supply declarative NotchContent or at least one custom NotchViewSlot."
            )

        }

        if let content {

            try content.validate()

        }

    }

}
