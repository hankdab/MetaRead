import CoreText
import ImageIO
import PDFKit
import XCTest
@testable import NovelReaderApp

@MainActor
final class PDFFormulaNoteTests: XCTestCase {
    private let options = PDFFormulaNote.Options(provider: .openAI, language: "简体中文", model: "fixture")
    private let point = CGPoint(x: 117, y: 89)
    private let formula = PDFFormulaRegion(text: "x + 2 = 7", bounds: CGRect(x: 100, y: 80, width: 84, height: 20))

    private func document(scan: Bool = false, copying: Bool = true) throws -> PDFDocument {
        let bytes = NSMutableData()
        var media = CGRect(x: 0, y: 0, width: 360, height: 260)
        let sink = try XCTUnwrap(CGDataConsumer(data: bytes))
        let permissions = [kCGPDFContextOwnerPassword: String(UUID().uuidString.prefix(24)),
                           kCGPDFContextAllowsCopying: false] as CFDictionary
        let pdf = try XCTUnwrap(CGContext(consumer: sink, mediaBox: &media, copying ? nil : permissions))
        pdf.beginPDFPage(nil)
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 720, height: 520, bitsPerComponent: 8,
            bytesPerRow: 2880, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.scaleBy(x: 2, y: 2)
        let context = scan ? canvas : pdf
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(media)
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.textPosition = CGPoint(x: 116, y: 85)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: formula.text,
            attributes: [.font: CTFontCreateWithName("Helvetica" as CFString, 14, nil)]))
        CTLineDraw(line, context)
        // Distinct top and bottom markers detect a flipped crop. Green must stay outside.
        context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 100, y: 92, width: 8, height: 8))
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 100, y: 80, width: 8, height: 8))
        context.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
        context.fill(CGRect(x: 70, y: 80, width: 20, height: 20))
        if scan { pdf.draw(try XCTUnwrap(canvas.makeImage()), in: media) }
        pdf.endPDFPage()
        pdf.closePDF()
        let doc = try XCTUnwrap(PDFDocument(data: bytes as Data))
        let page = try XCTUnwrap(doc.page(at: 0))
        page.setBounds(CGRect(x: 37, y: 29, width: 300, height: 214), for: .cropBox)
        XCTAssertEqual(doc.allowsCopying, copying)
        return doc
    }

    private func selection(_ page: PDFPage) throws -> PDFFormulaSelection {
        try XCTUnwrap(PDFFormulaSelection.locate(on: page, at: point, formulas: [formula], allowManual: false))
    }

    private func pixels(_ image: CGImage) throws -> Data {
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        bitmap.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(bitmap.data), count: image.width * image.height * 4)
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for formula note", file: file, line: line)
                return
            }
            await Task.yield()
        }
    }

    func testNativeAndScannedCropsContainOnlyPreviewPixelsAndLeaveSourceUntouched() throws {
        for scan in [false, true] {
            let doc = try document(scan: scan)
            defer { withExtendedLifetime(doc) {} }
            let page = try XCTUnwrap(doc.page(at: 0))
            let original = page.string
            XCTAssertEqual(page.numberOfCharacters == 0, scan)
            let crop = page.bounds(for: .cropBox)
            let selected = try selection(page)
            XCTAssertEqual(selected.area, CGRect(x: 96, y: 76, width: 92, height: 28))
            let preview = try XCTUnwrap(selected.render())
            let bytes = try PDFFormulaSelection.encode(preview)
            let source = try XCTUnwrap(CGImageSourceCreateWithData(bytes as CFData, nil))
            let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(decoded.width, 368)
            XCTAssertEqual(decoded.height, 112)
            let rgba = try pixels(decoded)
            let top = (32 * decoded.width + 32) * 4
            let bottom = (80 * decoded.width + 32) * 4
            XCTAssertGreaterThan(rgba[top], 220)
            XCTAssertLessThan(rgba[top + 2], 32)
            XCTAssertGreaterThan(rgba[bottom + 2], 220)
            XCTAssertLessThan(rgba[bottom], 32)
            XCTAssertFalse(stride(from: 0, to: rgba.count, by: 4).contains {
                rgba[$0 + 1] > 200 && rgba[$0] < 50 && rgba[$0 + 2] < 50
            })
            _ = selected.adjusted(width: 2, height: 2, offset: CGSize(width: -50, height: 40)).render()
            XCTAssertEqual(page.string, original)
            XCTAssertEqual(page.bounds(for: .cropBox), crop)
            XCTAssertTrue(page.annotations.isEmpty)
            XCTAssertEqual(try pixels(XCTUnwrap(selected.render())), try pixels(preview))
        }
    }

    func testHitMergesNearbyTermsButRespectsProseAndManualBounds() throws {
        let doc = try document(scan: true)
        defer { withExtendedLifetime(doc) {} }
        let page = try XCTUnwrap(doc.page(at: 0))
        let next = PDFFormulaRegion(text: "dx", bounds: CGRect(x: 192, y: 80, width: 12, height: 15))
        let number = PDFFormulaRegion(text: "(1)", bounds: CGRect(x: 292, y: 80, width: 20, height: 20))
        let rows = [formula, next, number]
        let merged = try XCTUnwrap(PDFFormulaSelection.locate(on: page, at: point, formulas: rows))
        XCTAssertEqual(merged.text, formula.text + " dx")
        XCTAssertTrue(merged.area.contains(next.bounds))
        XCTAssertFalse(merged.area.intersects(number.bounds))
        let prose = PDFTextRegion(text: "or", bounds: CGRect(x: 185, y: 81, width: 6, height: 12), isHeading: false)
        let blocked = PDFFormulaSelection.locate(on: page, at: point, formulas: rows, prose: [prose])
        XCTAssertEqual(blocked?.text, formula.text)
        let corner = CGPoint(x: 38, y: 30)
        XCTAssertNil(PDFFormulaSelection.locate(on: page, at: .zero, formulas: rows))
        XCTAssertNil(PDFFormulaSelection.locate(on: page, at: corner, formulas: rows, allowManual: false))
        let manual = try XCTUnwrap(PDFFormulaSelection.locate(on: page, at: corner, formulas: rows))
        XCTAssertEqual(manual.text, "")
        let crop = page.bounds(for: .cropBox)
        XCTAssertTrue(crop.contains(manual.area))
        let enlarged = manual.adjusted(width: 20, height: 20, offset: CGSize(width: 999, height: 999))
        XCTAssertTrue(crop.contains(enlarged.area))
        XCTAssertLessThanOrEqual(enlarged.area.height, crop.height * 0.4)
        XCTAssertNotNil(enlarged.render())
    }

    func testRestrictedRotationAndVisibleAnnotationsPreventRendering() async throws {
        let locked = try document(copying: false)
        let doc = try document()
        defer { withExtendedLifetime((locked, doc)) {} }
        let restricted = try XCTUnwrap(locked.page(at: 0))
        XCTAssertNil(PDFFormulaSelection.locate(on: restricted, at: point, formulas: [formula]))
        let page = try XCTUnwrap(doc.page(at: 0))
        let selected = try selection(page)
        let note = PDFFormulaNote(selected, point: point, options: options) { _, _, _ in
            XCTFail("Unexpected explanation")
            return ""
        }
        page.rotation = 90
        XCTAssertNil(selected.render())
        note.start()
        await Task.yield()
        XCTAssertEqual(note.phase, .preview)
        page.rotation = 0
        let crop = page.bounds(for: .cropBox)
        page.setBounds(CGRect(x: 200, y: 90, width: 90, height: 110), for: .cropBox)
        XCTAssertFalse(note.canSend)
        note.start()
        XCTAssertEqual(note.phase, .preview)
        page.setBounds(crop, for: .cropBox)
        XCTAssertTrue(note.canSend)
        page.addAnnotation(PDFAnnotation(bounds: formula.bounds, forType: .square, withProperties: nil))
        XCTAssertNil(selected.render())
        XCTAssertNotNil(note.image)
        XCTAssertFalse(note.canSend)
        note.start()
        XCTAssertEqual(note.phase, .preview)
        note.resize()
        XCTAssertFalse(note.canSend)
        note.start()
        await Task.yield()
        XCTAssertEqual(note.phase, .preview)
    }

    func testExplicitConfirmationSendsOnlyAdjustedPNGOrCorrectedText() async throws {
        let doc = try document(scan: true)
        defer { withExtendedLifetime(doc) {} }
        let selected = try selection(XCTUnwrap(doc.page(at: 0)))
        var sent: [(String, Data?, PDFFormulaNote.Options)] = []
        let note = PDFFormulaNote(selected, point: point, options: options) { text, image, settings in
            sent.append((text, image, settings))
            return "结果"
        }
        note.expression = "  x + 3 = 7  "
        let wide = selected.adjusted(width: 1.5)
        note.resize(wide)
        XCTAssertTrue(note.usePicture)
        await Task.yield()
        XCTAssertTrue(sent.isEmpty)
        let expected = try PDFFormulaSelection.encode(XCTUnwrap(note.image))
        note.start()
        note.start()
        note.resize()
        XCTAssertEqual(note.selection.area, wide.area)
        await waitUntil { note.phase == .result("结果") }
        XCTAssertEqual(sent.count, 1)
        XCTAssertEqual(sent.first?.0, "")
        XCTAssertEqual(sent.first?.1, expected)
        XCTAssertEqual(sent.first?.2, options)
        note.resize()
        XCTAssertEqual(note.selection.area, selected.area)
        note.usePicture = false
        note.expression = "  "
        XCTAssertFalse(note.canSend)
        note.start()
        note.expression = "  x + 3 = 7  "
        note.start()
        await waitUntil { note.phase == .result("结果") }
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent.last?.0, "x + 3 = 7")
        XCTAssertNil(sent.last?.1)
    }

    func testTextOnlyFailureRetryAndLateCancellation() async throws {
        let doc = try document()
        defer { withExtendedLifetime(doc) {} }
        let selected = try selection(XCTUnwrap(doc.page(at: 0)))
        let textOnly = PDFFormulaNote.Options(provider: .deepSeek, language: "简体中文", model: "fixture-text")
        var pending: CheckedContinuation<Void, Never>?
        var returned = false
        var calls = 0
        let note = PDFFormulaNote(selected, point: point, options: textOnly) { text, image, _ in
            calls += 1
            XCTAssertNil(image)
            if calls == 1 { throw TranslationError.timedOut }
            if calls == 2 {
                await withCheckedContinuation { pending = $0 }
                XCTAssertTrue(Task.isCancelled)
                returned = true
                return "旧结果"
            }
            XCTAssertEqual(text, "x = 5")
            return "新结果"
        }
        XCTAssertFalse(note.usePicture)
        note.usePicture = true
        XCTAssertFalse(note.canSend)
        note.start()
        XCTAssertEqual(note.phase, .preview)
        note.usePicture = false
        note.start()
        await waitUntil { note.phase == .failed(.timedOut) }
        note.start()
        await waitUntil { pending != nil }
        note.cancel()
        XCTAssertEqual(note.phase, .preview)
        note.expression = "x = 5"
        note.start()
        await waitUntil { note.phase == .result("新结果") }
        pending?.resume()
        await waitUntil { returned }
        XCTAssertEqual(note.phase, .result("新结果"))
        XCTAssertEqual(calls, 3)
    }
}
