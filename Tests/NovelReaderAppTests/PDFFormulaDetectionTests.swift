import CoreText
import PDFKit
import XCTest
@testable import NovelReaderApp

final class PDFFormulaDetectionTests: XCTestCase {
    private func row(_ text: String, x: CGFloat = 20, y: CGFloat = 100, width: CGFloat = 120) -> PDFTextRegion {
        PDFTextRegion(text: text, bounds: CGRect(x: x, y: y, width: width, height: 12), isHeading: false)
    }

    func testWholeOCRLinesAreProtectedIncludingMathFontsAndFunctions() {
        for text in ["When x > 0, the function decreases.", "sin(x)", "cos (t)", "log x",
                     "∫₀¹ x² dx", "α + β", "∑ᵢ aᵢ", "𝑓(𝑥)", "x - y", "x-y",
                     "[ 0  1 ]", "⎡ a b ⎤", "⎣ c d ⎦", "F = ma (2.1)", "E = mc^2"] {
            let result = PDFFormulaDetection.classify([row(text)])
            XCTAssertEqual(result.formulas.map(\.text), [text], text)
            XCTAssertTrue(result.prose.isEmpty, text)
        }
    }

    func testNumbersAndRegularHeadingsAreNotEquations() {
        for text in ["42", "2026", "[12]", "Chapter 1", "Report 2025-2026", "Figure 2 (left)", "A small uni-", "Part-time work",
                     "This value is 22.4 percent.", "第 12 章", "The log of our journey"] {
            let result = PDFFormulaDetection.classify([row(text)])
            XCTAssertTrue(result.formulas.isEmpty, text)
            if text.contains(where: \.isLetter) && text != "第 12 章" {
                XCTAssertEqual(result.prose.map(\.text), [text])
            }
        }
    }

    func testDetachedLimitsAndRightAlignedEquationNumber() {
        let input = [row("∑ aᵢ"), row("n", x: 22, y: 115, width: 7), row("(1)", x: 440, width: 15),
                     row("42", x: 420, y: 30), row("Text in column two", x: 240)]
        let result = PDFFormulaDetection.classify(input)
        XCTAssertEqual(result.formulas.map(\.text), ["∑ aᵢ", "n", "(1)"])
        XCTAssertEqual(result.prose, [input[4]])
    }

    func testOverprintsAndLimits() {
        let rows = [row("Text goes here"), row("∑ aᵢ", x: 36, width: 12)]
        XCTAssertTrue(PDFFormulaDetection.classify(rows).prose.isEmpty)
        let dense = PDFFormulaDetection.classify(Array(repeating: row("a=b"), count: 257))
        XCTAssertTrue(dense.formulas.isEmpty && dense.prose.isEmpty)
        XCTAssertTrue(PDFFormulaDetection.classify([row(String(repeating: "x=", count: 8100))]).formulas.isEmpty)
    }

    @MainActor
    func testNativeInlineFormulaHasItsOwnBoundsAndDoesNotMutatePDF() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 520, height: 400)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        let font = CTFontCreateWithName("Helvetica" as CFString, 15, nil)
        let lines = ["When x > 0, the function decreases.", "Energy E = mc^2", "sin(x)", "Chapter 1"]
        for (index, line) in lines.enumerated() {
            let string = NSAttributedString(string: line, attributes: [.font: font])
            context.textPosition = CGPoint(x: 35, y: 350 - index * 40)
            CTLineDraw(CTLineCreateWithAttributedString(string), context)
        }
        context.endPDFPage()
        context.closePDF()
        let document = try XCTUnwrap(PDFDocument(data: data as Data))
        defer { withExtendedLifetime(document) {} }
        let page = try XCTUnwrap(document.page(at: 0))
        let source = try XCTUnwrap(page.string)
        let result = PDFBilingualText.analyze(page)
        XCTAssertEqual(result.prose.map(\.text), ["When", "the function decreases.", "Chapter 1"])
        XCTAssertEqual(result.formulas.map(\.text), ["x > 0,", "Energy E = mc^2", "sin(x)"])
        let selection = try XCTUnwrap(page.selection(for: (source as NSString).range(of: "x > 0,")))
        XCTAssertEqual(result.formulas.first?.bounds, selection.bounds(for: page))
        XCTAssertTrue(result.prose.allSatisfy { row in
            result.formulas.allSatisfy { !$0.bounds.intersects(row.bounds) }
        })
        XCTAssertEqual(page.string, source)
        XCTAssertTrue(page.annotations.isEmpty)
        page.rotation = 90
        XCTAssertTrue(PDFBilingualText.analyze(page).formulas.isEmpty)
    }
}
