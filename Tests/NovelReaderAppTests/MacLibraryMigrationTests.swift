#if os(macOS)
import XCTest
import SQLite3
@testable import NovelReaderApp

final class MacLibraryMigrationTests: XCTestCase {
    private let fm = FileManager.default
    private let fixture = FileManager.default.temporaryDirectory.appending(path: "MacLibraryMigration-\(UUID())")
    private var old: URL { fixture.appending(path: "旧版 Mac/NovelReaderApp") }
    private var new: URL { fixture.appending(path: "沙盒/NovelReaderApp") }
    private var db: URL { old.appending(path: "library.sqlite") }

    override func setUpWithError() throws {
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try fm.createDirectory(at: new, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try fm.removeItem(at: fixture) }

    private func save(_ books: [Book]) throws {
        let library = SQLiteLibraryStorage(fileURL: db)
        try library.save(.init(books: books, sources: [], nasConnections: [], downloads: [], readerTheme: .classic))
    }

    private func makeFile(_ path: String, value: String = "原件") throws -> URL {
        let url = old.appending(path: path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(value.utf8).write(to: url)
        return url
    }

    private func textBook() -> Book {
        var book = PlainTextBookParser().parse(title: "山海之间", author: "测试", text: "第一章\n一只海鸥飞过港口。")
        book.progress.percentage = 0.42
        book.status = .reading
        return book
    }

    func testReadsSplitTextAndProgressAndSkipsDuplicatesAndNetwork() throws {
        let text = textBook()
        var network = textBook()
        network.format = .web
        let existing = textBook()
        try save([text, network, existing, text])
        let before = try Data(contentsOf: db)
        let files = try fm.contentsOfDirectory(atPath: old.path)
        let direct = try SQLiteLibraryStorage(readOnlyLibrary: db.resolvingSymlinksInPath())
        XCTAssertEqual(try direct.localBooksForMigration(excluding: [existing.id]).map(\.id), [text.id])
        let batch = try MacLibraryMigration.read(from: old, into: new, excluding: [existing.id])
        XCTAssertEqual(batch.books.map(\.id), [text.id])
        XCTAssertEqual(batch.books.first?.chapters.first?.localText, "一只海鸥飞过港口。")
        XCTAssertEqual(batch.books.first?.progress.percentage, 0.42)
        let repeated = try MacLibraryMigration.read(from: old, into: new, excluding: [text.id, existing.id])
        XCTAssertTrue(repeated.books.isEmpty)
        XCTAssertEqual(try Data(contentsOf: db), before)
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: old.path), files)
    }

    func testCopiesOriginalsCoversAndReferencedEPUBMediaAndSkipsMissingPDF() throws {
        var pdf = textBook()
        pdf.format = .pdf
        pdf.chapters[0].localText = ""
        pdf.localURL = try makeFile("Cache/合成.pdf")
        pdf.coverImageURL = try makeFile("Covers/封面.png", value: "封面")
        var missing = pdf
        missing.id = UUID()
        missing.localURL = old.appending(path: "Cache/missing.pdf")
        var epub = textBook()
        epub.format = .epub
        epub.localURL = try makeFile("Cache/\(UUID())/合成.epub")
        let marker = String(repeating: "a", count: 64) + "/" + String(repeating: "b", count: 64) + ".png"
        epub.chapters[0].localText += "\n[[yuanyue-img:\(marker)]]\n"
        let image = try makeFile("EPUBMedia/\(marker)", value: "插图")
        try save([pdf, missing, epub])
        let batch = try MacLibraryMigration.read(from: old, into: new, excluding: [])
        XCTAssertEqual(batch.skipped, 1)
        XCTAssertEqual(batch.incomplete, 0)
        XCTAssertEqual(batch.books.map(\.id), [pdf.id, epub.id])
        for book in batch.books {
            let file = try XCTUnwrap(book.localURL)
            XCTAssertTrue(file.path.hasPrefix(new.path + "/Cache/"))
            XCTAssertEqual(try String(contentsOf: file, encoding: .utf8), "原件")
        }
        let cover = try XCTUnwrap(batch.books.first?.coverImageURL)
        XCTAssertEqual(try String(contentsOf: cover, encoding: .utf8), "封面")
        let target = new.appending(path: "EPUBMedia/\(marker)")
        XCTAssertEqual(try Data(contentsOf: target), try Data(contentsOf: image))
        batch.discardCopies()
        XCTAssertFalse(fm.fileExists(atPath: target.path))
        XCTAssertTrue(fm.fileExists(atPath: image.path))
    }

