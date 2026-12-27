import Foundation
import SQLite3

protocol LibraryStorage {
    func load() throws -> LibrarySnapshot
    func save(_ snapshot: LibrarySnapshot) throws
    func search(keyword: String) throws -> [LibrarySearchHit]
}

struct LibrarySnapshot: Codable, Sendable {
    var books: [Book]
    var sources: [BookSource]
    var nasConnections: [NASConnection]
    var downloads: [DownloadTaskItem]
    var readerTheme: ReaderTheme
}

struct ChapterContentChange: Sendable {
    var bookID, chapterID: UUID
    var bookTitle, chapterTitle, content: String
}

actor LibrarySnapshotWriter {
    private let fileURL: URL?
    private lazy var storage = SQLiteLibraryStorage(fileURL: fileURL)
    private var lastRevision = 0

    init(fileURL: URL? = nil) { self.fileURL = fileURL }

    func save(_ snapshot: LibrarySnapshot, revision: Int) throws {
        guard revision > lastRevision else { return }
        try storage.save(snapshot)
        lastRevision = revision
    }

    func saveMetadata(_ snapshot: LibrarySnapshot, revision: Int) throws {
        guard revision > lastRevision else { return }
        try storage.saveMetadata(snapshot, revision: revision)
        lastRevision = revision
    }

    func saveChapterContent(bookID: UUID, chapterID: UUID, bookTitle: String, chapterTitle: String, content: String) throws {
        try storage.saveChapterContent(bookID: bookID, chapterID: chapterID, bookTitle: bookTitle,
                                       chapterTitle: chapterTitle, content: content)
    }

    func saveChanges(_ changes: [ChapterContentChange], snapshot: LibrarySnapshot, revision: Int) throws {
        guard revision > lastRevision else { return }
        try storage.saveChanges(changes, snapshot: snapshot, revision: revision)
        lastRevision = revision
    }

    func contents(for id: UUID) throws -> [UUID: String] {
        try storage.contents(for: id)
    }

    func loadMetadataAndContents() throws -> LibrarySnapshot {
        try storage.loadMetadataAndContents()
    }

}

struct JSONLibraryStorage: LibraryStorage {
    private let customFileURL: URL?

    init(fileURL: URL? = nil) {
        customFileURL = fileURL
    }

    private var fileURL: URL {
        if let customFileURL {
            return customFileURL
        }
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appending(path: "NovelReaderApp", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory.appending(path: "library.json")
    }

    func load() throws -> LibrarySnapshot {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return LibrarySnapshot(books: [], sources: [], nasConnections: [], downloads: [], readerTheme: .classic)
        }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder.appDecoder.decode(LibrarySnapshot.self, from: data)
    }

    func save(_ snapshot: LibrarySnapshot) throws {
        let data = try JSONEncoder.appEncoder.encode(snapshot)
        try data.write(to: fileURL, options: [.atomic])
    }

    func search(keyword: String) throws -> [LibrarySearchHit] {
        let snapshot = try load()
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return snapshot.books.flatMap { book in
            book.chapters.compactMap { chapter in
                guard chapter.localText.localizedCaseInsensitiveContains(trimmed) else { return nil }
                return LibrarySearchHit(bookID: book.id, bookTitle: book.title, chapterTitle: chapter.title, snippet: chapter.localText.snippet(around: trimmed))
            }
        }
    }
}

enum StorageError: LocalizedError {
    case sqlite(String)

    var errorDescription: String? {
        switch self {
        case .sqlite(let message): message
        }
    }
}

final class SQLiteLibraryStorage: LibraryStorage {
    private var db: OpaquePointer?
    private var lastMetadataRevision: Int?

    init(fileURL: URL? = nil) {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appending(path: "NovelReaderApp", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = fileURL ?? directory.appending(path: "library.sqlite")
        if sqlite3_open(url.path, &db) != SQLITE_OK {
            assertionFailure(lastError)
        }
        sqlite3_busy_timeout(db, 5000)
        try? migrate()
    }

    #if os(macOS)
    /// For an explicitly selected, closed library only. Never run schema migrations
    /// or let SQLite create a journal or shared-memory file in the old library.
    init(readOnlyLibrary url: URL) throws {
        // Foundation shortens /private/var to /var, a symlink rejected by NOFOLLOW.
        // Resolve only the user-selected parent, never the SQLite file itself.
        guard let parent = realpath(url.deletingLastPathComponent().path, nil) else {
            throw StorageError.sqlite("无法访问旧版书库文件夹。")
        }
        defer { free(parent) }
        let canonical = URL(filePath: String(cString: parent), directoryHint: .isDirectory).appending(component: url.lastPathComponent)
        var components = URLComponents(url: canonical, resolvingAgainstBaseURL: false)
        components?.queryItems = [URLQueryItem(name: "immutable", value: "1")]
        guard let uri = components?.string,
              sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOFOLLOW, nil) == SQLITE_OK
        else { throw StorageError.sqlite("无法以只读方式打开旧版书库。") }
        try query("PRAGMA trusted_schema = OFF")
    }

