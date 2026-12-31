import SwiftUI
import MacHooSDK

/// Renders a standalone SwiftUI preview shell styled as a hardware notch or Dynamic Island surface.
///
/// Injects a matching `HostEnvironmentInfo` into `content` and optionally overlays an orange
/// camera-cutout guide for Xcode `#Preview` canvases and standalone simulator sessions.
public struct MacHooNotchPreview<Content: View>: View {

    // MARK: - Properties

    private let surfaceKind: NotchSurfaceKind
    private let tier: NotchPresentationTier
    private let showCameraGuide: Bool
    private let prefersReducedMotion: Bool
    private let content: () -> Content

    // MARK: - Lifecycle

    /// Creates a preview shell framing `content` at the geometry of the requested surface and tier.
    ///
    /// - Parameters:
    ///   - surfaceKind: Display cutout surface style simulated by the preview container.
    ///   - tier: Presentation tier determining shell dimensions and corner curvature.
    ///   - showCameraGuide: `true` to draw the non-interactive camera-cutout keepout guide overlay.
    ///   - prefersReducedMotion: `true` to advertise Reduced Motion in the injected host environment.
    ///   - content: View builder producing the plugin UI displayed inside the shell.
    public init(
        surfaceKind: NotchSurfaceKind = .dynamicIsland,
        tier: NotchPresentationTier = .banner,
        showCameraGuide: Bool = true,
        prefersReducedMotion: Bool = false,
        @ViewBuilder content: @escaping () -> Content
    ) {

        self.surfaceKind          = surfaceKind
        self.tier                 = tier
        self.showCameraGuide      = showCameraGuide
        self.prefersReducedMotion = prefersReducedMotion
        self.content              = content

    }

    // MARK: - Shell Geometry

    private var cutout: CameraCutoutMetrics {

        // Only `.dynamicIsland` carries a top-center pill cutout inside the shell bounds;
        // hardware-notch and floating layouts inspect `.none` while still getting a visual guide.
        surfaceKind == .dynamicIsland ? .standardPill : .none

    }

    private var shellSize: CGSize {

        switch (surfaceKind, tier) {
        case (.dynamicIsland, .compact):  CGSize(width: 240, height: 38)
        case (.dynamicIsland, .banner):   CGSize(width: 408, height: 84)
        case (.dynamicIsland, .expanded): CGSize(width: 420, height: 180)
        case (_, .compact):               CGSize(width: 280, height: 34)
        case (_, .banner):                CGSize(width: 432, height: 96)
        case (_, .expanded):              CGSize(width: 440, height: 196)
        }

    }

    private var cornerRadius: CGFloat {

        switch (surfaceKind, tier) {
        case (.dynamicIsland, .compact):  19
        case (.dynamicIsland, .banner):   42
        case (.dynamicIsland, .expanded): 32
        case (_, .compact):               12
        case (_, .banner):                22
        case (_, .expanded):              26
        }

    }

    // MARK: - View Body

    /// Renders the continuous-corner shell backdrop, clipped plugin content, and optional guide overlay.
    public var body: some View {

        let env = HostEnvironmentInfo(
            surfaceKind: surfaceKind,
            cameraCutout: cutout,
            prefersReducedMotion: prefersReducedMotion,
            appearance: .dark
        )

        // Top alignment anchors both plugin content and `cameraGuideOverlay` to `y = 0` so
        // `CameraCutoutMetrics.topInset` lines up identically with `MacHooSnapshotRenderer`.
        ZStack(alignment: .top) {

            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color.black)
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                )

            content()
                .frame(width: shellSize.width, height: shellSize.height, alignment: .top)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))

            if showCameraGuide {

                cameraGuideOverlay

            }

        }
        .frame(width: shellSize.width, height: shellSize.height)
        .padding(24)
        .background(Color(white: 0.14))
        .environment(\.macHooEnvironment, env)
        .environment(\.colorScheme, .dark)

    }

    // MARK: - Private Views

    @ViewBuilder
    private var cameraGuideOverlay: some View {

        if surfaceKind == .dynamicIsland {

            ZStack {

                Capsule(style: .continuous)
                    .fill(Color.orange.opacity(0.18))
                    .overlay(Capsule(style: .continuous).stroke(Color.orange.opacity(0.9), lineWidth: 0.75))
                    .frame(width: cutout.width, height: cutout.height)

                Capsule(style: .continuous)
                    .stroke(Color.orange.opacity(0.85), style: StrokeStyle(lineWidth: 0.75, dash: [3, 2]))
                    .frame(width: cutout.keepoutWidth, height: cutout.height)

            }
            .padding(.top, cutout.topInset)
            // Keep guide overlays pass-through so interactive preview buttons underneath still click.
            .allowsHitTesting(false)

        } else {

            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.orange.opacity(0.85), style: StrokeStyle(lineWidth: 0.75, dash: [3, 2]))
                .frame(width: 185, height: 32)
                .allowsHitTesting(false)

        }

    }

}
