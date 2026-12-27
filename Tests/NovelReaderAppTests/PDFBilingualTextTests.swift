import CoreText
import PDFKit
import XCTest
@testable import NovelReaderApp

@MainActor
final class PDFBilingualTextTests: XCTestCase {
    private struct Label {
        let text: String
        let position: CGPoint
        let size: CGFloat
        let angle: CGFloat
        init(_ text: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 12, angle: CGFloat = 0) {
            self.text = text
            position = CGPoint(x: x, y: y)
            self.size = size
            self.angle = angle
        }
    }

    private func regions(_ rows: [Label], copying: Bool = true, rotation: Int = 0) throws -> [PDFTextRegion] {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 600, height: 800)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let options = [kCGPDFContextOwnerPassword: String(UUID().uuidString.prefix(24)),
                       kCGPDFContextAllowsCopying: false] as CFDictionary
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, copying ? nil : options))
        context.beginPDFPage(nil)
        context.fill(CGRect(x: 10, y: 10, width: 30, height: 30))
        let pixels = try XCTUnwrap(CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8,
                                              bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        pixels.fillEllipse(in: CGRect(x: 1, y: 1, width: 6, height: 6))
        context.draw(try XCTUnwrap(pixels.makeImage()), in: CGRect(x: 200, y: 400, width: 120, height: 120))
        for row in rows {
            context.saveGState()
            context.translateBy(x: row.position.x, y: row.position.y)
            context.rotate(by: row.angle)
            let font = CTFontCreateWithName("Helvetica" as CFString, row.size, nil)
            let attr = NSAttributedString(string: row.text, attributes: [.font: font])
            context.textPosition = .zero
            CTLineDraw(CTLineCreateWithAttributedString(attr), context)
            context.restoreGState()
        }
        context.endPDFPage()
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        XCTAssertEqual(document.allowsCopying, copying)
        let page = try XCTUnwrap(document.page(at: 0))
        page.rotation = rotation
        return withExtendedLifetime(document) { PDFBilingualText.regions(from: page) }
    }

    func testPhysicalLinesStayAtOriginalCoordinatesBesideImage() throws {
        let labels = [Label("Chapter One", 150, 730, size: 24), Label("A small uni-", 40, 500),
                      Label("verse. Where? Here!", 40, 475)]
        let result = try regions(labels)
        XCTAssertEqual(result.map(\.text), labels.map(\.text))
        XCTAssertEqual(result.map(\.isHeading), [true, false, false])
        for (region, label) in zip(result, labels) {
            XCTAssertEqual(region.bounds.minX, label.position.x, accuracy: 0.5)
            XCTAssertEqual(region.bounds.height, label.size, accuracy: 0.5)
            XCTAssertTrue(region.bounds.contains(CGPoint(x: label.position.x + 1, y: label.position.y)))
            XCTAssertFalse(region.bounds.intersects(CGRect(x: 200, y: 400, width: 120, height: 120)))
        }
    }

    func testColumnsNeverCoverGutterOrAdjacentColumn() throws {
        let result = try regions([Label("Left first with extra words.", 40, 700), Label("Right first", 320, 700),
                                  Label("Left last", 40, 675), Label("Right last", 320, 675)])
        XCTAssertEqual(result.map(\.text), ["Left first with extra words.", "Right first", "Left last", "Right last"])
        for region in result {
            if region.text.hasPrefix("Left") {
                XCTAssertLessThan(region.bounds.maxX, 190)
            } else {
                XCTAssertEqual(region.bounds.minX, 320, accuracy: 0.5)
            }
        }
    }

    func testTableAndEquations() throws {
        let result = try regions([Label("Location", 40, 700), Label("Units", 165, 700), Label("Value", 370, 700),
                                  Label("London", 40, 650), Label("22", 165, 650), Label("$500.80", 370, 650),
                                  Label("Energy E = mc^2", 40, 570), Label("x + y", 300, 545), Label("42", 295, 40)])
        XCTAssertEqual(result.map(\.text), ["Location", "Units", "Value", "London"])
        XCTAssertEqual(result.map(\.bounds.minX), [40, 165, 370, 40])
        XCTAssertTrue(result.allSatisfy { $0.bounds.width < 60 })
    }

    func testRotationAndOffPageText() throws {
        let result = try regions([Label("Vertical", 100, 100, angle: .pi / 2), Label("Inverted", 300, 180, angle: .pi),
                                  Label("Normal", 150, 600), Label("Clipped", 590, 660)])
        XCTAssertEqual(result.map(\.text), ["Normal"])
        XCTAssertEqual(try regions([Label("Rotated", 50, 400)], rotation: 90), [])
    }

    func testImageGraphicsAndCopyRestrictedPagesAreEmpty() throws {
        XCTAssertEqual(try regions([]), [])
        XCTAssertEqual(try regions([Label("Restricted.", 40, 675)], copying: false), [])
    }
}
