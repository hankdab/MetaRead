import PDFKit
import CoreText

/// Display-only line placements in the PDF's own coordinate system. The source
/// document is never annotated, flattened, modified or saved.
struct PDFTranslationOverlay {
    enum Mode: String, CaseIterable {
        case original = "原版"
        case translated = "译版"
        case between = "行间"
    }

    struct Placement {
        let index: Int
        let frame: CGRect
        let paper: CGColor?
        let line: CTLine
        let origin: CGPoint

        func draw(in context: CGContext) {
            context.saveGState()
            defer { context.restoreGState() }
            context.clip(to: frame)
            if let paper {
                context.setFillColor(paper)
                context.fill(frame)
            }
            context.textMatrix = .identity
            context.textPosition = origin
            CTLineDraw(line, context)
        }
    }

    private(set) var translated: [Placement] = []
    private(set) var between: [Placement] = []

    @MainActor init(page: PDFPage, regions: [PDFTextRegion], translations: [String],
                    scanned: Bool = false, protected: [CGRect] = []) {
        guard regions.count == translations.count, regions.count <= 256,
              page.document?.allowsCopying == true, let sample = PDFPageAppearance(page: page) else { return }
        for (index, region) in regions.enumerated() {
            let area = region.bounds
            guard area.height >= 5, area.width > 3, area.height < 160 else { continue }
            let pad = max(1.5, min(4, area.height * 0.14))
            let frame = scanned ? area.insetBy(dx: -pad, dy: -pad) : area.insetBy(dx: -0.65, dy: -0.35)
            guard !regions.indices.contains(where: { $0 != index && regions[$0].bounds.intersects(frame) }),
                  !protected.contains(where: { $0.insetBy(dx: -0.6, dy: -0.6).intersects(frame) }),
                  let colors = scanned ? sample.scanColors(for: frame) : sample.colors(for: frame) else { continue }
            let string = translations[index]
            if let placement = Self.fit(index, string: string, frame: frame, heading: region.isHeading,
                                        ink: colors.ink, paper: colors.paper) {
                translated.append(placement)
            }

            // Only use existing blank space. A tight line, illustration, table
            // rule or annotation leaves the source untouched; a tap reveals it.
            // The anti-aliased tail of a g or y can touch the first sample
            // below PDFKit's bounds. Leave a small margin on both sides.
            let top = area.minY - (scanned ? pad + 1 : 1.5)
            let next = regions.lazy.map(\.bounds).filter {
                $0.maxY <= area.minY && $0.minX < area.maxX && $0.maxX > area.minX
            }.map(\.maxY).max() ?? page.bounds(for: .cropBox).minY
            let ideal = min(18, area.height * 0.70)
            let available = min(ideal, top - next - 1.5)
            for space in [available, ideal * 0.8] where space <= available && space >= max(6.5, ideal * 0.72) {
                let gap = CGRect(x: area.minX, y: top - space, width: area.width, height: space)
                guard !regions.contains(where: { $0.bounds.intersects(gap) }),
                      !between.contains(where: { $0.frame.intersects(gap) }),
                      !protected.contains(where: { $0.insetBy(dx: -0.6, dy: -0.6).intersects(gap) }),
                      (scanned ? sample.isScanBlank(gap.insetBy(dx: -0.5, dy: -0.4))
                               : sample.isBlank(gap.insetBy(dx: -0.5, dy: -0.4))),
                      let placement = Self.fit(index, string: string, frame: gap, heading: false,
                                               ink: colors.ink, paper: nil) else { continue }
                between.append(placement)
                break
            }
        }
    }

    static func fit(_ index: Int, string: String, frame: CGRect, heading: Bool,
                    ink: CGColor, paper: CGColor?) -> Placement? {
        guard !string.isEmpty, frame.width > 1, frame.height > 1 else { return nil }
        let size = frame.height * 0.81
        let face = heading ? "STSongti-SC-Bold" : "STSongti-SC-Regular"
        func shape(_ size: CGFloat) -> (CTLine, CGRect) {
            let font = CTFontCreateWithName(face as CFString, size, nil)
            let text = NSAttributedString(string: string, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): ink
            ])
            let line = CTLineCreateWithAttributedString(text)
            return (line, CTLineGetBoundsWithOptions(line, .useGlyphPathBounds))
        }
        var (line, box) = shape(size)
        guard !box.isEmpty, !box.isInfinite else { return nil }
        let factor = min((frame.width - 0.6) / box.width, (frame.height - 0.6) / box.height)
        if factor < 1 {
            guard factor >= 0.72, size * factor >= 5 else { return nil }
            (line, box) = shape(size * factor)
        }
        guard box.width <= frame.width, box.height <= frame.height else { return nil }
        let point = CGPoint(x: frame.minX + 0.3 - box.minX, y: frame.midY - box.midY)
        return Placement(index: index, frame: frame, paper: paper, line: line, origin: point)
    }

    func placements(_ mode: Mode) -> [Placement] {
        switch mode {
        case .translated: translated
        case .between: between
        case .original: []
        }
    }
}

/// Both panes use the same fitted page, zoom and offset. Never derive a text
/// position from the viewport height or from the length of another translation.
struct PDFPageTransform {
    let crop: CGRect
    let page: CGRect
    let scale: CGFloat
    let offset: CGSize

    init(crop: CGRect, size: CGSize, zoom: CGFloat, drag: CGSize) {
        self.crop = crop
        let fit = min(max(1, size.width - 20) / max(1, crop.width),
                      max(1, size.height - 20) / max(1, crop.height))
        scale = fit * min(5, max(1, zoom))
        let w = crop.width * scale, h = crop.height * scale
        let x = max(0, (w - size.width + 20) / 2), y = max(0, (h - size.height + 20) / 2)
        offset = CGSize(width: min(x, max(-x, drag.width)), height: min(y, max(-y, drag.height)))
        page = CGRect(x: (size.width - w) / 2 + offset.width, y: (size.height - h) / 2 + offset.height,
                      width: w, height: h)
    }

    func pagePoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: crop.minX + (point.x - page.minX) / scale,
                y: crop.minY + (page.maxY - point.y) / scale)
    }

    func screenRect(_ rect: CGRect) -> CGRect {
        CGRect(x: page.minX + (rect.minX - crop.minX) * scale,
               y: page.minY + (crop.maxY - rect.maxY) * scale,
               width: rect.width * scale, height: rect.height * scale)
    }

    func draw(_ source: CGPDFPage, in context: CGContext, placements: [PDFTranslationOverlay.Placement],
              annotations: [PDFAnnotation] = []) {
        context.saveGState()
        defer { context.restoreGState() }
        context.clip(to: page)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(page)
        context.translateBy(x: page.minX, y: page.maxY)
        context.scaleBy(x: scale, y: -scale)
        context.translateBy(x: -crop.minX, y: -crop.minY)
        context.saveGState()
        context.drawPDFPage(source)
        context.restoreGState()
        for item in placements { item.draw(in: context) }
        // CGPDFPage draws the content stream, not annotations. Paint the
        // original visible annotations last without attaching any new ones.
        for note in annotations where note.shouldDisplay {
            context.saveGState()
            note.draw(with: .cropBox, in: context)
            context.restoreGState()
        }
    }
}
