import CoreText
import SwiftUI
import XCTest
@testable import NovelReaderApp

final class ReaderTypographyTests: XCTestCase {
    func testPunctuationUsesCompactMetricsWithoutChangingSourceText() {
        let text = "　　她停下脚步，看了看书页。然后说：“Hello, world!”\n下一段。"
        let attributed = ReaderTypography.attributedParagraph(text, fonts: ReaderTypography.punctuationFonts(theme: .classic))
        XCTAssertEqual(String(attributed.characters), text)
        for index in attributed.characters.indices {
            let character = attributed.characters[index]
            if ReaderTypography.compactPunctuation.contains(character) {
                XCTAssertNotNil(attributed[index..<attributed.characters.index(after: index)].font)
            }
        }
    }

    func testCompactPunctuationMetricsAcrossBuiltInFonts() {
        for design in ReaderFontDesign.allCases {
            var theme = ReaderTheme.classic
            theme.fontDesign = design
            let width = ReaderTypography.compactPunctuation.reduce(0.0) { total, character in
                let font = ReaderTypography.punctuationFont(theme: theme, character: character)
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(character), attributes: [
                    NSAttributedString.Key(kCTFontAttributeName as String): font
                ]))
                return total + CTLineGetTypographicBounds(line, nil, nil, nil)
            }
            XCTAssertGreaterThan(width, theme.fontSize * 2)
            XCTAssertLessThan(width, theme.fontSize * 5, "Punctuation must not retain a full em of trailing whitespace: \(design)")
        }
    }
}

