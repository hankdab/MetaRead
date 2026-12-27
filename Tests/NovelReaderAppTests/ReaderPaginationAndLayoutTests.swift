import Foundation
import SwiftUI
import XCTest
@testable import NovelReaderApp

final class ReaderPaginationAndLayoutTests: XCTestCase {
    func testImageAndPDFReadersReclaimOnlySideStatusSpace() {
        let side = EdgeInsets(top: 0, leading: 0, bottom: 24, trailing: 84)
        XCTAssertTrue(ReaderViewportLayout.hasSideStatusArea(size: .init(width: 382, height: 654), insets: side))
        XCTAssertTrue(ReaderViewportLayout.hasSideStatusArea(size: .init(width: 951, height: 669), insets: side))
        XCTAssertFalse(ReaderViewportLayout.hasSideStatusArea(size: .init(width: 760, height: 360), insets: side))
        let camera = EdgeInsets(top: 0, leading: 56, bottom: 16, trailing: 56)
        XCTAssertFalse(ReaderViewportLayout.hasSideStatusArea(size: .init(width: 760, height: 669), insets: camera))
        XCTAssertFalse(ReaderViewportLayout.hasSideStatusArea(size: .init(width: 390, height: 844), insets: .init()))
    }

    func testDuoSystemRailRefitIsNotUserZoom() {
        XCTAssertTrue(PDFPageTurn.isFitted(scale: 1.09135, estimated: 1.03589, applied: 1.09135))
        XCTAssertFalse(PDFPageTurn.isFitted(scale: 1.18, estimated: 1.03589, applied: 1.09135))
        XCTAssertTrue(PDFPageTurn.isFitted(scale: 1.03589, estimated: 1.03589, applied: 1.09135))
        XCTAssertFalse(PDFPageTurn.isFitted(scale: 0, estimated: 0, applied: 0))
    }

    func testPDFPageTurnRequiresHorizontalIntent() {
        func swipe(_ x: CGFloat, _ y: CGFloat, _ vx: CGFloat = 0, _ vy: CGFloat = 0) -> Int? {
            PDFPageTurn.direction(translation: CGSize(width: x, height: y),
                                  velocity: CGSize(width: vx, height: vy))
        }
        XCTAssertEqual(swipe(-80, 10), 1)
        XCTAssertEqual(swipe(70, -20), -1)
        XCTAssertEqual(swipe(-25, 4, -440), 1)
        XCTAssertEqual(swipe(24, 5, 420), -1)
        XCTAssertNil(swipe(-18, 0, -640))
        XCTAssertNil(swipe(30, 0, -500))
        XCTAssertNil(swipe(30, 0, 500, 750))
        XCTAssertNil(swipe(10, 0))
        XCTAssertNil(swipe(100, 101))
        XCTAssertNil(swipe(-30, 140, -600))
    }

    func testPDFSpreadTurnsRespectCoverAndEitherLeafOfLastSpread() {
        for count in 1...12 {
            for page in 0..<count {
                let spread = (page + 1) / 2
                let next = PDFPageTurn.destination(from: page, step: 1, count: count, spread: true)
                let previous = PDFPageTurn.destination(from: page, step: -1, count: count, spread: true)
                XCTAssertEqual(next.map { ($0 + 1) / 2 }, spread < count / 2 ? spread + 1 : nil)
                XCTAssertEqual(previous.map { ($0 + 1) / 2 }, spread > 0 ? spread - 1 : nil)
                if spread + 1 == count / 2 { XCTAssertEqual(next, count - 1) }
            }
        }
    }

    func testPDFBilingualTurnsOnePageAndStopsAtEitherEdge() {
        XCTAssertEqual(PDFPageTurn.destination(from: 2, step: 1, count: 5, spread: false), 3)
        XCTAssertEqual(PDFPageTurn.destination(from: 2, step: -1, count: 5, spread: false), 1)
        XCTAssertNil(PDFPageTurn.destination(from: 0, step: -1, count: 5, spread: false))
        XCTAssertNil(PDFPageTurn.destination(from: 4, step: 1, count: 5, spread: false))
        XCTAssertNil(PDFPageTurn.destination(from: -1, step: 1, count: 0, spread: true))
    }

