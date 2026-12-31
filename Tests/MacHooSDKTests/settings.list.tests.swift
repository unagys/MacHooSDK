import AppKit
import MacHooSDK
import SwiftUI
import Testing

@Suite("Settings detail list")
struct SettingsListTests {

    @MainActor
    @Test("Grouped rows match the iPad camera and fingerprint detail geometry")
    func grouped_rows() throws {

        guard #available(macOS 15.0, *) else { return }
        for dark in [true, false] {

            let card = MacHooSettingsCard {

                MacHooSettingsToggleRow("Enabled", isOn: .constant(true))
                MacHooSettingsActionRow("Record Custom Shape", disclosure: true) {}
                MacHooSettingsActionRow("Add Gesture") {}

            }
            .environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: 602)
            .fixedSize(horizontal: false, vertical: true)
            .background(MacHooSettingsTheme.canvas)

            let host = NSHostingView(rootView: card)
            host.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
            host.setFrameSize(host.fittingSize)
            host.layoutSubtreeIfNeeded()
            #expect(abs(host.bounds.height - 159) <= 1.5)

            let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / host.bounds.width
            func pixel(_ x: Int, _ y: Int) -> NSColor {

                bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) ?? .clear

            }

            // The switch is green on both appearances. Measure the actual track, including both caps.
            let middle = Int(26.5 * scale)
            let track = (Int(480 * scale)..<bitmap.pixelsWide).filter { x in
                let color = pixel(x, middle)
                return color.greenComponent - color.redComponent > 0.25
            }
            let start = try #require(track.first)
            let end = try #require(track.last)
            #expect(abs(CGFloat(end - start + 1) / scale - 63) <= 1.5)
            #expect(abs(CGFloat(bitmap.pixelsWide - end - 1) / scale - 20) <= 1.5)

            // The add action follows the disclosure and has no trailing icon.
            let blue = (Int(110 * scale)..<Int(154 * scale)).flatMap { y in
                (0..<bitmap.pixelsWide).compactMap { x -> CGPoint? in
                    let color = pixel(x, y)
                    guard color.blueComponent - color.redComponent > 0.25 else { return nil }
                    return CGPoint(x: CGFloat(x) / scale, y: CGFloat(y) / scale)
                }
            }
            let left = try #require(blue.map(\.x).min())
            let top = try #require(blue.map(\.y).min())
            let bottom = try #require(blue.map(\.y).max())
            #expect(abs(left - 20) <= 1.5)
            #expect(abs((top + bottom) / 2 - 132.5) <= 1.5)
            #expect(blue.allSatisfy { $0.x < 200 })

        }

    }

}
