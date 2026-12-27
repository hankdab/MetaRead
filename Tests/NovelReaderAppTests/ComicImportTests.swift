import XCTest
@testable import NovelReaderApp

final class ComicImportTests: XCTestCase {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    @MainActor
    func testLocalCBZAndNASZIPReopenAfterSaving() async throws {
        let folder = try temporaryFolder()
        let local = folder.appending(path: "雨后.CBZ")
        let remote = folder.appending(path: "雨后.ZIP")
        try ComicFixture.makeFixture(url: local)
        try FileManager.default.copyItem(at: local, to: remote)
        let db = folder.appending(path: "library.sqlite")
        let store = AppStore(loadOnLaunch: false, storageURL: db)
        defer {
            for book in store.books {
                if let copy = book.localURL { store.cache.discardFailedImport(copy) }
                if let cover = book.coverImageURL { try? FileManager.default.removeItem(at: cover) }
            }
        }

        let error = await store.importSelectedFile(local)
        XCTAssertNil(error)
        let first = try XCTUnwrap(store.books.first)
        XCTAssertEqual(first.id, store.selectedBook?.id)
        XCTAssertNotEqual(first.localURL, local)
        XCTAssertEqual(first.fileFormatTitle, "CBZ 漫画")
        XCTAssertEqual(first.pagePositionTitle, "第 1 页")
        let preference = ComicReading(mode: .scroll, rightToLeft: true, doublePage: false)
        store.books[0].comicReading = preference
        store.updateProgress(bookID: first.id, chapterIndex: 0, percentage: 0.625, scrollOffset: 1.25)
        store.commitReadingProgress(bookID: first.id)
        XCTAssertNil(ShelfIndex.filterAfterImport(.reading, book: first))
        XCTAssertNil(ShelfIndex.filterAfterImport(.finished, book: first))
        XCTAssertNil(ShelfIndex.filterAfterImport(nil, book: first))
        XCTAssertEqual(ShelfIndex.filterAfterImport(.unread, book: first), .unread)

        let connection = NASConnection(name: "测试书库", kind: .webDAV, baseURL: folder,
                                       username: "", password: "", isEnabled: true)
        let item = NASItem(name: remote.lastPathComponent, url: remote, isDirectory: false, size: nil, modifiedAt: nil)
        await store.importNASItem(item, from: connection)
        try await store.flushSave()
        let saved = try SQLiteLibraryStorage(fileURL: db).load().books
        XCTAssertEqual(saved.map(\.format), [.cbz, .cbz])
        let second = try XCTUnwrap(saved.first)
        XCTAssertNil(second.comicReading)
        XCTAssertEqual(saved.last?.comicReading, preference)
        XCTAssertEqual(saved.last?.progress.scrollOffset, 1.25)
        XCTAssertEqual(saved.last?.progress.percentage, 0.625)
        XCTAssertEqual(second.sourceName, connection.name)
        XCTAssertEqual(store.downloads.first?.bookID, second.id)
        XCTAssertEqual(store.selectedBook?.id, second.id)
        XCTAssertEqual(second.fileFormatTitle, "ZIP 漫画")
        XCTAssertNotEqual(second.localURL, remote)
        XCTAssertNotEqual(second.localURL, first.localURL)
        for var book in saved {
            XCTAssertTrue(book.isFullyAvailableOffline)
            let url = try XCTUnwrap(book.resolvedLocalURL)
            XCTAssertEqual(try ComicArchive(url: url).pageCount, 2)
            book.progress.scrollOffset = 1.25
            XCTAssertEqual(book.pagePositionTitle, "第 2 页")
            book.localURL = nil
            XCTAssertFalse(book.isFullyAvailableOffline)
        }

        let invalid = Data("损坏的同名压缩包".utf8)
        try invalid.write(to: local)
        let failure = await store.importSelectedFile(local)
        XCTAssertNotNil(failure)
        XCTAssertEqual(store.books.map(\.id), saved.map(\.id))
        XCTAssertEqual(try Data(contentsOf: local), invalid)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(first.localURL)), try Data(contentsOf: remote))
    }

    #if os(macOS)
    func testMacMigrationCopiesOriginalZIPAndSkipsMissingComic() throws {
        let folder = try temporaryFolder()
        let source = folder.appending(path: "旧版/NovelReaderApp")
        let target = folder.appending(path: "新版/NovelReaderApp")
        let url = source.appending(path: "Cache/\(UUID())/傍晚.zip")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try ComicFixture.makeFixture(url: url)
        var book = try ComicBookParser().parse(url: url, author: "测试", sourceName: "本地")
        if let cover = book.coverImageURL { try FileManager.default.removeItem(at: cover) }
        book.coverImageURL = nil
        book.progress.scrollOffset = 1.25
        var missing = book
        missing.id = UUID()
        missing.localURL = source.appending(path: "Cache/遗失.cbz")
        let db = source.appending(path: "library.sqlite")
        try SQLiteLibraryStorage(fileURL: db).save(.init(books: [book, missing], sources: [], nasConnections: [],
                                                          downloads: [], readerTheme: .classic))

        let batch = try MacLibraryMigration.read(from: source, into: target, excluding: [])
        XCTAssertEqual(batch.skipped, 1)
        XCTAssertEqual(batch.books.map(\.id), [book.id])
        let copy = try XCTUnwrap(batch.books.first?.localURL)
        XCTAssertNotEqual(copy, url)
        XCTAssertEqual(batch.books.first?.progress.scrollOffset, 1.25)
        XCTAssertEqual(try Data(contentsOf: copy), try Data(contentsOf: url))
        XCTAssertEqual(try ComicArchive(url: copy).pageCount, 2)
    }
    #endif
}
