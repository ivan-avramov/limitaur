import AppKit
import Testing
@testable import Limitaur

@MainActor struct SPColours {
    @Test func SPTable() throws {
        _ = NSApplication.shared
        let table: [StaleStyle: [Double]] = [
            .bluePlate: [0,122,255,0.30, 10,132,255,0.50],
            .purplePlate: [175,82,222,0.30, 191,90,242,0.50],
            .yellowPlate: [255,204,0,0.40, 255,214,10,0.38],
            .orangePlate: [255,149,0,0.34, 255,159,10,0.44],
            .sepiaPlate: [150,112,62,0.42, 178,140,92,0.52],
            .orangeOutline: [255,149,0,0.08, 255,159,10,0.10],
            .orangeStripes: [255,149,0,0.12, 255,159,10,0.14],
            .greyPlate: [0,0,0,0.13, 255,255,255,0.17]
        ]
        for dark in [false, true] {
            let view = umView(1, dark, [umRanked(86)])
            view.staleSlots = [true]
            for style in StaleStyle.allCases {
                view.staleStyle = style
                let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(view.bounds.width) * 8,
                    pixelsHigh: 176, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                    colorSpaceName: .calibratedRGB, bytesPerRow: 0, bitsPerPixel: 32))
                rep.size = view.bounds.size
                view.cacheDisplay(in: view.bounds, to: rep)
                // Above the glyphs, below the outline and between the diagonal strokes.
                let pixel = try #require(umPixels(rep, NSRect(x: 16, y: 20, width: 0.125, height: 0.125)).first)
                let values = try #require(table[style])
                let i = dark ? 4 : 0
                let a = values[i + 3]
                let expected = SIMD4(values[i] / 255 * a, values[i+1] / 255 * a, values[i+2] / 255 * a, a)
                let delta = pixel - expected
                #expect((0..<4).allSatisfy { abs(delta[$0]) <= 3.0 / 255 }, "\(style) dark=\(dark) pixel=\(pixel)")
            }
        }
    }

    @Test func SPWarningFill() {
        _ = NSApplication.shared
        for dark in [false, true] {
            let view = umView(1, dark, [umRanked(86)])
            let fill = NSRect(x: 5, y: 5, width: 3, height: 10)
            let plain = umPixels(umBitmap(view), fill)
            #expect(!plain.isEmpty)
            view.staleSlots = [true]
            for style in StaleStyle.allCases {
                view.staleStyle = style
                #expect(umPixels(umBitmap(view), fill) == plain)
            }
        }
    }
}
