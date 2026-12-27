import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import NovelReaderApp

enum ComicFixture {
    static func makeFixture(url: URL) throws {
        try write([("2.png", image(width: 24)), ("1.png", image(width: 12))], to: url)
    }

    static func image(width: Int, height: Int = 40, type: UTType = .png) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.8, green: 0.4, blue: 0.1, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let output = try XCTUnwrap(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(output, try XCTUnwrap(context.makeImage()), nil)
        XCTAssertTrue(CGImageDestinationFinalize(output))
        return data as Data
    }

    static func write(_ files: [(String, Data)], to url: URL, stored: Bool = false) throws {
        let root = url.deletingLastPathComponent().appending(path: UUID().uuidString, directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        for (name, data) in files {
            let file = root.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: file)
        }
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = root
        zip.arguments = ["-q", "-X", stored ? "-0" : "-9", url.path] + files.map(\.0)
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
    }
}

final class ComicArchiveTests: XCTestCase {
    private func destination(_ name: String = "sample.cbz") throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root.appending(path: name)
    }

    func testNaturalOrderingFoldersCoverAndOriginalFile() throws {
        let url = try destination("森间列车.cbz")
        let page = try ComicFixture.image(width: 18)
        try ComicFixture.write([
            ("卷10/1.png", page), (".hidden/0.png", page), ("__MACOSX/1.png", page),
            ("卷2/10.png", ComicFixture.image(width: 16)), ("卷2/2.JPG", ComicFixture.image(width: 14, type: .jpeg)),
            ("卷2/1.png", ComicFixture.image(width: 12, height: 720)), ("卷2/._1.png", page),
            ("ComicInfo.xml", Data("<ComicInfo/>".utf8))
        ], to: url)
        let original = try Data(contentsOf: url)
        let archive = try ComicArchive(url: url)
        XCTAssertEqual(archive.pageCount, 4)
        XCTAssertEqual(try (0..<4).map { try archive.pageSize(at: $0).width }, [12, 14, 16, 18])
        XCTAssertEqual(try archive.image(at: 0, maxPixelSize: 320).height, 320)
        XCTAssertThrowsError(try archive.image(at: -1, maxPixelSize: 80))
        XCTAssertThrowsError(try archive.pageSize(at: 4))
        let book = try ComicBookParser().parse(url: url, author: "作者", sourceName: "漫画测试")
        let cover = try XCTUnwrap(book.coverImageURL)
        defer { try? FileManager.default.removeItem(at: cover) }
        XCTAssertEqual(book.title, "森间列车")
        XCTAssertEqual(book.format, .cbz)
        XCTAssertEqual(book.localURL, url)
        XCTAssertEqual(book.chapters.map(\.remoteIndex), [0, 3])
        XCTAssertTrue(book.chapters[0].title.contains("卷2"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(cover as CFURL, nil))
        XCTAssertEqual(CGImageSourceCreateImageAtIndex(source, 0, nil)?.height, 600)
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testFlatImageZIPAndLazyBrokenLaterPage() throws {
        let url = try destination("pages.ZIP")
        let bytes = try ComicFixture.image(width: 120)
        var files = (1...20).map { ("\($0).png", bytes) }
        files.append(("21.jpg", Data("not an image".utf8)))
        try ComicFixture.write(files, to: url, stored: true)
        let book = try ComicBookParser().parse(url: url, author: "", sourceName: "本地")
        defer { if let cover = book.coverImageURL { try? FileManager.default.removeItem(at: cover) } }
        XCTAssertEqual(book.chapters.map(\.remoteIndex), [0, 20])
        let comic = try ComicArchive(url: url)
        XCTAssertEqual(try comic.pageSize(at: 19), CGSize(width: 120, height: 40))
        XCTAssertThrowsError(try comic.image(at: 20, maxPixelSize: 100))
    }

    func testRejectsEmptyFakeAndTruncatedComics() throws {
        let noPages = try destination()
        try ComicFixture.write([("notes.txt", Data("nothing".utf8))], to: noPages)
        XCTAssertThrowsError(try ComicArchive(url: noPages))
        let fake = try destination()
        try ComicFixture.write([("cover.png", Data("not a page".utf8))], to: fake)
        XCTAssertThrowsError(try ComicBookParser().parse(url: fake, author: "", sourceName: ""))
        let bytes = try Data(contentsOf: fake)
        try bytes.dropLast(9).write(to: fake)
        XCTAssertThrowsError(try ComicArchive(url: fake))
    }

    func testUnsafePathEncryptedEntryBadChecksumAndOversize() throws {
        let url = try destination()
        try ComicFixture.write([("ab/1.png", ComicFixture.image(width: 50))], to: url, stored: true)
        let original = try Data(contentsOf: url)
        let central = try XCTUnwrap(original.range(of: Data([0x50, 0x4b, 1, 2]))).lowerBound
        for (offset, patch) in [(8, Data([1])), (16, Data([original[central + 16] ^ 0xff])),
                                (24, Data([0, 0, 0, 4])), (46, Data("..".utf8))] {
            var changed = original
            let start = central + offset
            changed.replaceSubrange(start..<(start + patch.count), with: patch)
            try changed.write(to: url, options: .atomic)
            XCTAssertThrowsError(try ComicBookParser().parse(url: url, author: "", sourceName: ""))
        }
    }
}
