import AppKit
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import MacHooSDK

/// Result produced by `MacHooSnapshotRenderer` for automated visual and camera-cutout QA.
public struct MacHooSnapshotArtifact: Sendable {

    public let pngData: Data
    public let pixelWidth: Int
    public let pixelHeight: Int
    public let scale: CGFloat
    public let image: CGImage

    /// Writes `pngData` atomically to `url`.
    public func writePNG(to url: URL) throws {

        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try pngData.write(to: url, options: .atomic)

    }

}

/// Offscreen 2× SwiftUI snapshot renderer for verifying plugin layouts on hardware notch
/// and pill camera cutout surfaces without launching a host application.
@MainActor
public enum MacHooSnapshotRenderer {

    /// Renders `view` at `scale` (default 2×) inside a dark notch/island backdrop and encodes PNG bytes.
    public static func render<Content: View>(
        _ view: Content,
        size: CGSize,
        environment: HostEnvironmentInfo = .default,
        scale: CGFloat = 2
    ) throws -> MacHooSnapshotArtifact {

        let hosted = view
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(Color.black)
            .environment(\.macHooEnvironment, environment)
            .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: hosted)
        renderer.scale = scale

        guard let cgImage = renderer.cgImage else {

            throw MacHooError.invalidWirePayload(reason: "ImageRenderer produced no CGImage.")

        }

        let mutable = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutable as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {

            throw MacHooError.invalidWirePayload(reason: "Failed to initialize PNG destination.")

        }

        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {

            throw MacHooError.invalidWirePayload(reason: "Failed to finalize PNG image.")

        }

        return MacHooSnapshotArtifact(
            pngData: mutable as Data,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            scale: scale,
            image: cgImage
        )

    }

    /// Checks whether every pixel inside the top-center `cameraCutout` keepout zone matches the pure black
    /// background, proving no plugin text, icon, or control intrudes into the physical camera dead zone.
    public static func isCameraKeepoutClear(
        in artifact: MacHooSnapshotArtifact,
        surfaceWidth: CGFloat,
        cutout: CameraCutoutMetrics
    ) -> Bool {

        guard cutout.isPresent else { return true }

        let cg = artifact.image
        let width  = cg.width
        let height = cg.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: bytesPerRow * height)

        guard let context = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {

            return false

        }

        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        let keepoutWidthPx = Int((CGFloat(cutout.keepoutWidth) * artifact.scale).rounded())
        let keepoutTopPx   = Int((CGFloat(cutout.topInset) * artifact.scale).rounded())
        let keepoutBotPx   = min(height, Int((CGFloat(cutout.minimumBelowCameraOffset) * artifact.scale).rounded()))
        let centerX        = Int((surfaceWidth * artifact.scale / 2).rounded())
        let minX           = max(0, centerX - keepoutWidthPx / 2)
        let maxX           = min(width, centerX + keepoutWidthPx / 2)

        guard minX < maxX, keepoutTopPx < keepoutBotPx else { return true }

        for y in keepoutTopPx..<keepoutBotPx {

            for x in minX..<maxX {

                let offset = y * bytesPerRow + x * 4
                let r = pixels[offset]
                let g = pixels[offset + 1]
                let b = pixels[offset + 2]
                // Any non-black luminance pixel inside the camera keepout indicates overlap.
                if r > 8 || g > 8 || b > 8 {

                    return false

                }

            }

        }

        return true

    }

}