    func testRejectsWrongActiveCurrentAndMalformedFolders() throws {
        XCTAssertThrowsError(try MacLibraryMigration.read(from: old, into: new, excluding: []))
        XCTAssertFalse(fm.fileExists(atPath: db.path))
        try save([textBook()])
        XCTAssertThrowsError(try MacLibraryMigration.read(from: old, into: old, excluding: []))
        let journal = try makeFile("library.sqlite-journal")
        XCTAssertThrowsError(try MacLibraryMigration.read(from: old, into: new, excluding: []))
        try fm.removeItem(at: journal)
        try Data("无效书库".utf8).write(to: db)
        XCTAssertThrowsError(try MacLibraryMigration.read(from: old, into: new, excluding: []))
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: new.path), [])
    }

    @MainActor
    func testLegacyInlineBookAppendsToExistingShelfAndPersistsProgress() async throws {
        let previous = textBook()
        let encoded = try JSONEncoder.appEncoder.encode(["books": [previous]])
            .map { String(format: "%02x", $0) }.joined()
        var handle: OpaquePointer?
        XCTAssertEqual(sqlite3_open(db.path, &handle), SQLITE_OK)
        XCTAssertEqual(sqlite3_exec(handle, """
            CREATE TABLE app_storage(key TEXT PRIMARY KEY, value BLOB);
            INSERT INTO app_storage VALUES ('snapshot', X'\(encoded)');
            """, nil, nil, nil), SQLITE_OK)
        sqlite3_close(handle)
        let target = new.appending(path: "library.sqlite")
        var current = textBook()
        current.progress.percentage = 0.91
        try SQLiteLibraryStorage(fileURL: target).save(
            .init(books: [current], sources: [], nasConnections: [], downloads: [], readerTheme: .classic))
        let store = AppStore(loadOnLaunch: false, storageURL: target)
        XCTAssertFalse(store.didLoadLibrarySuccessfully)
        store.load()
        XCTAssertTrue(store.didLoadLibrarySuccessfully)
        let batch = try MacLibraryMigration.read(from: old, into: new, excluding: Set(store.books.map(\.id)))
        try await store.appendMigratedBooks(batch.books)
        let reloaded = try SQLiteLibraryStorage(fileURL: target).load()
        XCTAssertEqual(reloaded.books.map(\.id), [current.id, previous.id])
        XCTAssertEqual(reloaded.books.map(\.progress.percentage), [0.91, 0.42])
        XCTAssertEqual(reloaded.books.last?.chapters.first?.localText, previous.chapters.first?.localText)
    }

    @MainActor
    func testCancelledMigrationLeavesTargetEmpty() async throws {
        var book = textBook()
        book.localURL = try makeFile("Cache/合成.txt")
        try save([book])
        let source = old, destination = new
        let job = Task.detached {
            withUnsafeCurrentTask { $0?.cancel() }
            return try MacLibraryMigration.read(from: source, into: destination, excluding: [])
        }
        do {
            _ = try await job.value
            XCTFail("已取消的任务不应提交图书")
        } catch is CancellationError {}
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: new.path), [])
    }

    func testDoesNotFollowExternalLinksAndPreservesExistingImages() throws {
        let outside = fixture.appending(path: "outside.pdf")
        try Data("文件夹以外".utf8).write(to: outside)
        let cache = old.appending(path: "Cache")
        try fm.createSymbolicLink(at: cache, withDestinationURL: fixture)
        var pdf = textBook()
        pdf.format = .pdf
        pdf.localURL = cache.appending(path: "outside.pdf")
        var epub = textBook()
        epub.format = .epub
        let marker = String(repeating: "c", count: 64) + "/" + String(repeating: "d", count: 64) + ".png"
        epub.chapters[0].localText += "\n[[yuanyue-img:\(marker)]]\n"
        _ = try makeFile("EPUBMedia/\(marker)", value: "旧图")
        let target = new.appending(path: "EPUBMedia/\(marker)")
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("当前图".utf8).write(to: target)
        try save([pdf, epub])
        let batch = try MacLibraryMigration.read(from: old, into: new, excluding: [])
        XCTAssertEqual(batch.books.map(\.id), [epub.id])
        batch.discardCopies()
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "当前图")
        XCTAssertEqual(try String(contentsOf: outside, encoding: .utf8), "文件夹以外")
    }
}
#endif
