import SQLite3
import XCTest
@testable import NovelReaderApp

final class StorageTests: XCTestCase {
    func testNASConnectionEncodingOmitsPassword() throws {
        let connection = NASConnection(
            name: "家里 NAS",
            kind: .webDAV,
            baseURL: URL(string: "https://nas.local/books/")!,
            username: "reader",
            password: "secret",
            isEnabled: true
        )

        let data = try JSONEncoder.appEncoder.encode(connection)
        let json = String(decoding: data, as: UTF8.self)
        let decoded = try JSONDecoder.appDecoder.decode(NASConnection.self, from: data)

        XCTAssertFalse(json.contains("secret"))
        XCTAssertEqual(decoded.username, "reader")
        XCTAssertEqual(decoded.password, "")
    }

    func testJSONStorageSearchFindsChapterContent() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "library-\(UUID().uuidString).json")
        let storage = JSONLibraryStorage(fileURL: url)
        let book = Book(
            title: "测试书",
            author: "作者",
            summary: "",
            coverSymbol: "book",
            format: .txt,
            sourceName: "测试",
            localURL: nil,
            status: .unread,
            progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
            chapters: [
                Chapter(index: 0, title: "第一章", url: nil, localText: "这里有一个关键字", isDownloaded: true)
            ],
            addedAt: .now,
            updatedAt: .now
        )

        try storage.save(
            LibrarySnapshot(
                books: [book],
                sources: [],
                nasConnections: [],
                downloads: [],
                readerTheme: .classic
            )
        )

        let hits = try storage.search(keyword: "关键字")

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].bookTitle, "测试书")
    }

    func testSQLiteStoragePersistsSnapshotAndFTSSearch() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "library-\(UUID().uuidString).sqlite")
        let storage = SQLiteLibraryStorage(fileURL: url)
        let book = Book(
            title: "SQLite 书",
            author: "作者",
            summary: "",
            coverSymbol: "book",
            format: .txt,
            sourceName: "测试",
            localURL: nil,
            status: .unread,
            progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
            chapters: [
                Chapter(index: 0, title: "第一章", url: nil, localText: "这里有一段可以 searchtoken 搜索的内容", isDownloaded: true)
            ],
            addedAt: .now,
            updatedAt: .now
        )

        try storage.save(
            LibrarySnapshot(
                books: [book],
                sources: [],
                nasConnections: [],
                downloads: [],
                readerTheme: .classic
            )
        )

        let loaded = try storage.load()
        let hits = try storage.search(keyword: "searchtoken")

        XCTAssertEqual(loaded.books.first?.title, "SQLite 书")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.chapterTitle, "第一章")
    }

    func testSQLiteStorageFallsBackForChineseSearch() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "library-\(UUID().uuidString).sqlite")
        let storage = SQLiteLibraryStorage(fileURL: url)
        let book = Book(
            title: "中文书",
            author: "作者",
            summary: "",
            coverSymbol: "book",
            format: .txt,
            sourceName: "测试",
            localURL: nil,
            status: .unread,
            progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
            chapters: [
                Chapter(index: 0, title: "第一章", url: nil, localText: "这里有一段可以全文搜索的内容", isDownloaded: true)
            ],
            addedAt: .now,
            updatedAt: .now
        )

        try storage.save(
            LibrarySnapshot(
                books: [book],
                sources: [],
                nasConnections: [],
                downloads: [],
                readerTheme: .classic
            )
        )

        let hits = try storage.search(keyword: "全文")

        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.bookTitle, "中文书")
    }
}

private final class StorageFixture {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).sqlite")
    private var db: OpaquePointer?

    init() throws {
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { throw StorageError.sqlite("测试数据库打开失败") }
    }

    deinit {
        sqlite3_close(db)
        try? FileManager.default.removeItem(at: file)
    }

    func execute(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw StorageError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
    }

    func scalar(_ sql: String) throws -> Int {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, sqlite3_step(stmt) == SQLITE_ROW else {
            throw StorageError.sqlite(String(cString: sqlite3_errmsg(db)))
        }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    func snapshot(body: String) -> LibrarySnapshot {
        let book = PlainTextBookParser().parse(title: "分层存储", author: "测试", text: body)
        return LibrarySnapshot(books: [book], sources: [], nasConnections: [], downloads: [], readerTheme: .classic)
    }
}

