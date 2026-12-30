import SwiftUI
import MacHooSDK

/// Lightweight, open-source SwiftUI preview container for Xcode `#Preview` canvases and standalone
/// plugin simulators. Renders a hardware notch or pill camera cutout guide without host internals.
public struct MacHooNotchPreview<Content: View>: View {

    private let surfaceKind: NotchSurfaceKind
    private let tier: NotchPresentationTier
    private let showCameraGuide: Bool
    private let prefersReducedMotion: Bool
    private let content: () -> Content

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

    private var cutout: CameraCutoutMetrics {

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

    public var body: some View {

        let env = HostEnvironmentInfo(
            surfaceKind: surfaceKind,
            cameraCutout: cutout,
            prefersReducedMotion: prefersReducedMotion,
            appearance: .dark
        )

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
            .allowsHitTesting(false)

        } else {

            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(Color.orange.opacity(0.85), style: StrokeStyle(lineWidth: 0.75, dash: [3, 2]))
                .frame(width: 185, height: 32)
                .allowsHitTesting(false)

        }

    }

}
