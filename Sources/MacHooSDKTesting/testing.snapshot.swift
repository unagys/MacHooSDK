import AppKit
import CoreGraphics
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import MacHooSDK

/// Encapsulates an offscreen rasterized snapshot and its encoded PNG data for automated visual QA.
public struct MacHooSnapshotArtifact: Sendable {

    // MARK: - Properties

    /// Encoded PNG byte representation of `image`.
    public let pngData: Data

    /// Rasterized image width in physical pixels.
    public let pixelWidth: Int

    /// Rasterized image height in physical pixels.
    public let pixelHeight: Int

    /// Backing scale factor used when rendering the snapshot.
    public let scale: CGFloat

    /// Rasterized `CGImage` captured from the rendered SwiftUI view hierarchy.
    public let image: CGImage

    // MARK: - Persistence

    /// Writes `pngData` atomically to `url`, creating intermediate parent directories if needed.
    ///
    /// - Parameters:
    ///   - url: Destination file URL for the PNG output.
    ///
    /// - Throws: Any filesystem error thrown while creating directories or writing bytes.
    public func writePNG(to url: URL) throws {

        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try pngData.write(to: url, options: .atomic)

    }

}

/// Renders SwiftUI views offscreen and verifies camera-cutout keepout compliance without launching a host.
@MainActor
public enum MacHooSnapshotRenderer {

    // MARK: - Rendering

    /// Renders `view` on a pure black dark-mode backdrop and returns a PNG-encoded `MacHooSnapshotArtifact`.
    ///
    /// - Parameters:
    ///   - view: SwiftUI view hierarchy to rasterize.
    ///   - size: Logical surface bounds in points.
    ///   - environment: Simulated display and cutout metadata injected via `\.macHooEnvironment`.
    ///   - scale: Backing pixel scale factor (defaults to `2`).
    ///
    /// - Returns: A `MacHooSnapshotArtifact` containing both the `CGImage` and PNG bytes.
    ///
    /// - Throws: `MacHooError.invalidWirePayload` if `ImageRenderer` yields `nil` or ImageIO fails
    ///   to finalize the PNG destination.
    public static func render<Content: View>(
        _ view: Content,
        size: CGSize,
        environment: HostEnvironmentInfo = .default,
        scale: CGFloat = 2
    ) throws -> MacHooSnapshotArtifact {

        // Pure black backdrop + forced dark colorScheme gives `isCameraKeepoutClear` a known
        // zero-luminance floor to scan against.
        let hosted = view
            .frame(width: size.width, height: size.height, alignment: .top)
            .background(Color.black)
            .environment(\.macHooEnvironment, environment)
            .environment(\.colorScheme, .dark)

        // WARNING: `ImageRenderer` only rasterizes native SwiftUI primitives — `NSViewRepresentable`
        // subtrees render empty, and zero-area frames make `cgImage` quietly return `nil`.
        let renderer = ImageRenderer(content: hosted)
        renderer.scale = scale

        guard let cgImage = renderer.cgImage else {

            throw MacHooError.invalidWirePayload(reason: "ImageRenderer produced no CGImage.")

        }

        // Encode directly via ImageIO instead of round-tripping through `NSBitmapImageRep` so
        // AppKit display-profile conversions never shift pixel values before PNG serialization.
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

    // MARK: - Camera Cutout Verification

    /// Verifies that every pixel inside the top-center camera keepout zone matches the black backdrop.
    ///
    /// Returns `true` immediately when `cutout.isPresent` is `false` or when the projected pixel
    /// region is empty.
    ///
    /// - Parameters:
    ///   - artifact: Rendered snapshot produced by `render(_:size:environment:scale:)`.
    ///   - surfaceWidth: Logical width of the rendered surface in points used to locate the horizontal center.
    ///   - cutout: Physical camera cutout metrics defining the protected keepout rectangle.
    ///
    /// - Returns: `true` if no visible pixels intrude into the camera keepout zone; otherwise `false`.
    public static func isCameraKeepoutClear(
        in artifact: MacHooSnapshotArtifact,
        surfaceWidth: CGFloat,
        cutout: CameraCutoutMetrics
    ) -> Bool {

        firstCameraCollisionPixel(in: artifact, surfaceWidth: surfaceWidth, cutout: cutout) == nil

    }

    /// Asserts that `artifact` has zero visible pixels intruding into the top-center camera keepout rectangle,
    /// throwing a descriptive `MacHooError` naming the first colliding pixel coordinate for CI snapshot gates.
    ///
    /// - Parameters:
    ///   - artifact: Rendered snapshot produced by `render(_:size:environment:scale:)`.
    ///   - surfaceWidth: Logical width of the rendered surface in points.
    ///   - cutout: Physical camera cutout metrics; defaults to `.standardPill`.
    ///
    /// - Throws: `MacHooError.invalidWirePayload(reason:)` when any non-black pixel enters the protected keepout zone.
    public static func assertCameraKeepoutClearance(
        in artifact: MacHooSnapshotArtifact,
        surfaceWidth: CGFloat,
        cutout: CameraCutoutMetrics = .standardPill
    ) throws(MacHooError) {

        if let collision = firstCameraCollisionPixel(in: artifact, surfaceWidth: surfaceWidth, cutout: cutout) {

            throw .invalidWirePayload(
                reason: "Camera cutout collision detected at pixel (\(collision.x), \(collision.y)) inside \(cutout.keepoutWidth)x\(cutout.height)pt keepout zone."
            )

        }

    }

    private static func firstCameraCollisionPixel(
        in artifact: MacHooSnapshotArtifact,
        surfaceWidth: CGFloat,
        cutout: CameraCutoutMetrics
    ) -> (x: Int, y: Int)? {

        guard cutout.isPresent else { return nil }

        let cg = artifact.image
        let width  = cg.width
        let height = cg.height
        // Tightly packed 4-byte RGBA rows (no alignment padding) keep `y * bytesPerRow + x * 4` exact.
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

            return (0, 0)

        }

        // HERE BE DRAGONS: `CGContext` user space is bottom-left, yet `context.draw(_:in:)` blits
        // `cg` upright so backing memory row `0` (`pixels[0]`) is the TOP scanline of the image.
        // That is why scanning `y` in `keepoutTopPx..<keepoutBotPx` checks the top-center camera
        // pill rather than the bottom edge. Do not "fix" this with a manual Y-flip.
        context.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        let keepoutWidthPx = Int((CGFloat(cutout.keepoutWidth) * artifact.scale).rounded())
        let keepoutTopPx   = Int((CGFloat(cutout.topInset) * artifact.scale).rounded())
        let keepoutBotPx   = min(height, Int((CGFloat(cutout.minimumBelowCameraOffset) * artifact.scale).rounded()))
        let centerX        = Int((surfaceWidth * artifact.scale / 2).rounded())
        let minX           = max(0, centerX - keepoutWidthPx / 2)
        let maxX           = min(width, centerX + keepoutWidthPx / 2)

        guard minX < maxX, keepoutTopPx < keepoutBotPx else { return nil }

        for y in keepoutTopPx..<keepoutBotPx {

            for x in minX..<maxX {

                let offset = y * bytesPerRow + x * 4
                let r = pixels[offset]
                let g = pixels[offset + 1]
                let b = pixels[offset + 2]
                // 8/255 (~3%) ceiling absorbs subpixel antialiasing fringes and sRGB-to-DeviceRGB
                // rounding noise near pure black while catching any text, icon, or stroke overlap.
                if r > 8 || g > 8 || b > 8 {

                    return (x, y)

                }

            }

        }

        return nil

    }

}