extension StorageTests {
    func testSplitSnapshotAndMetadataCheckpointLeaveContentAndFTSIntact() throws {
        let fixture = try StorageFixture()
        let storage = SQLiteLibraryStorage(fileURL: fixture.file)
        let body = String(repeating: "长篇正文。", count: 100_000) + " 全文检索 searchtoken"
        var snapshot = fixture.snapshot(body: body)
        try storage.save(snapshot)
        let bytes = try fixture.scalar("SELECT length(value) FROM app_storage WHERE key='snapshot'")
        print("Chapter UTF-8: \(body.utf8.count) bytes, snapshot: \(bytes) bytes")
        XCTAssertLessThan(bytes, body.utf8.count / 100)
        XCTAssertEqual(try fixture.scalar("SELECT instr(value,'长篇正文') FROM app_storage WHERE key='snapshot'"), 0)
        XCTAssertEqual(try fixture.scalar("SELECT length(content) FROM chapter_contents"), body.count)
        XCTAssertEqual(try fixture.scalar("SELECT count(*) FROM chapter_fts WHERE chapter_fts MATCH '全文检索'"), 1)
        XCTAssertEqual(try storage.search(keyword: "检索").first?.bookID, snapshot.books[0].id)
        try fixture.execute("UPDATE chapter_contents SET updated_at=17")
        snapshot.books[0].chapters[0].localText = ""
        snapshot.books[0].progress.scrollOffset = 63
        try storage.saveMetadata(snapshot, revision: 1)
        XCTAssertEqual(try fixture.scalar("SELECT updated_at FROM chapter_contents"), 17)
        XCTAssertEqual(try fixture.scalar("SELECT count(*) FROM chapter_fts WHERE chapter_fts MATCH 'searchtoken'"), 1)
        let restored = try storage.load()
        XCTAssertEqual(restored.books[0].progress.scrollOffset, 63)
        XCTAssertEqual(restored.books[0].chapters[0].localText, body)
    }

    func testLegacyBlobSurvivesMetadataFirstAndMigratesOnFullCheckpoint() throws {
        let fixture = try StorageFixture()
        let body = "离线旧版中文正文 legacytoken"
        var snapshot = fixture.snapshot(body: body)
        let bytes = try JSONEncoder.appEncoder.encode(snapshot).map { String(format: "%02x", $0) }.joined()
        try fixture.execute("""
            CREATE TABLE app_storage(key TEXT PRIMARY KEY, value BLOB NOT NULL, updated_at REAL NOT NULL);
            INSERT INTO app_storage VALUES ('snapshot', X'\(bytes)', 0);
            """)
        let storage = SQLiteLibraryStorage(fileURL: fixture.file)
        XCTAssertEqual(try storage.load().books[0].chapters[0].localText, body)
        snapshot.books[0].chapters[0].localText = ""
        try storage.saveMetadata(snapshot, revision: 1)
        XCTAssertEqual(try fixture.scalar("SELECT count(*) FROM chapter_contents"), 0)
        let reopened = SQLiteLibraryStorage(fileURL: fixture.file)
        let restored = try reopened.load()
        XCTAssertEqual(restored.books[0].chapters[0].localText, body)
        try reopened.save(restored)
        XCTAssertEqual(try fixture.scalar("SELECT count(*) FROM chapter_contents"), 1)
        XCTAssertEqual(try fixture.scalar("SELECT count(*) FROM chapter_fts WHERE chapter_fts MATCH 'legacytoken'"), 1)
        XCTAssertEqual(try fixture.scalar("SELECT instr(value,'legacytoken') FROM app_storage WHERE key='snapshot'"), 0)
        XCTAssertEqual(try storage.load().books[0].chapters[0].localText, body)
    }

