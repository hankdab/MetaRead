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
    func testShelfPanesAvoidVerticalAndHorizontalFolds() {
        let landscape = CGSize(width: 880, height: 620)
        let verticalFold = CGRect(x: 430, y: 0, width: 40, height: 620)
        let wide = ShelfViewport(size: landscape, divisions: [verticalFold])
        XCTAssertFalse(wide.stackedPanes)
        XCTAssertLessThan(wide.gallery.maxX, verticalFold.minX)
        XCTAssertGreaterThan(wide.details.minX, verticalFold.maxX)
        XCTAssertLessThanOrEqual(wide.details.maxX, landscape.width)
        let portrait = CGSize(width: 620, height: 880)
        let horizontalFold = CGRect(x: 0, y: 420, width: 620, height: 40)
        let tall = ShelfViewport(size: portrait, divisions: [horizontalFold])
        XCTAssertTrue(tall.stackedPanes)
        XCTAssertEqual(tall.gallery.minY, 0)
        XCTAssertEqual(tall.filterGap, 0)
        XCTAssertEqual(tall.details.midX, portrait.width / 2)
        XCTAssertLessThan(tall.gallery.maxY, horizontalFold.minY)
        XCTAssertGreaterThan(tall.details.minY, horizontalFold.maxY)
        XCTAssertLessThanOrEqual(tall.details.maxY, portrait.height)
    }

    func testCompactShelfSharesSpareHeightWithoutShrinkingTheBookRow() {
        for size in [CGSize(width: 382, height: 620), CGSize(width: 466, height: 678),
                     CGSize(width: 390, height: 800)] {
            let layout = ShelfViewport(size: size)
            XCTAssertGreaterThan(layout.gallery.minY, layout.filterGap)
            XCTAssertGreaterThan(layout.filterGap, 0)
            XCTAssertEqual(layout.gallery.height - layout.filterGap, size.height / 2, accuracy: 0.01)
            XCTAssertEqual(layout.gallery.maxY, layout.details.minY, accuracy: 0.01)
            XCTAssertGreaterThanOrEqual(layout.details.height, 256)
            XCTAssertEqual(layout.details.maxY, size.height, accuracy: 0.01)
        }
    }

    func testCompactShelfReclaimsSpacingForKeyboardAndLargeType() {
        let size = CGSize(width: 382, height: 620)
        let large = ShelfViewport(size: size, preferredDetailsHeight: 340)
        let keyboard = ShelfViewport(size: CGSize(width: 382, height: 350))
        let tablet = ShelfViewport(size: CGSize(width: 669, height: 870))
        for layout in [large, keyboard, tablet] {
            XCTAssertEqual(layout.gallery.minY, 0)
            XCTAssertEqual(layout.filterGap, 0)
            XCTAssertEqual(layout.details.minY, layout.gallery.maxY)
        }
        XCTAssertGreaterThan(large.details.height, ShelfViewport(size: size).details.height)
    }

    func testShelfIgnoresOffscreenOrInvalidDivisions() {
        let size = CGSize(width: 360, height: 600)
        let baseline = ShelfViewport(size: size)
        XCTAssertEqual(ShelfViewport(size: size, divisions: [.null, .zero, CGRect(x: 900, y: 0, width: 40, height: 600)]), baseline)
        XCTAssertTrue(baseline.stackedPanes)
        XCTAssertLessThanOrEqual(baseline.gallery.maxY, baseline.details.minY)
    }

    func testSpineSizingOnPhoneTabletAndShortWindows() throws {
        for size in [CGSize(width: 320, height: 568), CGSize(width: 390, height: 680),
                     CGSize(width: 466, height: 560), CGSize(width: 669, height: 870),
                     CGSize(width: 710, height: 295), CGSize(width: 1194, height: 760)] {
            let viewport = ShelfViewport(size: size)
            XCTAssertFalse(viewport.gallery.intersects(viewport.details))
            XCTAssertGreaterThan(viewport.details.height, 0)
            let height = viewport.gallery.height - 44 - viewport.filterGap
            let layout = SpineLayout(size: CGSize(width: viewport.gallery.width, height: height))
            let angle = 4.0 * Double.pi / 180
            XCTAssertLessThan(layout.cover * cos(angle) + layout.height * sin(angle), viewport.gallery.width)
            XCTAssertLessThan(layout.height * (cos(angle) + 0.05) + layout.cover * sin(angle), height)
        }
    }

    func testOnlySelectedBookShowsItsCover() throws {
        let layout = SpineLayout(size: CGSize(width: 360, height: 250))
        XCTAssertTrue(layout.slots(count: 0, position: 0).isEmpty)
        for count in [1, 2, 3, 4, 10, 19, 20, 10_000] {
            for index in [0, count - 1] {
                let slots = layout.slots(count: count, position: Double(index))
                XCTAssertEqual(slots.count, min(19, count))
                XCTAssertEqual(Set(slots.map(\.id)).count, slots.count)
                let selected = try XCTUnwrap(slots.first { $0.id == index })
                XCTAssertEqual(selected.x, 0, accuracy: 0.001)
                XCTAssertEqual(selected.binding, 0)
                XCTAssertEqual(selected.front, layout.cover, accuracy: 0.001)
                for slot in slots where slot.id != index {
                    XCTAssertEqual(slot.front, 0)
                    XCTAssertEqual(slot.binding, layout.spine, accuracy: 0.001)
                }
            }
        }
    }

    func testCoverLoadingIncludesTheVisibleBooksAndStopsBeforeDistantSlots() {
        let layout = SpineLayout(size: CGSize(width: 360, height: 250))
        for position in [-0.7, 0, 0.25, 499.5, 999] {
            let slots = layout.slots(count: 1000, position: position)
            let loaded = slots.filter(layout.needsCover)
            XCTAssertLessThan(loaded.count, slots.count)
            for slot in slots where abs(slot.x) - slot.width / 2 <= 180 || slot.turn > 0 {
                XCTAssertTrue(layout.needsCover(slot))
            }
            XCTAssertTrue(loaded.contains { abs($0.x) - $0.width / 2 > 180 })
        }
    }

    func testTurningBooksDoNotOverlapOrDuplicateWhenWrapping() {
        let layout = SpineLayout(size: CGSize(width: 669, height: 350))
        for count in [2, 3, 4, 7, 12, 20, 1000] {
            for step in -20...20 {
                let slots = layout.slots(count: count, position: Double(step) / 10)
                XCTAssertEqual(Set(slots.map(\.id)).count, slots.count)
                XCTAssertEqual(slots.map(\.turn).reduce(0,+), 1, accuracy: 0.0001)
                for (left, right) in zip(slots, slots.dropFirst()) {
                    XCTAssertLessThan(left.x + left.width / 2, right.x - right.width / 2)
                }
            }
        }
    }

    func testAdjacentFacesMeetSymmetricallyAtHalfTurn() throws {
        let layout = SpineLayout(size: CGSize(width: 430, height: 320))
        let pair = layout.slots(count: 8, position: -0.5).filter { $0.turn > 0 }
        XCTAssertEqual(pair.map(\.id), [7, 0])
        XCTAssertEqual(pair.first?.turn, 0.5)
        XCTAssertEqual(try XCTUnwrap(pair.first?.x), -(try XCTUnwrap(pair.last?.x)), accuracy: 0.001)
    }

    func testSpineDragIgnoresVerticalMotionAndLimitsMomentum() {
        let layout = SpineLayout(size: CGSize(width: 400, height: 280))
        func drag(_ x: CGFloat, _ y: CGFloat, _ end: CGFloat, count: Int = 100) -> Int {
            layout.steps(CGSize(width: x, height: y), predicted: CGSize(width: end, height: 0), count: count)
        }
        XCTAssertEqual(drag(10, 30, 200), 0)
        XCTAssertEqual(drag(-15, 0, -18), 0)
        XCTAssertEqual(drag(-25, 0, -240), 1)
        XCTAssertEqual(drag(25, 0, 240), -1)
        XCTAssertEqual(drag(900, 0, 2300), -4)
        XCTAssertEqual(drag(-200, 0, -800, count: 2), 1)
        XCTAssertEqual(drag(-200, 0, -800, count: 1), 0)
    }

    func testProgressRespectsStatusAndClampsDamagedMetadata() {
        XCTAssertEqual(ShelfProgressIcon.fraction(0.21, status: .unread), 0)
        XCTAssertEqual(ShelfProgressIcon.fraction(0.92, status: .finished), 1)
        XCTAssertEqual(ShelfProgressIcon.fraction(0.5, status: .reading), 0.5)
        XCTAssertEqual(ShelfProgressIcon.fraction(.nan, status: .reading), 0)
        XCTAssertEqual(ShelfProgressIcon.fraction(-1, status: .reading), 0)
        XCTAssertEqual(ShelfProgressIcon.fraction(4, status: .reading), 1)
    }

    #if os(macOS)
    func testProgressGlyphFillsFromBlackToWhiteAcrossBookFold() throws {
        for progress in [0.0, 0.25, 0.5, 0.75, 1.0] {
            let renderer = ImageRenderer(content: ShelfProgressIcon(progress: progress))
            renderer.scale = 2
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(renderer.cgImage))
            for x in [0.125, 0.375, 0.625, 0.875] {
                let pixel = bitmap.colorAt(x: Int(Double(bitmap.pixelsWide) / 2 + (x - 0.5) * 60),
                                           y: bitmap.pixelsHigh / 2)
                let color = try XCTUnwrap(pixel?.usingColorSpace(.sRGB))
                for channel in [color.redComponent, color.greenComponent, color.blueComponent] {
                    XCTAssertEqual(channel, x < progress ? 1 : 0, accuracy: 0.05)
                }
            }
        }
    }
    #endif


    func testSynopsisOnlyStripsLabeledMetadata() {
        let labeled = ShelfSynopsis("🏷️ 标签：群像、仙侠、群像、成长、其他\n🧨 简介：第一段。\n第二段。")
        XCTAssertEqual(labeled.tags, ["群像", "仙侠", "成长"])
        XCTAssertEqual(labeled.body, "第一段。\n第二段。")
        XCTAssertEqual(ShelfSynopsis("标签: 仙侠 | 群像 简介: 山中一日。").body, "山中一日。")
        XCTAssertEqual(ShelfSynopsis("简介：").body, "")
        XCTAssertEqual(ShelfSynopsis("　🏷️  标签：仙侠\n　\u{200B}\n　🔖   简介：山中一日。").body, "山中一日。")
        XCTAssertEqual(ShelfSynopsis("这不是简介：这是正文。").body, "这不是简介：这是正文。")
    }

    func testShelfWrapsBothDirections() {
        XCTAssertEqual(ShelfIndex.wrapped(-1, count: 7), 6)
        XCTAssertEqual(ShelfIndex.wrapped(7, count: 7), 0)
        XCTAssertEqual(ShelfIndex.wrapped(-15, count: 7), 6)
        XCTAssertEqual(ShelfIndex.wrapped(1, count: 0), 0)
        XCTAssertEqual(ShelfIndex.distance(0, from: 5, count: 6), 1)
        XCTAssertEqual(ShelfIndex.distance(5, from: 0, count: 6), -1)
        XCTAssertEqual(ShelfIndex.distance(0, from: 5.5, count: 6), 0.5)
        XCTAssertEqual(ShelfIndex.distance(0, from: 6, count: 6), 0)
    }

    func testShelfNeverDuplicatesBooksAndBoundsVisibleWork() {
        XCTAssertTrue(ShelfIndex.slots(count: 0, selected: 0).isEmpty)
        for count in [1, 2, 3, 4, 6, 7, 8, 1000] {
            for selected in [0, count - 1] {
                let slots = ShelfIndex.slots(count: count, selected: selected)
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

    func testShelfSongUsesBundledSimplifiedChineseGlyphs() throws {
        ReaderFontLibrary.registerAtStartup()
        let name = ReaderFontLibrary.song.id
        let url = try XCTUnwrap(ReaderFontLibrary.bundledURL(name))
        XCTAssertEqual(url.pathExtension, "otf")
        XCTAssertEqual(ReaderFontLibrary.displayName(name), "思源宋体")
        let font = CTFontCreateWithName(name as CFString, 16, nil)
        XCTAssertEqual(CTFontCopyPostScriptName(font) as String, name)
        let text = Array("元阅全部在读未读已读城南旧事林海音第一章，。".utf16)
        var glyphs = [CGGlyph](repeating: 0, count: text.count)
        XCTAssertTrue(CTFontGetGlyphsForCharacters(font, text, &glyphs, text.count))
        XCTAssertTrue(glyphs.allSatisfy { $0 != 0 })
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

}
