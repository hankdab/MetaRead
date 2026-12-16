import CoreGraphics
import XCTest
@testable import NovelReaderApp

final class CoverBindingArtworkTests: XCTestCase {
    private typealias Pixel = (UInt8, UInt8, UInt8)

    private func binding(width: Int = 160, height: Int = 240,
                         _ pixel: (Int, Int) -> Pixel) throws -> CoverBindingArtwork {
        var bytes = [UInt8]()
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = pixel(x, y)
                bytes.append(contentsOf: [r, g, b, 255])
            }
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
        let image = try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: 8,
            bitsPerPixel: 32, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        return try XCTUnwrap(CoverBindingArtwork.make(from: image))
    }

    private func sample(_ image: CGImage, x: Int, y: Int) throws -> [CGFloat] {
        let data = try XCTUnwrap(image.dataProvider?.data)
        let i = y * image.bytesPerRow + x * 4
        return (0..<3).map { CGFloat(CFDataGetBytePtr(data)[i + $0]) / 255 }
    }

    func testWideCoverUsesVisibleLeftEdgeWithTopFirstSeamOnRight() throws {
        let binding = try binding(width: 320) { x, y in
            if x < 80 || x >= 100 { return (0, 255, 0) }
            return y < 180 ? (255, 0, 0) : (0, 0, 255)
        }
        XCTAssertTrue(binding.usesArtwork)
        let strip = binding.strip
        XCTAssertEqual(CGFloat(strip.width) / CGFloat(strip.height), 0.155, accuracy: 0.001)
        let top = try sample(strip, x: strip.width - 1, y: 10)
        let bottom = try sample(strip, x: strip.width - 1, y: strip.height - 10)
        XCTAssertGreaterThan(top[0], 0.95)
        XCTAssertGreaterThan(bottom[2], 0.95)
    }

    func testTallCoverCropsBothEndsAndFindsContrastingAccent() throws {
        let binding = try binding(height: 480) { x, y in
            if y < 120 || y >= 360 { return (255, 0, 0) }
            return x < 120 ? (0, 40, 50) : (255, 206, 20)
        }
        for y in [3, binding.strip.height - 4] {
            XCTAssertLessThan(try sample(binding.strip, x: binding.strip.width - 1, y: y)[0], 0.05)
        }
        let accent = try XCTUnwrap(binding.accent.components)
        XCTAssertGreaterThan(accent[0], 0.95)
        XCTAssertLessThan(accent[2], 0.1)
    }

    func testBusyMarginFallsBackToSolidCloth() throws {
        let binding = try binding { x, y in
            (x / 3 + y / 3).isMultiple(of: 2) ? (255, 240, 200) : (10, 10, 10)
        }
        XCTAssertFalse(binding.usesArtwork)
        XCTAssertEqual(try sample(binding.strip, x: 0, y: 15),
                       try sample(binding.strip, x: 59, y: 369))
    }

    func testDarkBorderDoesNotHideAUniformRedWall() throws {
        let binding = try binding { x, y in
            if y < 148 { return (248, 236, 205) }
            return x < 32 ? (45, 27, 20) : (200, 53, 29)
        }
        let seam = try sample(binding.strip, x: binding.strip.width - 1, y: 348)
        let outer = try sample(binding.strip, x: 8, y: 348)
        XCTAssertLessThan(seam[0], 0.2)
        XCTAssertGreaterThan(outer[0], 0.6)
        XCTAssertGreaterThan(outer[0], 3 * outer[1])
    }

    func testInkContrastAcrossBothDarkAndLightTitleRegions() throws {
        func luminance(_ rgb: [CGFloat]) -> CGFloat {
            let c = rgb.map { $0 <= 0.04045 ? $0 / 12.92 : pow(($0 + 0.055) / 1.055, 2.4) }
            return c[0] * 0.2126 + c[1] * 0.7152 + c[2] * 0.0722
        }
        for inverted in [true, false] {
            let binding = try binding { _, y in
                (y < 96) == inverted ? (255, 255, 255) : (0, 20, 30)
            }
            let ink = luminance(try XCTUnwrap(binding.ink.components))
            let strip = binding.strip
            for y in stride(from: 48, through: 240, by: 8) {
                for x in [11, 31, 50] {
                    let background = luminance(try sample(strip, x: x, y: y))
                    XCTAssertGreaterThan((max(background, ink) + 0.05) / (min(background, ink) + 0.05), 4.5)
                }
            }
        }
    }
}
