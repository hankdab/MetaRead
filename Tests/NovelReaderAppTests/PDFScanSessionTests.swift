import CoreText
import PDFKit
import XCTest
@testable import NovelReaderApp

@MainActor
final class PDFScanSessionTests: XCTestCase {
    private let options = PDFBilingualSession.Options(provider: .openAI, language: "简体中文", model: "fixture")
    private let prose = PDFTextRegion(text: "Mist filled the valley.",
                                      bounds: CGRect(x: 24, y: 148, width: 176, height: 20), isHeading: false)
    private let mixed = PDFTextRegion(text: "When x > 0, the curve rises.",
                                      bounds: CGRect(x: 24, y: 131, width: 164, height: 12), isHeading: false)

    private func document(copying: Bool = true) throws -> PDFDocument {
        let pixels = try XCTUnwrap(CGContext(data: nil, width: 480, height: 400, bitsPerComponent: 8,
            bytesPerRow: 1920, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        pixels.scaleBy(x: 2, y: 2)
        pixels.setFillColor(CGColor(gray: 1, alpha: 1))
        var box = CGRect(x: 0, y: 0, width: 240, height: 200)
        pixels.fill(box)
        pixels.setFillColor(CGColor(gray: 0, alpha: 1))
        pixels.textPosition = CGPoint(x: 27, y: 153)
        CTLineDraw(CTLineCreateWithAttributedString(NSAttributedString(string: prose.text,
            attributes: [.font: CTFontCreateWithName("Helvetica" as CFString, 16, nil)])), pixels)
        let image = try XCTUnwrap(pixels.makeImage())
        let data = NSMutableData()
        let sink = try XCTUnwrap(CGDataConsumer(data: data))
        let permissions = [kCGPDFContextOwnerPassword: String(UUID().uuidString.prefix(24)),
                           kCGPDFContextAllowsCopying: false] as CFDictionary
        let pdf = try XCTUnwrap(CGContext(consumer: sink, mediaBox: &box, copying ? nil : permissions))
        for _ in 0..<2 {
            pdf.beginPDFPage(nil)
            pdf.draw(image, in: box)
            pdf.endPDFPage()
        }
        pdf.closePDF()
        let doc = try XCTUnwrap(PDFDocument(data: data as Data))
        XCTAssertEqual(doc.allowsCopying, copying)
        return doc
    }

    private func waitUntil(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Timed out waiting for PDF session", file: file, line: line)
                return
            }
            await Task.yield()
        }
    }

    private func offline(_ scanner: @escaping PDFBilingualSession.Scanner) -> PDFBilingualSession {
        PDFBilingualSession(readKey: { _ in XCTFail("Unexpected credential access"); return "" },
                            scanner: scanner, translate: { _, _, _ in XCTFail("Unexpected API call"); return [] })
    }

    func testScanWaitsForSendAndCachesOnlyProseTranslation() async throws {
        let doc = try document()
        defer { withExtendedLifetime(doc) {} }
        let page = try XCTUnwrap(doc.page(at: 0))
        let rows = [prose, mixed]
        var scans = 0, reads = 0
        var sent: [[String]] = []
        let session = PDFBilingualSession(readKey: { _ in reads += 1; return "fixture-key" }, scanner: { _ in
            scans += 1
            return rows
        }, translate: { lines, _, _ in
            sent.append(lines)
            return ["雾满山谷。"]
        })
        session.prepare(page, index: 0, options: options)
        XCTAssertEqual(session.phase, .scanning)
        session.start()
        await waitUntil { session.phase == .ready }
        XCTAssertTrue(session.scanned)
        XCTAssertEqual(session.lines, [prose.text])
        XCTAssertEqual(session.formulas, [.init(text: mixed.text, bounds: mixed.bounds)])
        XCTAssertEqual(reads, 0)
        XCTAssertTrue(sent.isEmpty)

        session.start()
        session.start()
        await waitUntil { session.phase == .translated }
        XCTAssertEqual(sent, [[prose.text]])
        let overlay = try XCTUnwrap(session.overlay)
        XCTAssertEqual(overlay.translated.map(\.index), [0])
        XCTAssertTrue(overlay.between.isEmpty)
        let unprotected = PDFTranslationOverlay(page: page, regions: [prose], translations: session.translations,
                                               scanned: true)
        XCTAssertEqual(unprotected.between.map(\.index), [0])
        XCTAssertTrue(try XCTUnwrap(unprotected.between.first).frame.intersects(mixed.bounds))
        // A protected fragment touches only the scan padding, outside the raw OCR box.
        let edge = CGRect(x: prose.bounds.maxX + 1, y: 150, width: 8, height: 10)
        let blocked = PDFTranslationOverlay(page: page, regions: [prose], translations: session.translations,
                                            scanned: true, protected: [edge])
        XCTAssertTrue(blocked.translated.isEmpty)
        XCTAssertTrue(blocked.between.isEmpty)

        let changed = PDFBilingualSession.Options(provider: .deepSeek, language: options.language, model: options.model)
        session.prepare(page, index: 0, options: changed)
        XCTAssertEqual(session.phase, .ready)
        XCTAssertTrue(session.translations.isEmpty)
        session.prepare(page, index: 0, options: options)
        XCTAssertEqual(session.phase, .translated)
        XCTAssertEqual(session.overlay?.between.count, 0)
        XCTAssertEqual(session.formulas.map(\.bounds), [mixed.bounds])
        XCTAssertEqual(scans, 1)
        session.reset()
        session.prepare(page, index: 0, options: options)
        await waitUntil { session.phase == .ready }
        XCTAssertEqual(scans, 2)
        XCTAssertEqual(reads, 1)
        XCTAssertEqual(sent.count, 1)
    }

