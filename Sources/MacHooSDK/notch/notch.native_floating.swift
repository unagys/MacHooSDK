import CoreGraphics
import Foundation
import SwiftUI
import MacHooUI

// MARK: - Native Window Presenter

/// Allows an in-process native plugin linked against `MacHooSDKRuntime` to supply a custom
/// window presenter (for continuous resize physics, custom edge-stash tabs, or detached companion
/// panels) while remaining strictly governed by host session eligibility, display sleep, screen
/// lock, headless test gating, and plugin teardown.
@MainActor
public protocol MacHooNativeWindowPresenter: AnyObject {

    /// Indicates whether the presenter currently holds an active surface.
    var isPresented: Bool { get }

    /// Screen-space frame of the visible card surface when presented, or `nil` when hidden.
    var visibleCardFrame: CGRect? { get }

    /// Presents or refreshes the native window for the supplied host environment.
    func present(environment: HostEnvironmentInfo)

    /// Dismisses the native window and releases active presentation resources.
    ///
    /// - Parameters:
    ///   - preservePlacement: Pass `true` to keep saved placement across temporary sleep/lock dismissal.
    ///   - immediate: Pass `true` to dismiss without exit animation.
    func dismiss(preservePlacement: Bool, immediate: Bool)

}

// MARK: - Native Floating Scene

/// Describes a native SwiftUI / AppKit floating surface provided by an in-process `MacHooSDKRuntime` plugin.
///
/// Unlike declarative `MacHooViewNode` trees transmitted over out-of-process JSON IPC, a
/// `NativeFloatingScene` allows verified in-process plugins linked against `MacHooSDKRuntime`
/// to supply real SwiftUI views, `NSViewRepresentable` Core Animation layers, custom trackpad
/// gestures, and system glass effects while leaving window lifecycle, display-sleep/lock gating,
/// and built-in surface handoff under host control.
public struct NativeFloatingScene: Sendable, Identifiable {

    // MARK: - Properties

    /// Stable scene identifier unique within the owning plugin.
    public let id: String

    /// Reverse-DNS identifier of the owning plugin.
    public let pluginID: String

    /// Accessible human-readable title describing the floating scene.
    public let title: String

    /// Ordered size presets offered for this floating surface.
    public let supportedPresets: [MacHooFloatingSizePreset]

    /// Initial size preset when no saved placement exists.
    public let defaultPreset: MacHooFloatingSizePreset

    /// Placement, dragging, edge-stash, pinch-resize, and full-screen visibility policy.
    public let floatingPolicy: MacHooFloatingSurfacePolicy

    /// Optional opt-in handoff policy for replacing a built-in host surface while active.
    public let handoffPolicy: MacHooSurfaceHandoffPolicy?

    /// Resolves the preferred card dimensions for a given size preset.
    public let sizeForPreset: @MainActor @Sendable (MacHooFloatingSizePreset) -> CGSize

    /// Builds the live native SwiftUI content view for the requested size preset.
    public let makeContent: @MainActor @Sendable (MacHooFloatingSizePreset) -> AnyView

    /// Optional builder for auxiliary popovers or companion windows keyed by panel identifier.
    public let makeAuxiliaryPanel: (@MainActor @Sendable (String) -> AnyView?)?

    /// Optional builder for a native menu bar status item view paired with this scene.
    public let makeMenuBarLabel: (@MainActor @Sendable () -> AnyView)?

    /// Optional custom native window presenter governed by host lifecycle and session-eligibility gates.
    ///
    /// Hosts must never invoke this builder when windows are disabled (such as headless tests) and
    /// must call `dismiss(preservePlacement:immediate:)` on display sleep, screen lock, or teardown.
    public let makeWindowPresenter: (@MainActor @Sendable () -> any MacHooNativeWindowPresenter)?

    // MARK: - Lifecycle

