import PDFKit

/// A conservative colour probe for a single, unrotated page. The bitmap belongs
/// to this instance only. No encoded image, file or network representation.
@MainActor
final class PDFPageAppearance {
    private let bitmap: CGContext
    private let crop: CGRect
    private let scale: CGFloat
    private let annotations: [CGRect]
    private typealias RGB = SIMD3<Int>

    init?(page: PDFPage) {
        guard page.rotation == 0, let source = page.pageRef, source.rotationAngle == 0 else { return nil }
        let box = page.bounds(for: .cropBox)
        guard !box.isNull, !box.isInfinite, abs(box.minX) <= 100_000, abs(box.minY) <= 100_000,
              (16...2048).contains(box.width), (16...2048).contains(box.height),
              page.annotations.count <= 512 else { return nil }
        // At most 2048² RGBA pixels (16 MiB). Never downsample below 1 px/pt.
        let factor = min(2, 2048 / max(box.width, box.height))
        let width = Int(ceil(box.width * factor))
        let height = Int(ceil(box.height * factor))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue |
                                          CGBitmapInfo.byteOrder32Big.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: factor, y: factor)
        context.translateBy(x: -box.minX, y: -box.minY)
        context.clip(to: box)
        context.drawPDFPage(source)
        bitmap = context
        crop = box
        scale = factor
        annotations = page.annotations.map(\.bounds)
    }

    private struct Region {
        let x: Range<Int>
        let y: Range<Int>
        let bytes: UnsafePointer<UInt8>
        let stride: Int

        func pixel(_ x: Int, _ y: Int) -> RGB {
            let p = bytes + y * stride + x * 4
            return RGB(Int(p[0]), Int(p[1]), Int(p[2]))
        }
    }

    private func region(_ rect: CGRect, padding: Int) -> Region? {
        guard rect.origin.x.isFinite, rect.origin.y.isFinite, rect.width.isFinite, rect.height.isFinite,
              rect.size.width > 0, rect.size.height > 0, !rect.isNull, !rect.isInfinite,
              crop.contains(rect), !annotations.contains(where: { $0.intersects(rect.insetBy(dx: -1, dy: -1)) }),
              let data = bitmap.data else { return nil }
        // PDF coordinates grow upward, bitmap memory starts on the top scanline.
        let left = Int(floor((rect.minX - crop.minX) * scale))
        let right = Int(ceil((rect.maxX - crop.minX) * scale))
        let top = bitmap.height - Int(ceil((rect.maxY - crop.minY) * scale))
        let bottom = bitmap.height - Int(floor((rect.minY - crop.minY) * scale))
        guard left >= padding, top >= padding, right <= bitmap.width - padding, bottom <= bitmap.height - padding,
              left < right, top < bottom, (right - left) * (bottom - top) <= 320_000 else { return nil }
        return Region(x: left..<right, y: top..<bottom, bytes: UnsafePointer(data.assumingMemoryBound(to: UInt8.self)),
                      stride: bitmap.bytesPerRow)
    }

    func isBlank(_ bounds: CGRect) -> Bool {
        defer { withExtendedLifetime(bitmap) {} }
        guard let area = region(bounds, padding: 0) else { return false }
        let first = area.pixel(area.x.lowerBound, area.y.lowerBound)
        for y in area.y {
            for x in area.x where area.pixel(x, y) != first { return false }
        }
        return true
    }

    private func distance(_ a: RGB, _ b: RGB) -> Int {
        max(abs(a.x - b.x), abs(a.y - b.y), abs(a.z - b.z))
    }

    private func color(_ rgb: RGB) -> CGColor {
        CGColor(srgbRed: CGFloat(rgb.x) / 255, green: CGFloat(rgb.y) / 255,
                blue: CGFloat(rgb.z) / 255, alpha: 1)
    }

    func colors(for bounds: CGRect) -> (paper: CGColor, ink: CGColor)? {
        sample(bounds, scan: false)
    }

    /// Pass the exact intended cover rectangle, including padding around the OCR box.
    func scanColors(for bounds: CGRect) -> (paper: CGColor, ink: CGColor)? {
        sample(bounds, scan: true)
    }

    func isScanBlank(_ bounds: CGRect) -> Bool {
        defer { withExtendedLifetime(bitmap) {} }
        guard let area = region(bounds, padding: 0) else { return false }
        let paper = area.pixel(area.x.lowerBound, area.y.lowerBound)
        guard isLightPaper(paper) else { return false }
        for y in area.y {
            for x in area.x where distance(area.pixel(x, y), paper) > 6 { return false }
        }
        return true
    }

    private func isLightPaper(_ pixel: RGB) -> Bool {
        pixel.min() >= 205 && pixel.max() - pixel.min() <= 32
    }

    private func sample(_ bounds: CGRect, scan: Bool) -> (paper: CGColor, ink: CGColor)? {
        defer { withExtendedLifetime(bitmap) {} }
        let margin = Int(ceil(scale))
        guard let area = region(bounds, padding: margin), area.y.count >= 7, area.x.count >= 5 else { return nil }
        let left = area.x.lowerBound - margin, right = area.x.upperBound + margin
        let top = area.y.lowerBound - margin, bottom = area.y.upperBound + margin
        let paper = area.pixel(left, top)
        if scan && !isLightPaper(paper) { return nil }
        let tolerance = scan ? 6 : 0
        // Require an uninterrupted ring of paper. Never paint across
        // a neighboring glyph, a border, a gradient or a change in background.
        for y in top..<bottom {
            if area.y.contains(y) {
                for x in left..<area.x.lowerBound where distance(area.pixel(x, y), paper) > tolerance { return nil }
                for x in area.x.upperBound..<right where distance(area.pixel(x, y), paper) > tolerance { return nil }
            } else {
                for x in left..<right where distance(area.pixel(x, y), paper) > tolerance { return nil }
            }
        }

        var ink = paper
        var contrast = 0
        var marked = 0
        var runs = [Int](repeating: 0, count: area.x.count)
        var strokes = 0
        for y in area.y {
            var run = 0
            for x in area.x {
                let pixel = area.pixel(x, y)
                let delta = distance(pixel, paper)
                let column = x - area.x.lowerBound
                if scan && pixel.max() > paper.max() + tolerance { return nil }
                if delta <= max(3, tolerance) {
                    run = 0
                    runs[column] = 0
                    continue
                }
                if scan && pixel.max() - pixel.min() > 38 { return nil }
                if delta > contrast { contrast = delta; ink = pixel }
                if run == 0 { strokes += 1 }
                marked += 1
                run += 1
                runs[column] += 1
                // Long uninterrupted bars and nearly full-height strokes are
                // unsafe even when the rule has the same colour as the text.
                if run >= min(area.y.count * 2, area.x.count * 9 / 10) ||
                    runs[column] >= area.y.count * 9 / 10 { return nil }
            }
        }
        guard contrast >= (scan ? 95 : 56), marked >= 8, marked * 2 < area.x.count * area.y.count,
              strokes >= area.y.count else { return nil }

        // Antialiased glyphs should be mixtures of just paper and a single ink.
        // Reject multicolour illustrations and mixed ink instead of averaging.
        let vector = ink &- paper
        let channel = (0..<3).max { abs(vector[$0]) < abs(vector[$1]) } ?? 0
        for y in area.y {
            for x in area.x {
                let pixel = area.pixel(x, y)
                if distance(pixel, paper) <= tolerance || pixel == ink { continue }
                let offset = pixel &- paper
                let amount = offset[channel]
                guard amount * vector[channel] >= 0 else { return nil }
                for i in 0..<3 where abs(offset[i] * vector[channel] - amount * vector[i]) > (scan ? 8 : 5) * contrast {
                    return nil
                }
            }
        }
        return (color(paper), color(ink))
    }
}
