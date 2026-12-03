import CoreText
import Foundation
import XCTest
import SwiftUI
#if os(macOS)
import AppKit
#endif
@testable import NovelReaderApp

@MainActor
final class ShelfAndFontTests: XCTestCase {
    func testArcPanesAvoidVerticalAndHorizontalFolds() {
        let landscape = CGSize(width: 880, height: 620)
        let verticalFold = CGRect(x: 430, y: 0, width: 40, height: 620)
        let wide = ShelfArcViewport(size: landscape, divisions: [verticalFold])
        XCTAssertTrue(wide.separatePane)
        XCTAssertFalse(wide.stackedPanes)
        XCTAssertLessThan(wide.wheel.maxX, verticalFold.minX)
        XCTAssertGreaterThan(wide.details.minX, verticalFold.maxX)
        XCTAssertLessThanOrEqual(wide.details.maxX, landscape.width)
        let portrait = CGSize(width: 620, height: 880)
        let horizontalFold = CGRect(x: 0, y: 420, width: 620, height: 40)
        let tall = ShelfArcViewport(size: portrait, divisions: [horizontalFold])
        XCTAssertTrue(tall.separatePane)
        XCTAssertTrue(tall.stackedPanes)
        XCTAssertEqual(tall.details.midX, portrait.width / 2)
        XCTAssertTrue(tall.layout.topCentered)
        XCTAssertLessThan(tall.wheel.maxY, horizontalFold.minY)
        XCTAssertGreaterThan(tall.details.minY, horizontalFold.maxY)
        XCTAssertLessThanOrEqual(tall.details.maxY, portrait.height)
    }

    func testArcIgnoresOffscreenOrInvalidDivisions() {
        let size = CGSize(width: 360, height: 600)
        let baseline = ShelfArcViewport(size: size)
        XCTAssertEqual(ShelfArcViewport(size: size, divisions: [.null, .zero, CGRect(x: 900, y: 0, width: 40, height: 600)]), baseline)
        XCTAssertTrue(baseline.separatePane)
        XCTAssertTrue(baseline.stackedPanes)
        XCTAssertLessThanOrEqual(baseline.wheel.maxY, baseline.details.minY)
    }

    func testTopArcUsesUpperMidpointAndExtractsOnlyCenterDownward() {
        for size in [CGSize(width: 669, height: 370), CGSize(width: 620, height: 300)] {
            let layout = BookArcLayout(size: size, separatePane: true, topCentered: true)
            let radians = abs(BookArcLayout.tilt) * .pi / 180
            let halfWidth = layout.coverWidth * (cos(radians) + 1.5 * sin(radians)) / 2
            let halfHeight = layout.coverWidth * (sin(radians) + 1.5 * cos(radians)) / 2
            for offset in [-2.0, -1, 0, 1, 2] {
                let base = layout.center(relative: offset, extracted: false)
                let point = layout.center(relative: offset)
                XCTAssertEqual(layout.origin, CGPoint(x: size.width / 2, y: 0))
                XCTAssertEqual(hypot(base.x - layout.origin.x, base.y - layout.origin.y), layout.radius, accuracy: 0.001)
                XCTAssertEqual(base.x + layout.center(relative: -offset, extracted: false).x, size.width, accuracy: 0.001)
                XCTAssertEqual(point.x, base.x)
                XCTAssertEqual(point.y - base.y, offset == 0 ? layout.extraction : 0, accuracy: 0.001)
                XCTAssertGreaterThanOrEqual(point.x - halfWidth, 0)
                XCTAssertLessThanOrEqual(point.x + halfWidth, size.width)
                XCTAssertGreaterThanOrEqual(point.y - halfHeight, 0)
                XCTAssertLessThanOrEqual(point.y + halfHeight, size.height)
            }
            XCTAssertEqual(layout.dragSteps(from: layout.center(relative: 0, extracted: false),
                                           to: layout.center(relative: 1, extracted: false)), 1, accuracy: 0.001)
        }
    }

