import SwiftUI

// MARK: - Surface Kind

/// Identifies the physical or visual display surface hosting notch activities.
public enum NotchSurfaceKind: String, CaseIterable, Sendable, Hashable, Codable {

    /// Represents a built-in Mac display notch such as a MacBook Pro LCD notch.
    case hardwareNotch

    /// Represents a top-center pill cutout surface in the Dynamic Island style.
    case dynamicIsland

    /// Represents a floating pill rendered on displays without a physical camera cutout.
    case floating

}

// MARK: - Appearance Mode

/// Specifies the preferred appearance reported by the host surface.
public enum AppearanceMode: String, CaseIterable, Sendable, Hashable, Codable {

    /// Uses dark appearance.
    case dark

    /// Uses light appearance.
    case light

    /// Follows the active macOS system appearance.
    case system

}

// MARK: - Camera Cutout Metrics

/// Describes a top-center camera cutout keepout zone in points.
///
/// Plugins and host layouts use these metrics to keep text, icons, waveforms, and controls
/// clear of a physical camera pill.
public struct CameraCutoutMetrics: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Defines the physical width of the camera cutout in points.
    public let width: Double

    /// Defines the physical height of the camera cutout in points.
    public let height: Double

    /// Defines the minimum horizontal clearance in points on each side of the camera cutout.
    public let horizontalClearance: Double

    /// Defines the vertical inset in points from the top edge of the surface to the camera cutout.
    public let topInset: Double

    // MARK: - Initialization

    /// Creates camera cutout metrics in points.
    ///
    /// Negative dimensions are clamped to `0`.
    ///
    /// - Parameters:
    ///   - width: Physical width of the cutout in points.
    ///   - height: Physical height of the cutout in points.
    ///   - horizontalClearance: Minimum horizontal clearance on each side of the cutout in points.
    ///   - topInset: Vertical inset from the top edge of the surface in points.
    public init(
        width: Double,
        height: Double,
        horizontalClearance: Double = 6,
        topInset: Double = 0
    ) {

        // Clamp negatives at construction so a malformed IPC geometry snapshot can never invert
        // keepout math and shove glyphs straight into the camera lens.
        self.width               = max(0, width)
        self.height              = max(0, height)
        self.horizontalClearance = max(0, horizontalClearance)
        self.topInset            = max(0, topInset)

    }

    // MARK: - Presets

    /// Represents a display surface with no physical camera cutout.
    public static let none = CameraCutoutMetrics(
        width: 0,
        height: 0,
        horizontalClearance: 0,
        topInset: 0
    )

    /// Represents standard pill camera cutout metrics for Dynamic Island style layouts and previews.
    public static let standardPill = CameraCutoutMetrics(
        // 58x31 pt physical pill + 6 pt breathing room per side = 70 pt total keepout span;
        // anything drawn inside that strip turns the webcam into a very expensive redaction bar.
        width: 58,
        height: 31,
        horizontalClearance: 6,
        topInset: 0
    )

    // MARK: - Derived Geometry

    /// Indicates whether the surface contains a non-zero camera cutout keepout zone.
    public var isPresent: Bool {

        width > 0 && height > 0

    }

    /// Returns the total horizontal keepout width in points, including leading and trailing clearance.
    public var keepoutWidth: Double {

        // Guard on isPresent so a zero-size cutout does not report 2 * horizontalClearance
        // of phantom dead air across the center of a floating pill.
        isPresent ? width + (horizontalClearance * 2) : 0

    }

    /// Returns the minimum vertical offset in points from the top edge before full-width content may begin.
    public var minimumBelowCameraOffset: Double {

        isPresent ? topInset + height : 0

    }

}

// MARK: - Camera Cutout Layout

/// Declares how a notch activity cooperates with a top-center camera cutout keepout zone.
public enum CameraCutoutLayout: String, CaseIterable, Sendable, Hashable, Codable {

    /// Allows the host to choose flanking or below-camera placement based on surface kind and tier.
    case automatic

    /// Splits compact or header content into leading and trailing regions flanking the cutout.
    case flankCamera

    /// Keeps leading and trailing ornaments centered while starting full-width text below the cutout.
    case belowCamera

}

// MARK: - Host Environment Info

/// Captures an immutable snapshot of host display surface and accessibility settings passed to plugins.
public struct HostEnvironmentInfo: Sendable, Hashable, Codable {

    // MARK: - Properties

    /// Identifies the active notch or island surface kind.
    public let surfaceKind: NotchSurfaceKind

    /// Provides the camera cutout keepout geometry for the active surface.
    public let cameraCutout: CameraCutoutMetrics

    /// Indicates whether macOS Reduce Motion is enabled.
    public let prefersReducedMotion: Bool

    /// Indicates the active host appearance mode.
    public let appearance: AppearanceMode

    /// Indicates whether the host system is currently in Low Power Mode.
    public let isLowPowerMode: Bool

    // MARK: - Initialization

    /// Creates a host environment snapshot.
    ///
    /// - Parameters:
    ///   - surfaceKind: Active display surface kind.
    ///   - cameraCutout: Camera cutout keepout geometry for the surface.
    ///   - prefersReducedMotion: Whether Reduce Motion is enabled.
    ///   - appearance: Active host appearance mode.
    ///   - isLowPowerMode: Whether Low Power Mode is active.
    public init(
        surfaceKind: NotchSurfaceKind = .hardwareNotch,
        cameraCutout: CameraCutoutMetrics = .none,
        prefersReducedMotion: Bool = false,
        appearance: AppearanceMode = .dark,
        isLowPowerMode: Bool = false
    ) {

        self.surfaceKind          = surfaceKind
        self.cameraCutout         = cameraCutout
        self.prefersReducedMotion = prefersReducedMotion
        self.appearance           = appearance
        self.isLowPowerMode       = isLowPowerMode

    }

    // MARK: - Defaults

    /// Provides a default environment snapshot suitable for previews and unit tests.
    public static let `default` = HostEnvironmentInfo()

}

// MARK: - SwiftUI Environment

private struct MacHooEnvironmentKey: EnvironmentKey {

    // Static value-type default avoids per-evaluation allocations and prevents spurious SwiftUI
    // environment invalidations across plugin view subtrees.
    static let defaultValue: HostEnvironmentInfo = .default

}

public extension EnvironmentValues {

    /// Exposes the current `MacHooSDK` host surface environment injected into plugin SwiftUI views.
    var macHooEnvironment: HostEnvironmentInfo {

        get { self[MacHooEnvironmentKey.self] }
        set { self[MacHooEnvironmentKey.self] = newValue }

    }

}