    func testLateScanAfterPageTurnCannotReplaceOrCacheCurrentRows() async throws {
        let doc = try document()
        defer { withExtendedLifetime(doc) {} }
        let first = try XCTUnwrap(doc.page(at: 0))
        let second = try XCTUnwrap(doc.page(at: 1))
        var pending: CheckedContinuation<Void, Never>?
        var returned = false
        var calls = 0
        let session = offline { [prose, mixed] page in
            calls += 1
            if page === first {
                if calls == 1 {
                    await withCheckedContinuation { pending = $0 }
                    XCTAssertTrue(Task.isCancelled)
                    returned = true
                }
                return [mixed]
            }
            return [prose]
        }
        session.prepare(first, index: 0, options: options)
        await waitUntil { pending != nil }
        session.prepare(second, index: 1, options: options)
        await waitUntil { session.phase == .ready }
        pending?.resume()
        await waitUntil { returned }
        XCTAssertEqual(session.index, 1)
        XCTAssertEqual(session.lines, [prose.text])
        XCTAssertTrue(session.formulas.isEmpty)
        session.prepare(first, index: 0, options: options)
        XCTAssertEqual(session.phase, .scanning)
        await waitUntil { session.phase == .unavailable }
        XCTAssertEqual(calls, 3)
        XCTAssertEqual(session.formulas.map(\.text), [mixed.text])
        XCTAssertTrue(session.lines.isEmpty)
        session.start()
        await Task.yield()
        XCTAssertEqual(session.requests, 0)
    }

    func testEmptyAndFailedScanMayRetryWithoutSending() async throws {
        let doc = try document()
        defer { withExtendedLifetime(doc) {} }
        let page = try XCTUnwrap(doc.page(at: 0))
        var calls = 0
        let session = offline { [prose] _ in
            calls += 1
            switch calls {
            case 1: return []
            case 2: throw PDFScanRecognizer.Failure.unavailable
            case 3: return [prose]
            default: throw PDFScanRecognizer.Failure.tooLarge
            }
        }
        session.prepare(page, index: 0, options: options)
        await waitUntil { session.phase == .unavailable }
        session.start()
        session.retryScan()
        await waitUntil { session.phase == .scanFailed }
        session.start()
        session.retryScan()
        await waitUntil { session.phase == .ready }
        page.setBounds(CGRect(x: 10, y: 10, width: 220, height: 180), for: .cropBox)
        session.prepare(page, index: 0, options: options)
        await waitUntil { session.phase == .tooLarge }
        XCTAssertEqual(calls, 4)
        XCTAssertTrue(session.lines.isEmpty)
    }

    func testRestrictedAndRotatedPagesNeverStartOCR() async throws {
        let restricted = try document(copying: false)
        let normal = try document()
        defer { withExtendedLifetime((restricted, normal)) {} }
        let session = offline { _ in XCTFail("Unexpected OCR"); return [] }
        let rotated = try XCTUnwrap(normal.page(at: 0))
        rotated.rotation = 90
        session.prepare(rotated, index: 0, options: options)
        XCTAssertEqual(session.phase, .unsupported)
        session.prepare(try XCTUnwrap(restricted.page(at: 0)), index: 0, options: options)
        session.retryScan()
        session.start()
        await Task.yield()
        XCTAssertEqual(session.phase, .restricted)
        XCTAssertFalse(session.scanned)
        XCTAssertTrue(session.lines.isEmpty)
    }
}