    func testTopArcSupportsTenDistinctBooksWithinPane() {
        for size in [CGSize(width: 669, height: 370), CGSize(width: 620, height: 300), CGSize(width: 620, height: 210)] {
            assertTopArcFits(size)
        }
    }

    private func assertTopArcFits(_ size: CGSize) {
        for count in [1, 2, 3, 5, 6, 7, 8, 9, 10, 20, 1000] {
            let layout = BookArcLayout(size: size, separatePane: true, topCentered: true, bookCount: count)
            let slots = BookRingLayout.slots(count: count, selected: count - 1, limit: 10)
            XCTAssertEqual(slots.count, min(count, 10))
            XCTAssertEqual(Set(slots.map(\.index)).count, slots.count)
            XCTAssertEqual(layout.visibleCount, min(count, 10))
            XCTAssertGreaterThan(layout.coverWidth, 0)
            let radians = abs(BookArcLayout.tilt) * .pi / 180
            let halfWidth = layout.coverWidth * (cos(radians) + 1.5 * sin(radians)) / 2
            let halfHeight = layout.coverWidth * (sin(radians) + 1.5 * cos(radians)) / 2
            for slot in slots {
                let point = layout.center(relative: Double(slot.offset))
                XCTAssertGreaterThanOrEqual(point.x - halfWidth, 8 - 0.001)
                XCTAssertLessThanOrEqual(point.x + halfWidth, size.width - 8 + 0.001)
                XCTAssertGreaterThanOrEqual(point.y - halfHeight, 4 - 0.001)
                XCTAssertLessThanOrEqual(point.y + halfHeight, size.height - 4 + 0.001)
            }
        }
    }

    func testVisibleArcCoversStayInsideVerticalBounds() {
        for size in [CGSize(width: 350, height: 620), CGSize(width: 620, height: 300), CGSize(width: 420, height: 620)] {
            for separate in [true, false] {
                let layout = BookArcLayout(size: size, separatePane: separate)
                let radians = abs(BookArcLayout.tilt) * .pi / 180
                let halfHeight = layout.coverWidth * (sin(radians) + 1.5 * cos(radians)) / 2
                for offset in [-2.0, -1, 0, 1, 2] {
                    let center = layout.center(relative: offset)
                    XCTAssertGreaterThanOrEqual(center.x - layout.tiltedHalfWidth, 12 - 0.001)
                    XCTAssertGreaterThanOrEqual(center.y - halfHeight, 0)
                    XCTAssertLessThanOrEqual(center.y + halfHeight, size.height)
                }
            }
        }
    }

    func testArcUsesLeftMidpointAndSymmetricSpacing() {
        for size in [CGSize(width: 320, height: 500), CGSize(width: 400, height: 620),
                     CGSize(width: 860, height: 620), CGSize(width: 620, height: 860)] {
            let layout = BookArcLayout(size: size)
            for offset in [-2.0, -1, 0, 1, 2] {
                let point = layout.center(relative: offset, extracted: false)
                XCTAssertEqual(hypot(point.x - layout.origin.x, point.y - layout.origin.y), layout.radius, accuracy: 0.001)
                let mirror = layout.center(relative: -offset, extracted: false)
                XCTAssertEqual(point.x, mirror.x, accuracy: 0.001)
                XCTAssertEqual(point.y + mirror.y, size.height, accuracy: 0.001)
            }
            XCTAssertGreaterThanOrEqual(size.width - layout.detailsLeading - 16, max(188, size.width * 0.55) - 0.001)
        }
    }