    /// Creates a native floating scene descriptor backed by SwiftUI/AppKit builders.
    ///
    /// - Parameters:
    ///   - id: Plugin-local scene identifier (`1...128` characters).
    ///   - pluginID: Owning reverse-DNS plugin identifier.
    ///   - title: Accessible scene title.
    ///   - supportedPresets: Size presets supported by the view hierarchy; defaults to `[.compact, .medium, .large]`.
    ///   - defaultPreset: Initial preset; defaults to `.medium`.
    ///   - floatingPolicy: Host window behavior policy.
    ///   - handoffPolicy: Optional host surface handoff policy; defaults to `nil`.
    ///   - sizeForPreset: Closure computing nominal card dimensions for each preset.
    ///   - makeContent: SwiftUI view builder producing the card root for a preset.
    ///   - makeAuxiliaryPanel: Optional builder for auxiliary popovers or windows by identifier.
    ///   - makeMenuBarLabel: Optional builder for a native menu bar label view.
    ///   - makeWindowPresenter: Optional builder returning a host-governed custom window presenter.
    public init<Content: View>(
        id: String,
        pluginID: String,
        title: String,
        supportedPresets: [MacHooFloatingSizePreset] = [.compact, .medium, .large],
        defaultPreset: MacHooFloatingSizePreset = .medium,
        floatingPolicy: MacHooFloatingSurfacePolicy = MacHooFloatingSurfacePolicy(),
        handoffPolicy: MacHooSurfaceHandoffPolicy? = nil,
        sizeForPreset: @escaping @MainActor @Sendable (MacHooFloatingSizePreset) -> CGSize = Self.defaultSize(for:),
        @ViewBuilder content: @escaping @MainActor @Sendable (MacHooFloatingSizePreset) -> Content,
        makeAuxiliaryPanel: (@MainActor @Sendable (String) -> AnyView?)? = nil,
        makeMenuBarLabel: (@MainActor @Sendable () -> AnyView)? = nil,
        makeWindowPresenter: (@MainActor @Sendable () -> any MacHooNativeWindowPresenter)? = nil
    ) {

        let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedID = trimmedID.isEmpty ? "default" : String(trimmedID.prefix(128))

        // Preserve declared order while removing duplicates so hosts never receive conflicting preset sets.
        var dedupedPresets: [MacHooFloatingSizePreset] = []
        for preset in supportedPresets where !dedupedPresets.contains(preset) {

            dedupedPresets.append(preset)

        }
        let resolvedPresets = dedupedPresets.isEmpty ? [defaultPreset] : dedupedPresets
        let resolvedDefault = resolvedPresets.contains(defaultPreset) ? defaultPreset : resolvedPresets[0]
        let syncedActive    = resolvedPresets.contains(floatingPolicy.activeSizePreset)
            ? floatingPolicy.activeSizePreset
            : resolvedDefault
        let syncedPolicy = MacHooFloatingSurfacePolicy(
            isDraggable: floatingPolicy.isDraggable,
            supportedSizePresets: resolvedPresets,
            activeSizePreset: syncedActive,
            allowsEdgeStash: floatingPolicy.allowsEdgeStash,
            stashSide: floatingPolicy.stashSide,
            preservesPositionOnUpdate: floatingPolicy.preservesPositionOnUpdate,
            hitTestVisibleCardOnly: floatingPolicy.hitTestVisibleCardOnly,
            anchorDialogsToVisualCard: floatingPolicy.anchorDialogsToVisualCard,
            windowLevel: floatingPolicy.windowLevel,
            allowsHoverElevation: floatingPolicy.allowsHoverElevation,
            allowsPinchResize: floatingPolicy.allowsPinchResize,
            fullScreenAuxiliary: floatingPolicy.fullScreenAuxiliary,
            desktopBackdrop: floatingPolicy.desktopBackdrop
        )

        self.id                  = normalizedID
        self.pluginID            = pluginID
        self.title               = title
        self.supportedPresets    = resolvedPresets
        self.defaultPreset       = resolvedDefault
        self.floatingPolicy      = syncedPolicy
        self.handoffPolicy       = handoffPolicy
        self.sizeForPreset       = { preset in
            let candidate = sizeForPreset(preset)
            guard candidate.width.isFinite, candidate.height.isFinite,
                  candidate.width > 0, candidate.height > 0 else {

                return Self.defaultSize(for: preset)

            }
            return candidate
        }
        self.makeContent         = { preset in AnyView(content(preset)) }
        self.makeAuxiliaryPanel  = makeAuxiliaryPanel
        self.makeMenuBarLabel    = makeMenuBarLabel
        self.makeWindowPresenter = makeWindowPresenter

    }

    /// Returns conservative default card dimensions when a scene omits a custom size table.
    @MainActor
    public static func defaultSize(for preset: MacHooFloatingSizePreset) -> CGSize {

        switch preset {
        case .compact: CGSize(width: 264, height: 92)
        case .medium:  CGSize(width: 348, height: 208)
        case .large:   CGSize(width: 420, height: 448)
        }

    }

}