    func localBooksForMigration(excluding existing: Set<UUID>) throws -> [Book] {
        var hasChapters = false
        try query("SELECT 1 FROM sqlite_master WHERE type='table' AND name='chapter_contents'") { _ in
            hasChapters = true
        }
        // Ignore unrelated settings, including legacy connection credentials.
        struct BookList: Decodable { var books: [Book] }
        guard let catalog = try snapshot(for: "snapshot", as: BookList.self) else { return [] }
        var seen = existing
        var books = catalog.books.filter {
            $0.format != .web && $0.isReaderServerBacked != true && $0.novelIdentity == nil && seen.insert($0.id).inserted
        }
        if let legacy = try snapshot(for: "legacy_contents", as: BookList.self) {
            mergeLegacyContents(legacy.books, into: &books)
        }
        if hasChapters {
            for index in books.indices {
                try Task.checkCancellation()
                let contents = try contents(for: books[index].id)
                books[index].mergeContents(contents)
            }
        }
        return books
    }
    #endif

    deinit {
        sqlite3_close(db)
    }

    private func snapshot<Value: Decodable>(for key: String, as type: Value.Type) throws -> Value? {
        var snapshot: Value?
        try query("SELECT value FROM app_storage WHERE key = ?", [key]) { row in
            guard let bytes = sqlite3_column_blob(row, 0) else { throw StorageError.sqlite("书库快照为空") }
            let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(row, 0)))
            snapshot = try JSONDecoder.appDecoder.decode(type, from: data)
        }
        return snapshot
    }

    func loadMetadata() throws -> LibrarySnapshot {
        var metadata = try snapshot(for: "snapshot", as: LibrarySnapshot.self) ?? LibrarySnapshot(books: [], sources: [], nasConnections: [],
                                                                         downloads: [], readerTheme: .classic)
        // A metadata-only checkpoint can precede the first full legacy migration.
        if let legacy = try snapshot(for: "legacy_contents", as: LibrarySnapshot.self) {
            mergeLegacyContents(legacy.books, into: &metadata.books)
        }
        return metadata
    }

    private func mergeLegacyContents(_ legacy: [Book], into books: inout [Book]) {
        let byID = Dictionary(legacy.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for index in books.indices {
            guard let book = byID[books[index].id] else { continue }
            let contents = Dictionary(book.chapters.map { ($0.id, $0.localText) }, uniquingKeysWith: { first, _ in first })
            books[index].mergeContents(contents)
        }
    }

    func contents(for bookID: UUID) throws -> [UUID: String] {
        var result: [UUID: String] = [:]
        try query("SELECT chapter_id, content FROM chapter_contents WHERE book_id = ?", [bookID.uuidString]) { row in
            if let id = UUID(uuidString: columnText(row, 0)) { result[id] = columnText(row, 1) }
        }
        return result
    }

    func loadMetadataAndContents() throws -> LibrarySnapshot {
        try transaction(begin: "BEGIN") {
            var metadata = try loadMetadata()
            for index in metadata.books.indices {
                let contents = try contents(for: metadata.books[index].id)
                metadata.books[index].mergeContents(contents)
            }
            return metadata
        }
    }

    func load() throws -> LibrarySnapshot { try loadMetadataAndContents() }

    private func writeMetadata(_ snapshot: LibrarySnapshot) throws {
        var metadata = snapshot
        for i in metadata.books.indices {
            for j in metadata.books[i].chapters.indices where !metadata.books[i].chapters[j].localText.isEmpty {
                metadata.books[i].chapters[j].localText = ""
            }
        }
        let encoder = JSONEncoder.appEncoder
        encoder.outputFormatting = []
        try upsert(key: "snapshot", data: encoder.encode(metadata))
    }

    func saveMetadata(_ snapshot: LibrarySnapshot, revision: Int) throws {
        try saveChanges([], snapshot: snapshot, revision: revision)
    }

    func saveChanges(_ changes: [ChapterContentChange], snapshot: LibrarySnapshot, revision: Int) throws {
        if let previous = lastMetadataRevision, revision < previous { return }
        try transaction {
            for change in changes {
                try writeChapter(book: change.bookID.uuidString, chapter: change.chapterID.uuidString,
                                 title: change.bookTitle, heading: change.chapterTitle, content: change.content)
            }
            // Preserve the old inline payload without reading or changing either chapter table.
            try query("""
                INSERT OR IGNORE INTO app_storage(key, value, updated_at)
                SELECT 'legacy_contents', value, updated_at FROM app_storage WHERE key = 'snapshot'
                AND NOT EXISTS (SELECT 1 FROM app_storage WHERE key = 'split_storage')
                """)
            try markSplitStorage()
            try writeMetadata(snapshot)
        }
        lastMetadataRevision = revision
    }

    private func markSplitStorage() throws {
        try query("INSERT OR IGNORE INTO app_storage VALUES ('split_storage', X'01', 0)")
    }

    func save(_ snapshot: LibrarySnapshot) throws {
        try transaction {
            var stale: [String: Set<String>] = [:]
            try query("SELECT book_id, chapter_id FROM chapter_contents") { row in
                stale[columnText(row, 0), default: []].insert(columnText(row, 1))
            }
            // Legacy FTS entries used positive automatic rowids. New entries use the
            // negative of the content rowid, so even identically titled chapters are distinct.
            try query("DELETE FROM chapter_fts WHERE rowid > 0")
            for book in snapshot.books {
                for chapter in book.chapters where !chapter.localText.isEmpty {
                    stale[book.id.uuidString]?.remove(chapter.id.uuidString)
                    try writeChapter(book: book.id.uuidString, chapter: chapter.id.uuidString,
                                     title: book.title, heading: chapter.title, content: chapter.localText)
                }
            }
            for (book, chapters) in stale {
                for chapter in chapters { try deleteChapter(book: book, chapter: chapter) }
            }
            try writeMetadata(snapshot)
            try markSplitStorage()
            try query("DELETE FROM app_storage WHERE key IN ('legacy_contents','books_search_index_signature')")
        }
    }

    func saveChapterContent(bookID: UUID, chapterID: UUID, bookTitle: String, chapterTitle: String, content: String) throws {
        try transaction {
            try writeChapter(book: bookID.uuidString, chapter: chapterID.uuidString,
                             title: bookTitle, heading: chapterTitle, content: content)
        }
    }

    private func deleteChapter(book: String, chapter: String) throws {
        try query("""
            DELETE FROM chapter_fts WHERE rowid = (SELECT -rowid FROM chapter_contents WHERE book_id=? AND chapter_id=?)
            """, [book, chapter])
        try query("DELETE FROM chapter_contents WHERE book_id=? AND chapter_id=?", [book, chapter])
    }

    private func writeChapter(book: String, chapter: String, title: String, heading: String, content: String) throws {
        guard !content.isEmpty else { try deleteChapter(book: book, chapter: chapter); return }
        try query("""
            INSERT INTO chapter_contents(book_id,chapter_id,content,updated_at) VALUES (?,?,?,strftime('%s','now'))
            ON CONFLICT(book_id,chapter_id) DO UPDATE SET content=excluded.content, updated_at=excluded.updated_at
            WHERE content != excluded.content
            """, [book, chapter, content])
        let changed = sqlite3_changes(db) > 0
        try query("""
            INSERT OR REPLACE INTO chapter_fts(rowid,book_id,book_title,chapter_title,content)
            SELECT -c.rowid,c.book_id,?,?,c.content FROM chapter_contents AS c
            WHERE c.book_id=? AND c.chapter_id=? AND (?='1' OR NOT EXISTS (
              SELECT 1 FROM chapter_fts WHERE rowid=-c.rowid AND book_title=? AND chapter_title=?))
            """, [title, heading, book, chapter, changed ? "1" : "0", title, heading])
    }

    private func transaction<T>(begin: String = "BEGIN IMMEDIATE", _ work: () throws -> T) throws -> T {
        try query(begin)
        do {
            let value = try work()
            try query("COMMIT")
            return value
        } catch {
            try? query("ROLLBACK")
            throw error
        }
    }

    private func query(_ sql: String, _ values: [String] = [], row: (OpaquePointer?) throws -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { throw StorageError.sqlite(lastError) }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() { bind(value, to: statement, at: Int32(index + 1)) }
        var code = sqlite3_step(statement)
        while code == SQLITE_ROW {
            try row(statement)
            code = sqlite3_step(statement)
        }
        guard code == SQLITE_DONE else { throw StorageError.sqlite(lastError) }
    }

    private func upsert(key: String, data: Data) throws {
        let sql = """
        INSERT INTO app_storage (key, value, updated_at)
        VALUES (?, ?, ?)
        ON CONFLICT(key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            throw StorageError.sqlite(lastError)
        }
        defer { sqlite3_finalize(statement) }

        bind(key, to: statement, at: 1)
        data.withUnsafeBytes { buffer in
            _ = sqlite3_bind_blob(statement, 2, buffer.baseAddress, Int32(data.count), transientDestructor)
        }
        sqlite3_bind_double(statement, 3, Date().timeIntervalSince1970)

        guard sqlite3_step(statement) == SQLITE_DONE else {
            throw StorageError.sqlite(lastError)
        }
    }

    func search(keyword: String) throws -> [LibrarySearchHit] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let sql = """
        SELECT book_id, book_title, chapter_title, snippet(chapter_fts, 3, '', '', '...', 18)
        FROM chapter_fts
        WHERE chapter_fts MATCH ?
        LIMIT 50
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else {
            return []
        }
        defer { sqlite3_finalize(statement) }

        bind(trimmed, to: statement, at: 1)
        var hits: [LibrarySearchHit] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let bookIDText = columnText(statement, 0)
            hits.append(
                LibrarySearchHit(
                    bookID: UUID(uuidString: bookIDText) ?? UUID(),
                    bookTitle: columnText(statement, 1),
                    chapterTitle: columnText(statement, 2),
                    snippet: columnText(statement, 3)
                )
            )
        }
        return hits.isEmpty ? try fallbackSearch(keyword: trimmed) : hits
    }

    private func migrate() throws {
        let sql = """
        CREATE TABLE IF NOT EXISTS app_storage (
            key TEXT PRIMARY KEY NOT NULL,
            value BLOB NOT NULL,
            updated_at REAL NOT NULL
        )
        """
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw StorageError.sqlite(lastError)
        }
        try query("""
            CREATE TABLE IF NOT EXISTS chapter_contents (
                book_id TEXT NOT NULL, chapter_id TEXT NOT NULL, content TEXT NOT NULL, updated_at REAL NOT NULL,
                PRIMARY KEY (book_id, chapter_id)
            )
            """)
        let ftsSQL = """
        CREATE VIRTUAL TABLE IF NOT EXISTS chapter_fts USING fts5(
            book_id UNINDEXED,
            book_title,
            chapter_title,
            content
        )
        """
        _ = sqlite3_exec(db, ftsSQL, nil, nil, nil)
    }

    private var lastError: String {
        guard let db else { return "SQLite 未初始化" }
        return String(cString: sqlite3_errmsg(db))
    }

    private var transientDestructor: sqlite3_destructor_type {
        unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    }

    private func bind(_ text: String, to statement: OpaquePointer?, at index: Int32) {
        sqlite3_bind_text(statement, index, text, Int32(text.utf8.count), transientDestructor)
    }

    private func columnText(_ statement: OpaquePointer?, _ index: Int32) -> String {
        guard let cString = sqlite3_column_text(statement, index) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: cString, count: Int(sqlite3_column_bytes(statement, index))), as: UTF8.self)
    }

    private func fallbackSearch(keyword: String) throws -> [LibrarySearchHit] {
        // FTS5's default tokenizer groups adjacent Han characters. Substring searches
        // can still use its stored content without decoding every book into memory.
        var matches: [LibrarySearchHit] = []
        try query("""
            SELECT book_id, book_title, chapter_title, content FROM chapter_fts
            WHERE instr(lower(content), lower(?)) > 0 LIMIT 50
            """, [keyword]) { row in
            guard let id = UUID(uuidString: columnText(row, 0)) else { return }
            matches.append(LibrarySearchHit(bookID: id, bookTitle: columnText(row, 1), chapterTitle: columnText(row, 2),
                                            snippet: columnText(row, 3).snippet(around: keyword)))
        }
        if !matches.isEmpty { return matches }
        var legacy = false
        try query("""
            SELECT 1 WHERE EXISTS (SELECT 1 FROM app_storage WHERE key='legacy_contents')
            OR NOT EXISTS (SELECT 1 FROM app_storage WHERE key='split_storage')
            """) { _ in legacy = true }
        guard legacy else { return [] }
        let snapshot = try load()
        return snapshot.books.flatMap { book in
            book.chapters.compactMap { chapter in
                guard chapter.localText.localizedCaseInsensitiveContains(keyword) else { return nil }
                return LibrarySearchHit(
                    bookID: book.id,
                    bookTitle: book.title,
                    chapterTitle: chapter.title,
                    snippet: chapter.localText.snippet(around: keyword)
                )
            }
        }
    }
}

private extension String {
    func snippet(around keyword: String) -> String {
        guard let range = range(of: keyword, options: .caseInsensitive) else {
            return String(prefix(80))
        }
        let lower = index(range.lowerBound, offsetBy: -30, limitedBy: startIndex) ?? startIndex
        let upper = index(range.upperBound, offsetBy: 50, limitedBy: endIndex) ?? endIndex
        return String(self[lower..<upper]).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }
}

extension Book {
    mutating func mergeContents(_ contents: [UUID: String]) {
        for index in chapters.indices {
            if let text = contents[chapters[index].id] { chapters[index].localText = text }
        }
    }
}

extension JSONEncoder {
    static var appEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var appDecoder: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
