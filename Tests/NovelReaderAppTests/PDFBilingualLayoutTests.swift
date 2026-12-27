import CoreText
import PDFKit
import XCTest
@testable import NovelReaderApp

final class PDFBilingualLayoutTests: XCTestCase {
    func testNarrowWindowUsesOnePageAndWideWindowShowsFacingPages() {
        let phone = CGSize(width: 390, height: 795)
        let layout = PDFBilingualLayout(size: phone, divisions: [])
        XCTAssertNil(layout.original)
        XCTAssertEqual(layout.text, CGRect(origin: .zero, size: phone))
        let desktop = CGSize(width: 1141, height: 769)
        let wide = PDFBilingualLayout(size: desktop, divisions: [])
        XCTAssertEqual(wide.original?.maxX, wide.text.minX)
        XCTAssertEqual(wide.text.maxX, desktop.width)
    }

    func testDuoHingeSeparatesPagesInBothOrientations() throws {
        let size = CGSize(width: 824, height: 660)
        for fold in [CGRect(x: 389, y: 0, width: 26, height: 660),
                     CGRect(x: 0, y: 310, width: 824, height: 18)] {
            let split = PDFBilingualLayout(size: size, divisions: [fold])
            let original = try XCTUnwrap(split.original)
            XCTAssertTrue(original.intersection(fold).isEmpty)
            XCTAssertTrue(split.text.intersection(fold).isEmpty)
            XCTAssertFalse(original.intersects(split.text))
        }
        let thin = PDFBilingualLayout(size: size, divisions: [CGRect(x: 181, y: 0, width: 15, height: 660)])
        XCTAssertNil(thin.original)
        XCTAssertEqual(thin.text.minX, 196)
    }

    func testCroppedPageUsesSameFlippedCoordinatesInBothPanes() throws {
        let layout = PDFBilingualLayout(size: CGSize(width: 720, height: 420), divisions: [])
        let crop = CGRect(x: 17, y: 25, width: 320, height: 400)
        let source = CGRect(x: 77, y: 275, width: 120, height: 16)
        let original = try XCTUnwrap(layout.original)
        for zoom: CGFloat in [1, 1.5, 3] {
            let drag = CGSize(width: 13, height: -9)
            let left = PDFPageTransform(crop: crop, size: original.size, zoom: zoom, drag: drag)
            let right = PDFPageTransform(crop: crop, size: layout.text.size, zoom: zoom, drag: drag)
            let screen = left.screenRect(source)
            XCTAssertEqual(screen, right.screenRect(source))
            XCTAssertEqual(screen.width, source.width * zoom)
            XCTAssertEqual(screen.height, source.height * zoom)
            if zoom == 1 {
                XCTAssertEqual(screen.origin, CGPoint(x: 80, y: 144))
                XCTAssertEqual(left.offset, .zero)
            } else {
                XCTAssertEqual(left.offset, drag)
            }
            XCTAssertEqual(right.pagePoint(CGPoint(x: screen.minX, y: screen.minY)),
                           CGPoint(x: source.minX, y: source.maxY))
            XCTAssertEqual(left.pagePoint(CGPoint(x: screen.maxX, y: screen.maxY)),
                           CGPoint(x: source.maxX, y: source.minY))
        }
    }

    @MainActor
    private func makeDocument() throws -> PDFDocument {
        let data = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 400, height: 480)
        var crop = CGRect(x: 17, y: 25, width: 320, height: 400)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &media, nil))
        let box = withUnsafeBytes(of: &crop) { Data($0) }
        context.beginPDFPage([kCGPDFContextCropBox: box] as CFDictionary)
        let font = CTFontCreateWithName("Helvetica" as CFString, 16, nil)
        let text = NSAttributedString(string: "A quiet afternoon", attributes: [.font: font])
        context.textPosition = CGPoint(x: 100, y: 275)
        CTLineDraw(CTLineCreateWithAttributedString(text), context)
        context.fill(CGRect(x: 120, y: 175, width: 40, height: 40))
        context.endPDFPage()
        context.closePDF()
        return try XCTUnwrap(PDFDocument(data: data as Data))
    }

    @MainActor
    func testTranslationOnlyChangesPixelsInsideItsPlacement() throws {
        let document = try makeDocument()
        defer { withExtendedLifetime(document) {} }
        let page = try XCTUnwrap(document.page(at: 0))
        let source = try XCTUnwrap(page.pageRef)
        let crop = page.bounds(for: .cropBox)
        XCTAssertEqual(crop, CGRect(x: 17, y: 25, width: 320, height: 400))
        let regions = PDFBilingualText.regions(from: page)
        XCTAssertEqual(regions.map(\.text), ["A quiet afternoon"])
        let region = try XCTUnwrap(regions.first)
        let width = 360, height = 420
        for zoom: CGFloat in [1, 1.5] {
            let transform = PDFPageTransform(crop: crop, size: CGSize(width: width, height: height),
                                             zoom: zoom, drag: CGSize(width: 13, height: -9))
            func pixels(_ placements: [PDFTranslationOverlay.Placement]) throws -> [UInt32] {
                let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height,
                    bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                // Reproduce the top-left origin of the view drawing context.
                context.translateBy(x: 0, y: CGFloat(height))
                context.scaleBy(x: 1, y: -1)
                transform.draw(source, in: context, placements: placements)
                let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt32.self)
                return withExtendedLifetime(context) { Array(UnsafeBufferPointer(start: data, count: width * height)) }
            }
            let before = try pixels([])
            let overlay = PDFTranslationOverlay(page: page, regions: regions, translations: ["宁静的午后"])
            XCTAssertTrue(overlay.placements(.original).isEmpty)
            for mode in [PDFTranslationOverlay.Mode.translated, .between] {
                let placements = overlay.placements(mode)
                XCTAssertEqual(placements.count, 1)
                let item = try XCTUnwrap(placements.first)
                if mode == .translated {
                    XCTAssertTrue(item.frame.contains(region.bounds))
                } else {
                    XCTAssertLessThan(item.frame.maxY, region.bounds.minY)
                }
                let frame = transform.screenRect(item.frame).integral
                let after = try pixels(placements)
                let changed = before.indices.filter { before[$0] != after[$0] }
                XCTAssertGreaterThan(changed.count, 20)
                XCTAssertTrue(changed.allSatisfy { frame.contains(CGPoint(x: $0 % width, y: $0 / width)) })
            }
            XCTAssertTrue(try pixels(overlay.placements(.original)) == before)
            XCTAssertEqual(page.string, "A quiet afternoon")
            XCTAssertTrue(page.annotations.isEmpty)
        }
    }

    @MainActor
    func testOversizedTranslationAndMismatchedCountLeavePageVisible() throws {
        let document = try makeDocument()
        defer { withExtendedLifetime(document) {} }
        let page = try XCTUnwrap(document.page(at: 0))
        let regions = PDFBilingualText.regions(from: page)
        XCTAssertEqual(regions.count, 1)
        for translations in [[String(repeating: "这段文字放不下", count: 20)], [], ["甲", "乙"]] {
            let overlay = PDFTranslationOverlay(page: page, regions: regions, translations: translations)
            XCTAssertTrue(overlay.placements(.translated).isEmpty)
            XCTAssertTrue(overlay.placements(.between).isEmpty)
        }
    }
}