    func testOnlyCenterBookExtractsAndTiltIsUniform() {
        let layout = BookArcLayout(size: CGSize(width: 400, height: 620))
        XCTAssertEqual(BookArcLayout.tilt, -8)
        XCTAssertEqual(layout.prominence(0), 1)
        for offset in [-2.0, -1, 1, 2] {
            XCTAssertEqual(layout.prominence(offset), 0)
            XCTAssertEqual(layout.center(relative: offset), layout.center(relative: offset, extracted: false))
        }
        XCTAssertEqual(layout.center(relative: 0).x - layout.center(relative: 0, extracted: false).x,
                       layout.extraction, accuracy: 0.001)
        XCTAssertEqual(layout.center(relative: 0).y, layout.size.height / 2)
    }

    func testArcDragFollowsAngleAndIsBounded() {
        let layout = BookArcLayout(size: CGSize(width: 400, height: 620))
        let middle = layout.center(relative: 0, extracted: false)
        XCTAssertEqual(layout.dragSteps(from: middle, to: layout.center(relative: 1, extracted: false)), 1, accuracy: 0.001)
        XCTAssertEqual(layout.dragSteps(from: middle, to: layout.center(relative: -1, extracted: false)), -1, accuracy: 0.001)
        XCTAssertTrue(layout.dragSteps(from: .zero, to: .zero).isFinite)
    }

    func testEvenBookCountDoesNotFlipAntipodalSlotAcrossSelections() {
        for count in [6, 10] {
            for selection in -count...count {
                let slots = BookRingLayout.slots(count: count, selected: selection, limit: count)
                for phase in [-0.49, 0, 0.49] {
                    let offsets = slots.map { BookRingLayout.arcOffset($0.offset, position: Double(selection) + phase, count: count) }
                    XCTAssertTrue(zip(offsets, offsets.dropFirst()).allSatisfy { $0 < $1 })
                    XCTAssertEqual(offsets.last!, Double(count / 2) - phase, accuracy: 0.001)
                }
                let tail = slots.last!.offset
                XCTAssertEqual(BookRingLayout.edgeOpacity(tail, relative: Double(tail) + 0.5, visible: count), 0)
                let head = slots.first!.offset
                XCTAssertEqual(BookRingLayout.edgeOpacity(head, relative: Double(head) - 0.5, visible: count), 0)
            }
        }
    }

    func testOuterAndLandscapeArcReserveReadableSpace() {
        let size = CGSize(width: 466, height: 680)
        for count in [1, 2, 3, 5, 6, 7, 10, 1000] {
            for separate in [false, true] {
                let layout = BookArcLayout(size: size, separatePane: separate, bookCount: count)
                XCTAssertEqual(layout.visibleCount, min(count, separate ? 7 : 5))
                for slot in BookRingLayout.slots(count: count, selected: count - 1, limit: layout.visibleCount) {
                    let p = layout.center(relative: Double(slot.offset))
                    XCTAssertGreaterThanOrEqual(p.x - layout.tiltedHalfWidth, 12 - 0.001)
                    XCTAssertLessThanOrEqual(p.x + layout.tiltedHalfWidth, size.width)
                }
                if !separate {
                    XCTAssertGreaterThanOrEqual(ShelfArcViewport(size: size, bookCount: count).details.width,
                                                max(188, size.width * 0.55) - 0.001)
                }
                if count == 1 {
                    XCTAssertEqual(layout.extraction, 0)
                    XCTAssertEqual(layout.dragSteps(from: .zero, to: CGPoint(x: 100, y: 80)), 0)
                }
                XCTAssertEqual(layout.depthFalloff(0), 1)
                XCTAssertGreaterThan(layout.depthFalloff(-1), layout.depthFalloff(1.5))
                XCTAssertEqual(layout.depthFalloff(-2), 0)
            }
        }
    }

    func testSynopsisOnlyStripsLabeledMetadata() {
        let labeled = ShelfSynopsis("🏷️ 标签：群像、仙侠、群像、成长、其他\n🧨 简介：第一段。\n第二段。")
        XCTAssertEqual(labeled.tags, ["群像", "仙侠", "成长"])
        XCTAssertEqual(labeled.body, "第一段。\n第二段。")
        XCTAssertEqual(ShelfSynopsis("标签: 仙侠 | 群像 简介: 山中一日。").body, "山中一日。")
        XCTAssertEqual(ShelfSynopsis("简介：").body, "")
        XCTAssertEqual(ShelfSynopsis("　🏷️  标签：仙侠\n　\u{200B}\n　🔖   简介：山中一日。").body, "山中一日。")
        XCTAssertEqual(ShelfSynopsis("这不是简介：这是正文。").body, "这不是简介：这是正文。")
    }