    func testIncrementalEditWithSameLengthAndPruning() throws {
        let fixture = try StorageFixture()
        let storage = SQLiteLibraryStorage(fileURL: fixture.file)
        var snapshot = fixture.snapshot(body: "firstword")
        let other = fixture.snapshot(body: "unchanged").books[0]
        snapshot.books.append(other)
        try storage.save(snapshot)
        try fixture.execute("UPDATE chapter_contents SET updated_at=23")
        let book = snapshot.books[0], chapter = book.chapters[0]
        try storage.saveChapterContent(bookID: book.id, chapterID: chapter.id, bookTitle: book.title,
                                       chapterTitle: chapter.title, content: "nexttoken")
        XCTAssertEqual(try fixture.scalar("SELECT count(*) FROM chapter_fts WHERE chapter_fts MATCH 'firstword'"), 0)
        XCTAssertEqual(try storage.search(keyword: "nexttoken").first?.bookID, book.id)
        XCTAssertEqual(try fixture.scalar("SELECT updated_at FROM chapter_contents WHERE book_id='\(other.id)'"), 23)
        snapshot.books[0].chapters[0].localText = ""
        snapshot.books.removeLast()
        try storage.save(snapshot)
        XCTAssertEqual(try fixture.scalar("SELECT count(*) FROM chapter_contents"), 0)
        XCTAssertEqual(try fixture.scalar("SELECT count(*) FROM chapter_fts"), 0)
    }
}

extension StorageTests {
    @MainActor
    func testStartupPublishesSelectedBookBeforeRemainingContentsAndSavesPrecisePage() async throws {
        let fixture = try StorageFixture()
        let storage = SQLiteLibraryStorage(fileURL: fixture.file)
        var snapshot = fixture.snapshot(body: "首选正文")
        var selected = snapshot.books[0]
        selected.status = .reading
        selected.format = .pdf
        selected.chapters[0].remoteIndex = 0
        snapshot.books = [fixture.snapshot(body: "其余正文").books[0], selected]
        try storage.save(snapshot)
        let store = AppStore(storageURL: fixture.file)
        var atUnlock: [String]?
        let subscription = store.$isLibraryLoading.sink { loading in
            if !loading { atUnlock = store.books.map { $0.chapters[0].localText } }
        }
        defer { subscription.cancel() }
        let deadline = ContinuousClock.now + .seconds(5)
        while store.books.first?.chapters.first?.localText != "其余正文", ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTAssertEqual(atUnlock, ["", "首选正文"])
        XCTAssertEqual(store.books.map { $0.chapters[0].localText }, ["其余正文", "首选正文"])
        try fixture.execute("""
            CREATE TRIGGER reject_body_updates BEFORE INSERT ON chapter_contents
            BEGIN SELECT RAISE(FAIL, 'progress touched chapter_contents'); END;
            """)
        store.updateProgress(bookID: selected.id, chapterIndex: 0, percentage: 0.5, scrollOffset: 12)
        store.commitReadingProgress(bookID: selected.id)
        try await store.flushScheduledSave()
        let restored = try XCTUnwrap(storage.load().books.last)
        XCTAssertEqual(restored.progress.scrollOffset, 12)
        XCTAssertEqual(restored.progress.chapterIndex, 0)
        XCTAssertEqual(restored.chapters[0].localText, "首选正文")
    }

    func testLibraryCacheResolvesStaleContainerPathsForImportedPDFAndCover() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "NovelReaderApp-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: root) }
        let bookFolder = root.appending(path: "Cache/11111111-1111-1111-1111-111111111111", directoryHint: .isDirectory)
        let coverFolder = root.appending(path: "Covers", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: bookFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: coverFolder, withIntermediateDirectories: true)

        let actualPDF = bookFolder.appending(path: "讲义.pdf")
        let actualCover = coverFolder.appending(path: "cover.png")
        try Data("pdf".utf8).write(to: actualPDF)
        try Data("png".utf8).write(to: actualCover)

        let stalePDF = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/OLD-UUID-1234/Library/Application Support/NovelReaderApp/Cache/11111111-1111-1111-1111-111111111111/讲义.pdf")
        let staleCover = URL(fileURLWithPath: "/var/mobile/Containers/Data/Application/OLD-UUID-1234/Library/Application Support/NovelReaderApp/Covers/cover.png")

        XCTAssertEqual(LibraryCache.resolve(stalePDF, root: root)?.standardizedFileURL, actualPDF.standardizedFileURL)
        XCTAssertEqual(LibraryCache.resolve(staleCover, root: root)?.standardizedFileURL, actualCover.standardizedFileURL)
        XCTAssertEqual(LibraryCache.resolve(actualPDF, root: root)?.standardizedFileURL, actualPDF.standardizedFileURL)
    }
}
