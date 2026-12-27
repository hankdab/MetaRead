import CoreText
import PDFKit
import XCTest
@testable import NovelReaderApp

@MainActor
final class PDFPageAppearanceTests: XCTestCase {
    private let warm = CGColor(srgbRed: 0.98, green: 0.94, blue: 0.82, alpha: 1)
    private let blue = CGColor(srgbRed: 0.08, green: 0.21, blue: 0.69, alpha: 1)
    private let black = CGColor(gray: 0, alpha: 1)
    private let upper = CGRect(x: 48, y: 314, width: 190, height: 24)
    private let lower = CGRect(x: 48, y: 74, width: 190, height: 24)

    private func document(width: CGFloat = 300, draw: (CGContext) throws -> Void) throws -> PDFDocument {
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: width, height: 420)
        let sink = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: sink, mediaBox: &media, nil))
        context.beginPDFPage(nil)
        try draw(context)
        context.endPDFPage()
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

    private func text(_ context: CGContext, y: CGFloat, color: CGColor) {
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
        let attr = NSAttributedString(string: "River in the morning", attributes: [
            .font: font, NSAttributedString.Key(kCTForegroundColorAttributeName as String): color
        ])
        context.textPosition = CGPoint(x: 52, y: y)
        CTLineDraw(CTLineCreateWithAttributedString(attr), context)
    }

    private func assertRGB(_ color: CGColor, _ rgb: [CGFloat], line: UInt = #line) throws {
        let parts = try XCTUnwrap(color.components)
        XCTAssertEqual(parts.count, 4, line: line)
        for (part, expected) in zip(parts, rgb) {
            XCTAssertEqual(part, expected, accuracy: 0.04, line: line)
        }
    }

    func testInterlinearTextClearsDescendersAndSkipsTightLinesAndRules() throws {
        let doc = try document { context in
            let line = CTLineCreateWithAttributedString(NSAttributedString(
                string: "Mist hung low over the river.",
                attributes: [.font: CTFontCreateWithName("Georgia" as CFString, 17, nil)]))
            for y in [350, 313, 290, 253] {
                context.textPosition = CGPoint(x: 36, y: y)
                CTLineDraw(line, context)
            }
            context.fill(CGRect(x: 30, y: 278, width: 240, height: 1))
        }
        let page = try XCTUnwrap(doc.page(at: 0))
        let rows = PDFBilingualText.regions(from: page)
        XCTAssertEqual(rows.count, 4)
        let overlay = PDFTranslationOverlay(page: page, regions: rows,
                                            translations: Array(repeating: "雾笼河面。", count: rows.count))
        XCTAssertEqual(overlay.between.map(\.index), [0, 3])
        for placement in overlay.between {
            XCTAssertFalse(rows.contains { $0.bounds.intersects(placement.frame) })
            XCTAssertLessThan(placement.frame.maxY, rows[placement.index].bounds.minY)
        }
        withExtendedLifetime(doc) {}
    }

    func testWarmPaperColoredTitleAndCropOrigin() throws {
        let doc = try document { context in
            context.setFillColor(warm)
            context.fill(CGRect(x: 0, y: 200, width: 300, height: 220))
            text(context, y: 320, color: blue)
            text(context, y: 80, color: black)
        }
        let page = try XCTUnwrap(doc.page(at: 0))
        page.setBounds(CGRect(x: 17, y: 31, width: 261, height: 370), for: .cropBox)
        let appearance = try XCTUnwrap(PDFPageAppearance(page: page))
        let heading = try XCTUnwrap(appearance.colors(for: upper))
        try assertRGB(heading.paper, [0.98, 0.94, 0.82])
        try assertRGB(heading.ink, [0.08, 0.21, 0.69])
        let body = try XCTUnwrap(appearance.colors(for: lower))
        try assertRGB(body.paper, [1, 1, 1])
        try assertRGB(body.ink, [0, 0, 0])
        XCTAssertTrue(appearance.isBlank(upper.offsetBy(dx: 0, dy: -30)))
        XCTAssertFalse(appearance.isBlank(upper))
        XCTAssertFalse(appearance.isBlank(CGRect(x: 20, y: 195, width: 15, height: 10)))
        XCTAssertFalse(appearance.isBlank(.infinite))
        XCTAssertNil(appearance.colors(for: upper.offsetBy(dx: 0, dy: -30)))
    }

    func testWarmBlackBodyUsingActualPDFSelectionBounds() throws {
        let doc = try document { context in
            context.setFillColor(warm)
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 420))
            text(context, y: 80, color: black)
        }
        let page = try XCTUnwrap(doc.page(at: 0))
        let bounds = try XCTUnwrap(page.selection(for: lower)?.bounds(for: page))
        let appearance = try XCTUnwrap(PDFPageAppearance(page: page))
        let sample = try XCTUnwrap(appearance.colors(for: bounds))
        try assertRGB(sample.paper, [0.98, 0.94, 0.82])
        try assertRGB(sample.ink, [0, 0, 0])
    }

    func testLightInkOnSolidBlueAndInvalidRegions() throws {
        let doc = try document { context in
            context.setFillColor(blue)
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 420))
            text(context, y: 320, color: CGColor(gray: 1, alpha: 1))
        }
        let appearance = try XCTUnwrap(PDFPageAppearance(page: XCTUnwrap(doc.page(at: 0))))
        let sample = try XCTUnwrap(appearance.colors(for: upper))
        try assertRGB(sample.paper, [0.08, 0.21, 0.69])
        try assertRGB(sample.ink, [1, 1, 1])
        for rect in [CGRect.zero, .null, .infinite, CGRect(x: CGFloat.nan, y: 0, width: 3, height: 4),
                     CGRect(x: 1, y: 1, width: -1, height: 10), lower.offsetBy(dx: -50, dy: 0)] {
            XCTAssertFalse(appearance.isBlank(rect))
            XCTAssertNil(appearance.colors(for: rect))
        }
    }

    func testRejectsInternalRuleAndCrossingBorder() throws {
        let doc = try document { context in
            text(context, y: 320, color: black)
            text(context, y: 80, color: black)
            context.setFillColor(black)
            context.fill(CGRect(x: 52, y: 316, width: 120, height: 0.5))
            context.fill(CGRect(x: 200, y: 63, width: 0.5, height: 50))
        }
        let appearance = try XCTUnwrap(PDFPageAppearance(page: XCTUnwrap(doc.page(at: 0))))
        XCTAssertNil(appearance.colors(for: upper))
        XCTAssertNil(appearance.colors(for: lower))
        XCTAssertFalse(appearance.isBlank(CGRect(x: 190, y: 65, width: 20, height: 5)))
    }

    func testRejectsPictureAndGradient() throws {
        let doc = try document { context in
            let space = CGColorSpaceCreateDeviceRGB()
            let picture = try XCTUnwrap(CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8,
                                                  bytesPerRow: 160, space: space,
                                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            picture.setFillColor(blue)
            picture.fill(CGRect(x: 0, y: 0, width: 20, height: 20))
            picture.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
            picture.fill(CGRect(x: 20, y: 0, width: 20, height: 20))
            context.draw(try XCTUnwrap(picture.makeImage()), in: CGRect(x: 202, y: 318, width: 28, height: 13))
            text(context, y: 320, color: black)
            let gradient = try XCTUnwrap(CGGradient(colorsSpace: space, colors: [warm, blue] as CFArray, locations: nil))
            context.saveGState()
            context.clip(to: lower.insetBy(dx: -5, dy: -5))
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 300, y: 0), options: [])
            context.restoreGState()
            text(context, y: 80, color: black)
        }
        let appearance = try XCTUnwrap(PDFPageAppearance(page: XCTUnwrap(doc.page(at: 0))))
        XCTAssertNil(appearance.colors(for: upper))
        XCTAssertNil(appearance.colors(for: lower))
    }

    func testAvoidsAnnotationsRotationAndExtremeDimensions() throws {
        let doc = try document { context in text(context, y: 80, color: black) }
        let page = try XCTUnwrap(doc.page(at: 0))
        page.addAnnotation(PDFAnnotation(bounds: lower, forType: .highlight, withProperties: nil))
        let appearance = try XCTUnwrap(PDFPageAppearance(page: page))
        XCTAssertNil(appearance.colors(for: lower))
        page.rotation = 90
        XCTAssertNil(PDFPageAppearance(page: page))
        let wide = try document(width: 5000) { _ in }
        XCTAssertNil(PDFPageAppearance(page: try XCTUnwrap(wide.page(at: 0))))
    }
}