    func testProgressPanelShowsTheFractionReadWithinTheChapter() {
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 0, count: 1, chapterFraction: 0), 0)
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 0, count: 1, chapterFraction: 0.42), 0.42)
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 1, count: 3, chapterFraction: 0.5), 0.5)
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 2, count: 3, chapterFraction: 0), 2.0 / 3)
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 2, count: 3, chapterFraction: 1), 1)
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: -1, count: 0, chapterFraction: 0), 0)
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 0, count: 3, chapterFraction: .nan), 0)
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 20, count: 2, chapterFraction: 2), 1)
    }

    func testProgressPanelPreservesPDFPageProgress() {
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 0, count: 1, chapterFraction: nil), 1)
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 1, count: 3, chapterFraction: nil), 0.5)
        XCTAssertEqual(ReaderProgressDisplay.fraction(index: 2, count: 3, chapterFraction: nil), 1)
    }

    func testReaderRecoveryMessagesDistinguishLocalAndNetworkSources() {
        for missingCatalog in [true, false] {
            for format in [BookFormat.txt, .epub] {
                let guidance = ReaderEmptyCopy.guidance(format: format, missingCatalog: missingCatalog)
                XCTAssertFalse(guidance.contains("服务器"))
                XCTAssertTrue(guidance.contains("导入"))
            }
            XCTAssertTrue(ReaderEmptyCopy.guidance(format: .web, missingCatalog: missingCatalog).contains("书源"))
        }
    }

    private func chapter(_ content: String) -> Chapter {
        Chapter(index: 0, title: "卷一　入山", url: nil, localText: content, isDownloaded: true)
    }

    func testPaginationPartitionsUTF16WithoutChangingText() throws {
        for body in ["一行短文。", String(repeating: "风起，云归。𠮷与👩🏽‍🚀同行！", count: 220) + "\r\n\n　第二段。\n"] {
            let source = chapter(body)
            let document = ReaderTypographyEngine.shared.document(chapter: source, theme: .classic)
            let size = CGSize(width: 265, height: 330)
            let result = ReaderPaginator.shared.paginate(document, pageSize: size)
            XCTAssertTrue(result === ReaderPaginator.shared.paginate(document, pageSize: size))
            XCTAssertTrue(try XCTUnwrap(result.pages.first).isFirstPage)
            XCTAssertEqual(result.pages.count == 1, body == "一行短文。")
            var offset = 0
            for page in result.pages {
                XCTAssertEqual(page.nsRange.location, offset)
                XCTAssertGreaterThan(page.nsRange.length, 0)
                XCTAssertEqual(page.text.length, page.nsRange.length)
                offset = NSMaxRange(page.nsRange)
            }
            XCTAssertEqual(offset, document.text.length)
            XCTAssertEqual(result.pages.map(\.text.string).joined(), source.title + "\n" + body)
        }
    }

    func testAnchorSurvivesFontAndViewportChanges() throws {
        let source = chapter(String(repeating: "拨开竹叶，月光落在石阶上。\n", count: 120))
        let engine = ReaderTypographyEngine.shared
        let paginator = ReaderPaginator.shared
        let original = paginator.paginate(engine.document(chapter: source, theme: .classic),
                                          pageSize: .init(width: 330, height: 470))
        var larger = ReaderTheme.classic
        larger.fontSize = 28
        let reflow = paginator.paginate(engine.document(chapter: source, theme: larger),
                                        pageSize: .init(width: 240, height: 390))
        XCTAssertGreaterThan(reflow.pages.count, original.pages.count)
        for (index, page) in original.pages.enumerated() {
            XCTAssertEqual(original.pageIndex(anchorLocation: page.nsRange.location), index)
            XCTAssertEqual(original.pageIndex(anchorLocation: NSMaxRange(page.nsRange) - 1), index)
            let newIndex = reflow.pageIndex(anchorLocation: page.nsRange.location)
            XCTAssertTrue(NSLocationInRange(page.nsRange.location, reflow.pages[newIndex].nsRange))
        }
        XCTAssertEqual(reflow.pageIndex(anchorLocation: Int.max), reflow.pages.count - 1)
        XCTAssertEqual(reflow.pageIndex(anchorLocation: -10), 0)
    }

    func testTypographyCacheTracksContentAndStyleAndPreservesWhitespace() {
        var source = chapter("　原文， A。\r\n\n𠮷。")
        var theme = ReaderTheme.classic
        let engine = ReaderTypographyEngine.shared
        let doc = engine.document(chapter: source, theme: theme)
        theme.readingMode = .scroll
        XCTAssertTrue(doc === engine.document(chapter: source, theme: theme))
        XCTAssertEqual(doc.text.string, source.title + "\n" + source.localText)
        let font = engine.punctuationFont(theme: theme, character: "，")
        XCTAssertTrue(font === engine.punctuationFont(theme: theme, character: "，"))
        theme.effectiveCharacterSpacing += 1
        XCTAssertFalse(doc === engine.document(chapter: source, theme: theme))
        source.localText += "变"
        XCTAssertFalse(doc === engine.document(chapter: source, theme: .classic))
        source.localText.removeLast()
        source.title += "新"
        XCTAssertFalse(doc === engine.document(chapter: source, theme: .classic))
    }

    func testCompactAndTallLayoutsCenterAndClearHorizontalFold() {
        let outer = ReaderViewportLayout(size: .init(width: 393, height: 800))
        XCTAssertNil(outer.right)
        XCTAssertEqual(outer.horizontalMargin, 22)
        XCTAssertEqual(outer.contentSize.width, 349)

        // A narrow safe area leaves the rail inside the screen. Text must clear
        // the rail horizontally and the open jump card vertically.
        let overlay = ReaderOverlayLayout(size: outer.size, trailingSafeArea: 47, topSafeArea: 0, bottomSafeArea: 0)
        XCTAssertFalse(overlay.usesSystemRail)
        XCTAssertEqual(overlay.trailingPadding, 12)
        let railOnly = overlay.readingSize(showsHUD: true, showsScrubber: false)
        XCTAssertLessThan(railOnly.width, outer.size.width - overlay.trailingPadding - overlay.railWidth)
        XCTAssertEqual(railOnly.height, outer.size.height)
        let cardOpen = overlay.readingSize(showsHUD: true, showsScrubber: true)
        XCTAssertLessThan(cardOpen.height, outer.size.height - overlay.bottomPadding - overlay.cardHeight)
        XCTAssertTrue((280...330).contains(overlay.cardWidth))
        XCTAssertEqual(overlay.readingSize(showsHUD: false, showsScrubber: false), outer.size)
        let size = CGSize(width: 669, height: 951)
        let tall = ReaderViewportLayout(size: size)
        XCTAssertNil(tall.right)
        XCTAssertEqual(tall.left.midX, size.width / 2)
        XCTAssertEqual(tall.horizontalMargin, 36)
        XCTAssertEqual(tall.contentSize.width, 597)
        let fold = CGRect(x: 0, y: 475, width: 669, height: 25)
        let tabletop = ReaderViewportLayout(size: size, divisions: [fold])
        XCTAssertNil(tabletop.right)
        XCTAssertFalse(tabletop.left.intersects(fold))
        XCTAssertEqual(tabletop.left.height, 475)
    }

    func testExpandedSpreadsUseBothPanesAndRespectActualSpine() throws {
        let size = CGSize(width: 951, height: 669)
        for inset: CGFloat in [48, 56, 80] {
            let overlay = ReaderOverlayLayout(size: size, trailingSafeArea: inset, topSafeArea: 36, bottomSafeArea: 18)
            XCTAssertTrue(overlay.usesSystemRail)
            XCTAssertGreaterThanOrEqual(overlay.railWidth, 44)
            XCTAssertEqual(overlay.railWidth + 2 * overlay.trailingPadding, inset)
            XCTAssertEqual(overlay.topPadding, 164)
            XCTAssertEqual(overlay.bottomPadding, 28)
            XCTAssertEqual(overlay.readingSize(showsHUD: true, showsScrubber: false), size)
            XCTAssertEqual(overlay.readingSize(showsHUD: true, showsScrubber: true).width, size.width)
        }
        let fold = CGRect(x: 424, y: 0, width: 39, height: size.height)
        for divisions in [[], [fold]] {
            let layout = ReaderViewportLayout(size: size, divisions: divisions)
            let right = try XCTUnwrap(layout.right)
            let spine = try XCTUnwrap(layout.spine)
            XCTAssertEqual(layout.left.minX, 0)
            XCTAssertEqual(layout.left.maxX, spine.minX)
            XCTAssertEqual(right.minX, spine.maxX)
            XCTAssertEqual(right.maxX, size.width)
            XCTAssertGreaterThan(layout.contentSize.width, 300)
            if divisions.isEmpty { XCTAssertEqual(spine.width, 28); XCTAssertEqual(right.width, layout.left.width) }
            else { XCTAssertEqual(spine, fold) }
        }
        XCTAssertNil(ReaderViewportLayout(size: size, dualPage: false).right)
        let shelf = ShelfViewport(size: size)
        XCTAssertFalse(shelf.stackedPanes)
        XCTAssertGreaterThan(shelf.details.width, size.width * 0.5)
    }

    func testExpandedScrollSidebarAndCenteredColumn() throws {
        let size = CGSize(width: 951, height: 669)
        let fold = CGRect(x: 424, y: 0, width: 39, height: 669)
        let open = ReaderViewportLayout(size: size, divisions: [fold], mode: .scroll)
        XCTAssertEqual(try XCTUnwrap(open.sidebar).maxX, fold.minX)
        XCTAssertEqual(open.left.minX, fold.maxX)
        XCTAssertEqual(open.left.maxX, size.width)
        let closed = ReaderViewportLayout(size: size, divisions: [fold], mode: .scroll, showSidebar: false)
        XCTAssertNil(closed.sidebar)
        XCTAssertEqual(closed.left.midX, size.width / 2)
        XCTAssertEqual(closed.contentSize.width, 680)
    }

    func testLegacyThemeAndNewModeRoundTrip() throws {
        var raw = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ReaderTheme.classic)) as? [String: Any])
        raw.removeValue(forKey: "readingModeRawValue")
        raw.removeValue(forKey: "dualPageWhenUnfolded")
        var theme = try JSONDecoder().decode(ReaderTheme.self, from: JSONSerialization.data(withJSONObject: raw))
        XCTAssertEqual(theme.readingMode, .paged)
        XCTAssertTrue(theme.effectiveDualPageWhenUnfolded)
        theme.readingMode = .scroll
        theme.effectiveDualPageWhenUnfolded = false
        let saved = try JSONDecoder().decode(ReaderTheme.self, from: JSONEncoder().encode(theme))
        XCTAssertEqual(saved.readingMode, .scroll)
        XCTAssertFalse(saved.effectiveDualPageWhenUnfolded)
    }

    @MainActor
    func testCoverCacheReusesDecodedImageAfterLocalFileIsGone() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/aX8AAAAASUVORK5CYII="))
        try png.write(to: url)
        let decoded = await BookCoverImageCache.shared.asset(for: url)
        let original = try XCTUnwrap(decoded)
        XCTAssertNotNil(original.artwork)
        try FileManager.default.removeItem(at: url)
        let cached = await BookCoverImageCache.shared.asset(for: url)
        XCTAssertTrue(original === cached)
        XCTAssertTrue(original.image === cached?.image)
    }

    @MainActor
    func testReplacedCoverRefreshesBothFacesAndDropsBrokenImages() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/aX8AAAAASUVORK5CYII="))
        try png.write(to: url)
        let cache = BookCoverImageCache.shared
        let first = await cache.asset(for: url)
        let original = try XCTUnwrap(first)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1234)], ofItemAtPath: url.path)
        let second = await cache.asset(for: url)
        let refreshed = try XCTUnwrap(second)
        XCTAssertTrue(original.image !== refreshed.image)
        XCTAssertTrue(original.artwork?.strip !== refreshed.artwork?.strip)
        try Data("invalid cover".utf8).write(to: url, options: .atomic)
        let invalid = await cache.asset(for: url)
        XCTAssertNil(invalid)
        XCTAssertNil(cache.cachedAsset(for: url))
    }

    @MainActor
    func testProgressCoalescesAndSurvivesSQLiteReload() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "test.sqlite")
        let store = AppStore(loadOnLaunch: false, storageURL: url)
        let book = Book(title: "测试", author: "", summary: "", coverSymbol: "book", format: .txt,
                        sourceName: "", localURL: nil, status: .reading,
                        progress: .init(chapterIndex: 0, scrollOffset: 0, percentage: 0),
                        chapters: [chapter("长文")], addedAt: .now, updatedAt: .now)
        store.books = [book]
        for offset in 1...20 {
            store.updateProgress(bookID: book.id, chapterIndex: 0, percentage: Double(offset) / 100, scrollOffset: Double(offset))
        }
        XCTAssertEqual(store.books[0], book)
        store.commitReadingProgress(bookID: book.id)
        try await store.flushSave()
        let saved = try XCTUnwrap(SQLiteLibraryStorage(fileURL: url).load().books.first)
        XCTAssertEqual(saved.progress.scrollOffset, 20)
        XCTAssertEqual(saved.progress.percentage, 0.2)
        let updated = store.books[0].updatedAt
        store.updateProgress(bookID: book.id, chapterIndex: 0, percentage: 0.2, scrollOffset: 20)
        store.commitReadingProgress(bookID: book.id)
        XCTAssertEqual(store.books[0].updatedAt, updated)
    }

    func testTwoFingerSidebarSwipeDetectsLeftDismissAndRightReveal() {
        XCTAssertEqual(TwoFingerSidebarGesture.targetVisibility(translation: CGPoint(x: -50, y: 8), velocity: .zero), false)
        XCTAssertEqual(TwoFingerSidebarGesture.targetVisibility(translation: CGPoint(x: -20, y: 2), velocity: CGPoint(x: -360, y: 0)), false)
        XCTAssertEqual(TwoFingerSidebarGesture.targetVisibility(translation: CGPoint(x: 48, y: -10), velocity: .zero), true)
        XCTAssertEqual(TwoFingerSidebarGesture.targetVisibility(translation: CGPoint(x: 20, y: 2), velocity: CGPoint(x: 340, y: 0)), true)
        XCTAssertNil(TwoFingerSidebarGesture.targetVisibility(translation: CGPoint(x: -10, y: -80), velocity: CGPoint(x: 0, y: -400)))
        XCTAssertNil(TwoFingerSidebarGesture.targetVisibility(translation: CGPoint(x: -12, y: 2), velocity: CGPoint(x: -40, y: 0)))
    }

    @MainActor
    func testPDFCanvasUsesNeutralBackdropForLightThemes() {
        XCTAssertEqual(PDFReaderView.canvasHex(for: "#F4ECD8"), "#F3F4F6")
        XCTAssertEqual(PDFReaderView.canvasHex(for: "#FAF8F4"), "#F3F4F6")
        XCTAssertEqual(PDFReaderView.canvasHex(for: "#161719"), "#161719")
        XCTAssertEqual(PDFReaderView.canvasHex(for: "#1B1D1F"), "#161719")
    }
}
