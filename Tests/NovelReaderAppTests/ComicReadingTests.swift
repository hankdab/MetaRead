import XCTest
@testable import NovelReaderApp

final class ComicReadingTests: XCTestCase {
    func testCoverPairsAndUnpairedLastPageInBothDirections() {
        for rtl in [false, true] {
            func visible(_ page: Int) -> [Int] {
                ComicPosition.pages(at: page, count: 6, spread: true, rightToLeft: rtl)
            }
            XCTAssertEqual(visible(0), [0])
            XCTAssertEqual(visible(1), rtl ? [2, 1] : [1, 2])
            XCTAssertEqual(visible(2), visible(1))
            XCTAssertEqual(visible(3), rtl ? [4, 3] : [3, 4])
            XCTAssertEqual(visible(5), [5])
            XCTAssertEqual(visible(6), [])
            XCTAssertEqual(ComicPosition.pages(at: 2, count: 6, spread: false, rightToLeft: rtl), [2])
        }
        let last = PDFPageTurn.destination(from: 2, step: 1, count: 5, spread: true)
        XCTAssertEqual(last, 4)
        XCTAssertEqual(ComicPosition.pages(at: last ?? -1, count: 5, spread: true, rightToLeft: true), [4, 3])
    }

    func testStripOffsetAndInvalidProgress() {
        let position = ComicPosition(offset: 1.375, count: 2)
        XCTAssertEqual(position.index, 1)
        XCTAssertEqual(position.inside, 0.375)
        XCTAssertEqual(position.offset, 1.375)
        XCTAssertEqual(ComicPosition(offset: .nan, count: 6).offset, 0)
        XCTAssertEqual(ComicPosition(offset: -.infinity, count: 6).offset, 0)
        XCTAssertEqual(ComicPosition(offset: -4, count: 6).offset, 0)
        XCTAssertEqual(ComicPosition(offset: 300, count: 6).offset, 5)
        XCTAssertEqual(ComicPosition.initialMode(CGSize(width: 900, height: 2460)), .scroll)
        XCTAssertEqual(ComicPosition.initialMode(CGSize(width: 900, height: 1260)), .paged)
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 0, count: 1, chapterFraction: 0.375), 0.375)
    }

    func testHingeDoesNotObscureSinglePagesOrStrips() {
        let size = CGSize(width: 780, height: 820)
        let hinge = CGRect(x: 350, y: 0, width: 24, height: 820)
        let duo = ReaderViewportLayout(size: size, divisions: [hinge])
        XCTAssertTrue(duo.comicCanSpread)
        XCTAssertEqual(duo.comicSinglePane.minX, hinge.maxX)
        XCTAssertEqual(duo.left.maxX, hinge.minX)
        XCTAssertEqual(duo.right?.minX, hinge.maxX)
        let horizontal = CGRect(x: 0, y: 450, width: 780, height: 20)
        let folded = ReaderViewportLayout(size: size, divisions: [horizontal])
        XCTAssertFalse(folded.comicCanSpread)
        XCTAssertEqual(folded.comicSinglePane.maxY, horizontal.minY)
        XCTAssertFalse(ReaderViewportLayout(size: size).comicCanSpread)
        let desktop = ReaderViewportLayout(size: CGSize(width: 1200, height: 820))
        XCTAssertTrue(desktop.comicCanSpread)
        XCTAssertEqual(desktop.comicSinglePane.size, desktop.size)
    }
}
