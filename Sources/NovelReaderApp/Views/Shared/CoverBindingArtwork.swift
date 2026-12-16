import CoreGraphics
import Foundation

/// A text-free, flat print. The shelf adds the cloth texture and fold lighting.
nonisolated struct CoverBindingArtwork: Sendable {
    let strip: CGImage
    let ink: CGColor
    let accent: CGColor
    let usesArtwork: Bool

    private typealias RGB = SIMD3<Float>
    private static let width = 160, height = 240
    private static let bitmap = CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue

    static func make(from image: CGImage) -> CoverBindingArtwork? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space, bitmapInfo: bitmap),
              let data = context.data else { return nil }
        let scale = max(CGFloat(width) / CGFloat(image.width), CGFloat(height) / CGFloat(image.height))
        let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
        context.setFillColor(red: 0.97, green: 0.96, blue: 0.93, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .medium
        // An unflipped bitmap draw preserves the source's top-first scanline order.
        context.draw(image, in: CGRect(x: (CGFloat(width) - w) / 2, y: (CGFloat(height) - h) / 2,
                                       width: w, height: h))
        return withExtendedLifetime(context) {
            let bytes = data.assumingMemoryBound(to: UInt8.self)
            func pixel(_ x: Int, _ y: Int) -> RGB {
                let i = (y * width + x) * 4
                return RGB(Float(bytes[i]), Float(bytes[i+1]), Float(bytes[i+2])) / 255
            }

            // Collapse the margin to one colour per line. No faces or lettering can be reflected.
            var rows = [RGB]()
            var margins = [RGB]()
            var fields = [RGB]()
            var edges = 0
            for y in 0..<height {
                var row = RGB.zero
                var margin = RGB.zero
                for x in 0..<20 {
                    let color = pixel(x, y)
                    if x < 2 { row += color }
                    if x < 14 { margin += color }
                    if distance(color, pixel(x + 1, y)) > 0.14 ||
                        (y > 0 && distance(color, pixel(x, y - 1)) > 0.14) { edges += 1 }
                }
                let edge = row / 2
                rows.append(edge)
                margins.append(margin / 14)
                // A narrow dark frame can hide an otherwise uniform block of
                // colour (a wall, water or sky). Carry that colour out from
                // the fold only when a broad swath of the cover agrees.
                let middle = pixel(width / 2, y)
                var field = RGB.zero
                var matches = 0
                for x in stride(from: 28, through: 140, by: 4) {
                    let sample = pixel(x, y)
                    if distance(sample, middle) < 0.12 {
                        field += sample
                        matches += 1
                    }
                }
                fields.append(matches >= 18 ? field / Float(matches) : edge)
            }
            let cloth = rows[12..<132].reduce(.zero, +) / 120
            let detailed = edges < height * 3
            let lightInk = luminance(cloth) < 0.18
            let ink = lightInk ? RGB(1, 0.965, 0.88) : cloth * 0.13
            var accent = ink, best: Float = 0
            for y in stride(from: 2, to: height, by: 4) {
                for x in stride(from: 2, to: width, by: 4) {
                    let color = pixel(x, y)
                    let score = (color.max() - color.min()) * distance(color, cloth)
                    if score > best && contrast(color, cloth) >= 3 {
                        accent = color
                        best = score
                    }
                }
            }
            guard let strip = render(rows: rows, margins: margins, fields: fields,
                                     cloth: cloth, ink: ink, detailed: detailed, space: space)
            else { return nil }
            return Self(strip: strip, ink: cgColor(ink), accent: cgColor(accent), usesArtwork: detailed)
        }
    }

    private static func render(rows: [RGB], margins: [RGB], fields: [RGB], cloth: RGB, ink: RGB, detailed: Bool,
                               space: CGColorSpace) -> CGImage? {
        let w = 62, h = 400
        guard let output = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                     bytesPerRow: w * 4, space: space, bitmapInfo: bitmap),
              let bytes = output.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        func row(_ index: Int) -> RGB { rows[min(height - 1, max(0, index))] }
        let base = legible(cloth, against: ink)
        for y in 0..<h {
            let t = Float(y) / Float(h - 1)
            let index = t * Float(height - 1)
            let center = Int(index)
            let sum = (-6...6).reduce(RGB.zero) { $0 + row(center + $1) }
            let smooth = (sum + (row(center + 7) - row(center - 6)) * (index - Float(center))) / 13
            let title = detailed ? legible(mix(cloth, smooth, 0.8), against: ink) : base
            let lower = min(1, max(0, (t - 0.61) / 0.065))
            let field = (-3...3).reduce(RGB.zero) { $0 + fields[min(height - 1, max(0, center + $1))] } / 7
            // Only borrow the interior for a strong colour change. Preserve
            // the sharp layers in monochrome landscapes instead of blurring
            // every horizon into the average of the full cover.
            let saturationGain = (field.max() - field.min()) - (smooth.max() - smooth.min())
            let tint = min(1, max(0, (saturationGain - 0.07) * 6))
            for x in 0..<w {
                let u = Float(x) / Float(w - 1)
                var color = title
                if detailed && (lower > 0 || u > 0.83) {
                    // Keep the seam registered. Gently vary the contours away from the fold.
                    let inset = 1 - u
                    let offset = inset * (4.1 * sin(index * 0.102 + 5 * inset) + 1.9 * sin(9 * inset)
                        + 0.5 * sin(38 * inset + index * 0.13))
                    let position = min(Float(height - 1), max(0, index + offset))
                    let n = Int(position)
                    let edge = mix(row(n), row(n + 1), position - Float(n))
                    // Taper narrow highlights rather than stretching a small
                    // white detail into a stripe across the entire binding.
                    let broad = mix(margins[n], margins[min(n + 1, height - 1)], position - Float(n))
                    let band = mix(edge, broad, min(0.88, 2.1 * inset))
                    let seam = max(0, (u - 0.83) / 0.17)
                    let continuation = mix(band, field, min(0.84, 2.4 * inset) * lower * tint)
                    color = mix(title, continuation, max(lower, seam))
                }
                let i = (y * w + x) * 4
                bytes[i] = UInt8(clamping: Int(color.x * 255))
                bytes[i+1] = UInt8(clamping: Int(color.y * 255))
                bytes[i+2] = UInt8(clamping: Int(color.z * 255))
                bytes[i+3] = 255
            }
        }
        return output.makeImage()
    }

    private static func legible(_ color: RGB, against ink: RGB) -> RGB {
        let target = ink.x > 0.5 ? RGB.zero : RGB(repeating: 1)
        guard contrast(color, ink) < 5.6 else { return color }
        // Find the smallest tint adjustment to avoid visible steps in smooth skies.
        var low: Float = 0, high: Float = 1
        for _ in 0..<9 {
            let amount = (low + high) * 0.5
            if contrast(mix(color, target, amount), ink) < 5.6 { low = amount }
            else { high = amount }
        }
        return mix(color, target, high)
    }

    private static func contrast(_ a: RGB, _ b: RGB) -> Float {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private static func luminance(_ color: RGB) -> Float {
        func linear(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(color.x) + 0.7152 * linear(color.y) + 0.0722 * linear(color.z)
    }

    private static func mix(_ a: RGB, _ b: RGB, _ t: Float) -> RGB { a + (b - a) * t }
    private static func distance(_ a: RGB, _ b: RGB) -> Float { max((a - b).max(), (b - a).max()) }
    private static func cgColor(_ c: RGB) -> CGColor {
        CGColor(srgbRed: CGFloat(c.x), green: CGFloat(c.y), blue: CGFloat(c.z), alpha: 1)
    }
}