    func testRingWrapsBothDirections() {
        XCTAssertEqual(BookRingLayout.wrapped(-1, count: 7), 6)
        XCTAssertEqual(BookRingLayout.wrapped(7, count: 7), 0)
        XCTAssertEqual(BookRingLayout.wrapped(-15, count: 7), 6)
        XCTAssertEqual(BookRingLayout.wrapped(1, count: 0), 0)
        XCTAssertEqual(BookRingLayout.distance(0, from: 5, count: 6), 1)
        XCTAssertEqual(BookRingLayout.distance(5, from: 0, count: 6), -1)
        XCTAssertEqual(BookRingLayout.distance(0, from: 5.5, count: 6), 0.5)
        XCTAssertEqual(BookRingLayout.distance(0, from: 6, count: 6), 0)
    }

    func testRingNeverDuplicatesBooksAndBoundsVisibleWork() {
        XCTAssertTrue(BookRingLayout.slots(count: 0, selected: 0).isEmpty)
        for count in [1, 2, 3, 4, 6, 7, 8, 1000] {
            for selected in [0, count - 1] {
                let slots = BookRingLayout.slots(count: count, selected: selected)
                XCTAssertEqual(slots.count, min(7, count))
                XCTAssertEqual(Set(slots.map(\.index)).count, slots.count)
                XCTAssertEqual(slots.first(where: { $0.offset == 0 })?.index, selected)
                XCTAssertTrue(slots.allSatisfy { (0..<count).contains($0.index) })
            }
        }
    }

    func testBundledClassicalFontsReallyRegisterAndContainChinese() throws {
        ReaderFontLibrary.registerAtStartup()
        ReaderFontLibrary.registerAtStartup()
        for option in ReaderFontLibrary.classical {
            let url = try XCTUnwrap(ReaderFontLibrary.bundledURL(option.id))
            XCTAssertEqual(ReaderFontLibrary.descriptors(at: url).first?.id, option.id)
            let font = CTFontCreateWithName(option.id as CFString, 22, nil)
            XCTAssertEqual(CTFontCopyPostScriptName(font) as String, option.id)
            let characters = Array("山静日长清风入卷玄鉴仙族，。".utf16)
            var glyphs = [CGGlyph](repeating: 0, count: characters.count)
            XCTAssertTrue(CTFontGetGlyphsForCharacters(font, characters, &glyphs, characters.count))
            XCTAssertTrue(glyphs.allSatisfy { $0 != 0 })
            var theme = ReaderTheme.classic
            theme.customFontName = option.id
            let compact = ReaderTypography.punctuationFont(theme: theme, character: "，")
            XCTAssertEqual(CTFontCopyPostScriptName(compact) as String, option.id)
        }
    }

