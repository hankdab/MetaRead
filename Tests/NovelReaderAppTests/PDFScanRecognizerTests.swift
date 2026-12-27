import CoreText
import PDFKit
import XCTest
@testable import NovelReaderApp

@MainActor
final class PDFScanRecognizerTests: XCTestCase {
    private let cover = CGRect(x: 58, y: 200, width: 350, height: 32)
    private let gap = CGRect(x: 58, y: 152, width: 350, height: 24)

    // Draw text into pixels first so the generated PDF contains no text objects.
    private func document(rule: Bool = false, colored: Bool = false, textLayer: Bool = false) throws -> PDFDocument {
        let image = try XCTUnwrap(CGContext(data: nil, width: 1440, height: 900, bitsPerComponent: 8,
            bytesPerRow: 5760, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        image.scaleBy(x: 3, y: 3)
        for y in 0..<300 {
            image.setFillColor(CGColor(gray: CGFloat(249 + y % 4) / 255, alpha: 1))
            image.fill(CGRect(x: 0, y: y, width: 480, height: 1))
        }
        let line = CTLineCreateWithAttributedString(NSAttributedString(
            string: "Birds gather beside the river.",
            attributes: [.font: CTFontCreateWithName("Helvetica" as CFString, 22, nil)]))
        image.textPosition = CGPoint(x: 64, y: 208)
        CTLineDraw(line, image)
        if rule {
            image.setFillColor(CGColor(gray: 0.25, alpha: 1))
            for y in [201, 162] { image.fill(CGRect(x: 70, y: CGFloat(y), width: 300, height: 0.5)) }
        }
        if colored {
            image.setFillColor(CGColor(srgbRed: 0.8, green: 0.1, blue: 0.2, alpha: 1))
            image.fill(CGRect(x: 380, y: 210, width: 5, height: 6))
        }
        let bytes = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 480, height: 300)
        let sink = try XCTUnwrap(CGDataConsumer(data: bytes))
        let pdf = try XCTUnwrap(CGContext(consumer: sink, mediaBox: &media, nil))
        pdf.beginPDFPage(nil)
        pdf.draw(try XCTUnwrap(image.makeImage()), in: media)
        if textLayer {
            pdf.textPosition = CGPoint(x: 64, y: 84)
            CTLineDraw(line, pdf)
        }
        pdf.endPDFPage()
        pdf.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: bytes as Data))
        let page = try XCTUnwrap(document.page(at: 0))
        page.setBounds(CGRect(x: 37, y: 41, width: 421, height: 235), for: .cropBox)
        return document
    }

    func testBitmapResourcesCanBeDistinguishedAfterPDFKitAddsLiveText() throws {
        let raster = try document()
        let mixed = try document(textLayer: true)
        XCTAssertTrue(PDFScanRecognizer.imageBacked(try XCTUnwrap(raster.page(at: 0))))
        XCTAssertFalse(PDFScanRecognizer.imageBacked(try XCTUnwrap(mixed.page(at: 0))))
    }

    func testLightNoiseOnlyOnScans() throws {
        let doc = try document()
        let page = try XCTUnwrap(doc.page(at: 0))
        let probe = try XCTUnwrap(PDFPageAppearance(page: page))
        XCTAssertNil(probe.colors(for: cover))
        XCTAssertFalse(probe.isBlank(gap))
        XCTAssertNotNil(probe.scanColors(for: cover))
        XCTAssertTrue(probe.isScanBlank(gap))
        XCTAssertFalse(probe.isScanBlank(cover))
        XCTAssertFalse(probe.isScanBlank(.infinite))
        page.addAnnotation(PDFAnnotation(bounds: cover.union(gap), forType: .square, withProperties: nil))
        let marked = try XCTUnwrap(PDFPageAppearance(page: page))
        XCTAssertNil(marked.scanColors(for: cover))
        XCTAssertFalse(marked.isScanBlank(gap))
    }

    func testRulesAndColorBlockCoverage() throws {
        let ruled = try document(rule: true)
        let probe = try XCTUnwrap(PDFPageAppearance(page: XCTUnwrap(ruled.page(at: 0))))
        XCTAssertNil(probe.scanColors(for: cover))
        XCTAssertFalse(probe.isScanBlank(gap))
        let colored = try document(colored: true)
        let second = try XCTUnwrap(PDFPageAppearance(page: XCTUnwrap(colored.page(at: 0))))
        XCTAssertNil(second.scanColors(for: cover))
    }

    func testTextLayerRotationAndCancellationDoNotStartVision() async throws {
        let doc = try document(textLayer: true)
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertGreaterThan(page.numberOfCharacters, 0)
        let text = try await PDFScanRecognizer.recognize(page)
        XCTAssertTrue(text.isEmpty)
        let raster = try document()
        let rotated = try XCTUnwrap(raster.page(at: 0))
        rotated.rotation = 90
        let result = try await PDFScanRecognizer.recognize(rotated)
        XCTAssertTrue(result.isEmpty)
        rotated.rotation = 0
        let task = Task { @MainActor in try await PDFScanRecognizer.recognize(rotated) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testLocalVisionWithOffsetCrop() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["METAREAD_TEST_VISION"] == "1")
        let doc = try document()
        defer { withExtendedLifetime(doc) {} }
        let page = try XCTUnwrap(doc.page(at: 0))
        XCTAssertEqual(page.numberOfCharacters, 0)
        let rows = try await PDFScanRecognizer.recognize(page)
        let row = try XCTUnwrap(rows.first { $0.text.localizedCaseInsensitiveContains("river") })
        XCTAssertEqual(row.bounds.minX, 64, accuracy: 6)
        XCTAssertEqual(row.bounds.midY, 215, accuracy: 6)
        let padding = max(1.5, min(4, row.bounds.height * 0.14))
        let appearance = try XCTUnwrap(PDFPageAppearance(page: page))
        XCTAssertNotNil(appearance.scanColors(for: row.bounds.insetBy(dx: -padding, dy: -padding)))
    }
}