    func testFontIdentityComesFromMetadataNotFilename() throws {
        let source = try XCTUnwrap(ReaderFontLibrary.bundledURL("ZhuqueFangsong-Regular"))
        let renamed = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).ttf")
        try FileManager.default.copyItem(at: source, to: renamed)
        defer { try? FileManager.default.removeItem(at: renamed) }
        XCTAssertEqual(ReaderFontLibrary.descriptors(at: renamed).first?.id, "ZhuqueFangsong-Regular")
    }

    func testClassicalSelectionSurvivesThemeEncoding() throws {
        var theme = ReaderTheme.classic
        theme.customFontName = "LXGWWenKaiLite-Regular"
        let restored = try JSONDecoder.appDecoder.decode(ReaderTheme.self, from: JSONEncoder.appEncoder.encode(theme))
        XCTAssertEqual(restored.customFontName, theme.customFontName)
        XCTAssertEqual(ReaderFontLibrary.displayName(restored.customFontName!), "霞鹜文楷")
    }

    func testPersonalFontIsNotBundled() {
        XCTAssertFalse(ReaderFontLibrary.classical.contains { $0.id == "FZXBSJW--GB1-0" })
        XCTAssertNil(ReaderFontLibrary.bundledURL("FZXBSJW--GB1-0"))
    }

    func testImportedFontPersistsAndDeduplicatesRenamedFiles() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = try XCTUnwrap(ReaderFontLibrary.bundledURL("ZhuqueFangsong-Regular"))
        let first = try ReaderFontLibrary.install(from: source, in: directory)
        let renamed = directory.appendingPathComponent("renamed.TTF")
        try FileManager.default.copyItem(at: source, to: renamed)
        let duplicate = try ReaderFontLibrary.install(from: renamed, in: directory)
        try FileManager.default.removeItem(at: renamed)
        XCTAssertEqual(first.id, duplicate.id)
        let files = ReaderFontLibrary.importedFiles(in: directory)
        XCTAssertEqual(files.count, 1)
        XCTAssertEqual(ReaderFontLibrary.descriptors(at: try XCTUnwrap(files.first)).first?.id, first.id)
        var theme = ReaderTheme.classic
        theme.customFontName = first.id
        let restored = try JSONDecoder.appDecoder.decode(ReaderTheme.self, from: JSONEncoder.appEncoder.encode(theme))
        XCTAssertEqual(restored.customFontName, first.id)
    }

    func testInvalidFontDoesNotCreateAnImportedCopy() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let invalid = directory.appendingPathComponent("invalid.ttf")
        try Data("not a font".utf8).write(to: invalid)
        let destination = directory.appendingPathComponent("imports")
        XCTAssertThrowsError(try ReaderFontLibrary.install(from: invalid, in: destination))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))
    }

    #if os(macOS)
    func testSelectedBookDetailsKeepRingAnchorStable() {
        let book = Book(title: "剑来", author: "烽火戏诸侯", summary: "简短介绍", coverSymbol: "book", format: .web,
                        sourceName: "测试", localURL: nil, status: .reading,
                        progress: .init(chapterIndex: 0, scrollOffset: 0, percentage: 0.12),
                        chapters: [.init(index: 0, title: "第一章", url: nil, localText: "", isDownloaded: false)],
                        addedAt: .now, updatedAt: .now)
        func height(_ book: Book, width: CGFloat, showsCover: Bool = true) -> CGFloat {
            let host = NSHostingView(rootView: ShelfSelectedBook(book: book, width: width, read: {}, showsCover: showsCover) { EmptyView() }.frame(width: width))
            host.layoutSubtreeIfNeeded()
            return host.fittingSize.height
        }
        for width: CGFloat in [280, 353, 700] {
            let baseline = height(book, width: width)
            var long = book
            long.title = "龙族Ⅴ：悼亡者的归来"
            long.author = "江南"
            long.summary = String(repeating: "龙族的故事仍在继续。", count: 30)
            XCTAssertEqual(height(long, width: width), baseline, accuracy: 0.5)
            long.chapters[0].isDownloaded = true
            long.chapters[0].localText = "缓存正文"
            XCTAssertEqual(height(long, width: width), baseline, accuracy: 0.5)
            var empty = book
            empty.chapters = []
            XCTAssertEqual(height(empty, width: width), baseline, accuracy: 0.5)
        }
        for width: CGFloat in [132, 180, 440] {
            var long = book
            long.title = "龙族Ⅴ：悼亡者的归来"
            long.summary = String(repeating: "龙族的故事仍在继续。", count: 30)
            XCTAssertEqual(height(long, width: width, showsCover: false),
                           height(book, width: width, showsCover: false), accuracy: 0.5)
        }
    }
    #endif
}
