import Foundation
import XCTest
@testable import NovelReaderApp

private final class NovelHTTPStub: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> (Int, Data)
    private final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var handlers: [String: Handler] = [:]
    }
    private static let registry = Registry()
    static func register(host: String, handler: @escaping Handler) {
        registry.lock.withLock { registry.handlers[host] = handler }
    }
    static func remove(host: String) {
        _ = registry.lock.withLock { registry.handlers.removeValue(forKey: host) }
    }
    private static func handler(for request: URLRequest) -> Handler? {
        registry.lock.withLock { registry.handlers[request.url?.host ?? ""] }
    }
    override class func canInit(with request: URLRequest) -> Bool { handler(for: request) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let handler = try XCTUnwrap(Self.handler(for: request))
            let (status, data) = try handler(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

@MainActor
final class GoNovelClientTests: XCTestCase {
    private func fixture(_ handler: @escaping NovelHTTPStub.Handler) -> (GoNovelClient, NASConnection) {
        let host = UUID().uuidString.lowercased() + ".test"
        NovelHTTPStub.register(host: host, handler: handler)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NovelHTTPStub.self]
        let client = GoNovelClient(session: URLSession(configuration: config))
        let connection = NASConnection(name: "Test", kind: .goNovel, baseURL: URL(string: "https://\(host)/novel")!,
                                       username: "", password: "", isEnabled: true)
        addTeardownBlock {
            client.session.invalidateAndCancel()
            NovelHTTPStub.remove(host: host)
        }
        return (client, connection)
    }

    private func identity(_ connection: NASConnection) -> NovelIdentity {
        NovelIdentity(connectionID: connection.id, serverURL: connection.baseURL, site: "test", bookID: "book/opaque?x=中文")
    }

    nonisolated private static func json(_ object: [String: Any], status: Int = 200) throws -> (Int, Data) {
        (status, try JSONSerialization.data(withJSONObject: object))
    }

    nonisolated private static func detail(_ request: URLRequest, ids: [String], total: Int, hasNext: Bool) throws -> (Int, Data) {
        let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!
        func value(_ name: String) -> String { query.first { $0.name == name }!.value! }
        return try json(["book": ["site": value("site"), "id": value("book_id"), "title": "Test", "author": "Author",
                                  "chapters": ids.map { ["id": $0, "title": $0] }],
                         "chapter_page": ["page": Int(value("chapter_page"))!, "total": total, "has_next": hasNext]])
    }

    nonisolated private static func body(_ request: URLRequest) throws -> Data {
        if let data = request.httpBody { return data }
        let stream = try XCTUnwrap(request.httpBodyStream)
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count < 0 { throw stream.streamError ?? URLError(.cannotDecodeRawData) }
            if count == 0 { break }
            data.append(contentsOf: buffer.prefix(count))
        }
        return data
    }

    func testURLNormalizationAndCredentials() throws {
        XCTAssertEqual(try GoNovelClient.normalizedURL(URL(string: "http://NAS.local:4397/")!).absoluteString, "http://nas.local:4397/novel")
        XCTAssertEqual(try GoNovelClient.normalizedURL(URL(string: "https://nas.local/proxy/novel/")!).path, "/proxy/novel")
        for raw in ["ftp://nas.local", "https://user:secret@nas.local", "https://nas.local?token=secret", "https://nas.local/#fragment"] {
            XCTAssertThrowsError(try GoNovelClient.normalizedURL(URL(string: raw)!))
        }
        var connection = NASConnection(name: "Test", kind: .goNovel, baseURL: URL(string: "https://nas.local")!,
                                       username: "reader", password: "password", isEnabled: true)
        let request = try GoNovelClient().request(connection: connection, path: "api/chapter-content", query: [.init(name: "chapter_id", value: "https://site/a?x=1&y=中文")])
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic " + Data("reader:password".utf8).base64EncodedString())
        XCTAssertEqual(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value, "https://site/a?x=1&y=中文")
        connection.username = ""
        XCTAssertNil(try GoNovelClient().request(connection: connection, path: "healthz").value(forHTTPHeaderField: "Authorization"))
    }

    func testConnectDecodesUppercaseCapabilities() async throws {
        let (client, connection) = fixture { request in
            if request.url!.path.hasSuffix("healthz") { return try Self.json(["status": "ok"]) }
            return try Self.json(["all_sources": [["key": "test", "display_name": "Test",
                                                  "capabilities": ["Search": true, "Download": false, "Login": false]]]])
        }
        let meta = try await client.connect(connection)
        XCTAssertEqual(meta.allSources.count, 1)
        XCTAssertTrue(meta.allSources[0].capabilities.search)
        XCTAssertFalse(meta.allSources[0].capabilities.download)
    }

    func testSearchIncludesAllSourcesAndDecodesVariants() async throws {
        let (client, connection) = fixture { request in
            XCTAssertEqual(request.httpMethod, "POST")
            let body = try Self.body(request)
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            XCTAssertEqual(payload["scope"] as? String, "all")
            XCTAssertEqual(payload["sites"] as? [String], [])
            XCTAssertEqual(payload["page"] as? Int, 2)
            let variant: [String: Any] = ["site": "test", "book_id": "opaque/string", "title": "Book", "author": "A", "cover_url": "/cover.jpg"]
            return try Self.json(["page": 2, "total": 21, "has_next": false, "results": [
                ["key": "book-a", "title": "Book", "author": "A", "primary": variant, "variants": [variant]]
            ], "warnings": [["site": "offline", "error": "timeout"]]])
        }
        let response = try await client.search("Book", connection: connection, page: 2)
        XCTAssertEqual(response.results?.first?.sources.count, 1)
        XCTAssertEqual(response.results?.first?.primary.bookId, "opaque/string")
        XCTAssertEqual(response.results?.first?.primary.coverUrl, "/cover.jpg")
        XCTAssertEqual(response.warnings?.first?.site, "offline")
    }

    func testFullDirectoryReadsBeyond500WithOpaqueIdentifiers() async throws {
        let (client, connection) = fixture { request in
            let page = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "chapter_page" }!.value
            return try Self.detail(request, ids: page == "1" ? (0..<500).map { "chapter/\($0)" } : ["chapter/500"], total: 501, hasNext: page == "1")
        }
        let book = try await client.book(identity: identity(connection), connection: connection)
        XCTAssertEqual(book.chapters?.count, 501)
        XCTAssertEqual(book.chapters?.last?.id, "chapter/500")
    }

    func testDuplicateAndTruncatedDirectoriesFail() async throws {
        for duplicate in [false, true] {
            let (client, connection) = fixture { request in
                try Self.detail(request, ids: duplicate ? ["same", "same"] : ["only-one"], total: 2, hasNext: false)
            }
            do {
                _ = try await client.book(identity: identity(connection), connection: connection)
                XCTFail("Incomplete or duplicate TOC must not succeed")
            } catch { XCTAssertTrue(error is NovelAPIError) }
        }
    }

    func testChapterPreservesBodyAndRejectsInvalidResponses() async throws {
        let chapter = Chapter(index: 0, remoteID: "c1", title: "Chapter", url: nil, localText: "", isDownloaded: false)
        for mode in ["body", "empty", "locked", "mismatch", "http"] {
            let (client, connection) = fixture { _ in
                if mode == "http" { return try Self.json(["error": "Access denied"], status: 403) }
                return try Self.json(["chapter": ["id": mode == "mismatch" ? "c2" : "c1", "title": "Chapter",
                                                  "locked": mode == "locked", "content": mode == "empty" ? " \n" : "第一段\r\n  第二段\r末段"]])
            }
            do {
                let result = try await client.chapter(identity: identity(connection), chapter: chapter, connection: connection)
                XCTAssertEqual(mode, "body")
                XCTAssertEqual(result, "第一段\n  第二段\n末段")
            } catch { XCTAssertNotEqual(mode, "body") }
        }
    }

    func testDownloadUsesServerTargetsAndLocalVerificationQuery() async throws {
        let (client, connection) = fixture { request in
            if request.url!.path.hasSuffix("api/books/detail") {
                XCTAssertEqual(URLComponents(url: request.url!, resolvingAgainstBaseURL: false)!.queryItems!.first { $0.name == "local" }?.value, "true")
                return try Self.detail(request, ids: ["c1"], total: 1, hasNext: false)
            }
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: Self.body(request)) as? [String: Any])
            XCTAssertEqual(payload["target"] as? String, "export")
            XCTAssertEqual(payload["formats"] as? [String], ["epub"])
            return try Self.json(["task": ["id": "task-123", "site": "test", "book_id": "opaque", "status": "queued",
                                           "phase": "queued", "total_chapters": 0, "completed_chapters": 0]])
        }
        let task = try await client.createDownload(identity: identity(connection), title: "Book", target: .epub, connection: connection)
        XCTAssertEqual(task.id, "task-123")
        XCTAssertEqual(task.progress, 0)
        _ = try await client.book(identity: identity(connection), connection: connection, local: true)
    }

    func testOldSnapshotAndNewIdentityRoundTrip() throws {
        let chapter = Chapter(index: 0, title: "Chapter", url: nil, localText: "Full body", isDownloaded: true)
        var book = Book(title: "Book", author: "Author", summary: "", coverSymbol: "book", format: .web, sourceName: "Test", localURL: nil,
                        status: .unread, progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
                        chapters: [chapter], addedAt: .now, updatedAt: .now)
        let original = try JSONEncoder.appEncoder.encode(book)
        let restored = try JSONDecoder.appDecoder.decode(Book.self, from: original)
        XCTAssertNil(restored.novelIdentity)
        XCTAssertEqual(restored.chapters.first?.localText, "Full body")
        book.novelIdentity = NovelIdentity(connectionID: UUID(), serverURL: URL(string: "https://nas.local/novel")!, site: "test", bookID: "book/opaque")
        book.chapters[0].remoteID = "chapter/opaque"
        let updated = try JSONDecoder.appDecoder.decode(Book.self, from: JSONEncoder.appEncoder.encode(book))
        XCTAssertEqual(updated.novelIdentity, book.novelIdentity)
        XCTAssertEqual(updated.chapters[0].remoteID, "chapter/opaque")
    }

    func testCheckpointWriterRejectsStaleSnapshots() async throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "yuanyue-writer-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let writer = LibrarySnapshotWriter(fileURL: url)
        var snapshot = LibrarySnapshot(books: [], sources: [], nasConnections: [], downloads: [], readerTheme: .classic)
        snapshot.readerTheme.fontSize = 25
        try await writer.save(snapshot, revision: 2)
        snapshot.readerTheme.fontSize = 16
        try await writer.save(snapshot, revision: 1)
        XCTAssertEqual(try SQLiteLibraryStorage(fileURL: url).load().readerTheme.fontSize, 25)
    }

    func testNativeCacheSurvivesReloadAndWorksWithoutConnection() async throws {
        let (client, connection) = fixture { _ in
            try Self.json(["chapter": ["id": "c1", "title": "Chapter", "content": "完整第一段\n完整第二段", "locked": false]])
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "yuanyue-offline-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = AppStore(loadOnLaunch: false, storageURL: url)
        store.novelClient = client
        store.nasConnections = [connection]
        let book = Book(title: "Book", author: "Author", summary: "", coverSymbol: "book", format: .web, sourceName: "Test", localURL: nil,
                        novelIdentity: identity(connection), status: .unread,
                        progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
                        chapters: [Chapter(index: 0, remoteID: "c1", title: "Chapter", url: nil, localText: "", isDownloaded: false)],
                        addedAt: .now, updatedAt: .now)
        store.books = [book]
        try await store.loadNovelChapter(bookID: book.id, chapterIndex: 0)
        let restored = try SQLiteLibraryStorage(fileURL: url).load()
        XCTAssertEqual(restored.books[0].chapters[0].localText, "完整第一段\n完整第二段")
        XCTAssertTrue(restored.books[0].chapters[0].isDownloaded)
        store.nasConnections = []
        try await store.loadNovelChapter(bookID: book.id, chapterIndex: 0)
        store.clearLocalCache(for: book)
        try await store.flushSave()
        XCTAssertFalse(try SQLiteLibraryStorage(fileURL: url).load().books[0].chapters[0].isDownloaded)
    }

    func testClearingCacheInvalidatesLateResponse() async throws {
        let (_, connection) = fixture { _ in throw URLError(.notConnectedToInternet) }
        let url = FileManager.default.temporaryDirectory.appending(path: "yuanyue-clear-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = AppStore(loadOnLaunch: false, storageURL: url)
        let chapter = Chapter(index: 0, remoteID: "c1", title: "Chapter", url: nil, localText: "", isDownloaded: false)
        let book = Book(title: "Book", author: "", summary: "", coverSymbol: "book", format: .web, sourceName: "Test", localURL: nil,
                        novelIdentity: identity(connection), status: .unread,
                        progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0), chapters: [chapter], addedAt: .now, updatedAt: .now)
        store.books = [book]
        store.nasConnections = [connection]
        let key = "\(book.id.uuidString)/\(chapter.id.uuidString)"
        store.novelChapterRequests[key] = (UUID(), Task {
            try? await Task.sleep(for: .seconds(1))
            return "Late response"
        })
        let request = Task { try await store.loadNovelChapter(bookID: book.id, chapterIndex: 0) }
        await Task.yield()
        store.clearLocalCache(for: book)
        do { try await request.value; XCTFail("Cleared cache must not be refilled by an older request") }
        catch {}
        try await store.flushSave()
        XCTAssertEqual(store.books[0].chapters[0].localText, "")
        XCTAssertFalse(store.books[0].chapters[0].isDownloaded)
    }

    func testCompletedServerCountersDoNotHideMissingContent() async throws {
        let (client, connection) = fixture { request in
            if request.url!.path.hasSuffix("download-tasks") {
                return try Self.json(["task": ["id": "task-complete", "site": "test", "book_id": "book/opaque?x=中文",
                                               "status": "completed", "phase": "completed", "total_chapters": 2, "completed_chapters": 2]])
            }
            return try Self.json(["book": ["site": "test", "id": "book/opaque?x=中文", "title": "Book", "author": "",
                                          "chapters": [["id": "c1", "title": "One", "content": "Body"],
                                                       ["id": "c2", "title": "Two", "content": ""]]],
                                  "chapter_page": ["page": 1, "total": 2, "has_next": false]])
        }
        let url = FileManager.default.temporaryDirectory.appending(path: "yuanyue-partial-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = AppStore(loadOnLaunch: false, storageURL: url)
        store.novelClient = client
        store.nasConnections = [connection]
        let book = Book(title: "Book", author: "", summary: "", coverSymbol: "book", format: .web, sourceName: "Test", localURL: nil,
                        novelIdentity: identity(connection), status: .unread,
                        progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
                        chapters: (0..<2).map { Chapter(index: $0, remoteID: "c\($0 + 1)", title: "Chapter", url: nil, localText: "", isDownloaded: false) },
                        addedAt: .now, updatedAt: .now)
        store.books = [book]
        store.queueNovelDownload(book: book, target: .server)
        for _ in 0..<200 {
            if store.downloads.first?.state == .failed { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertEqual(store.downloads.first?.state, .failed)
        XCTAssertEqual(store.downloads.first?.progress, 0.5)
        XCTAssertTrue(store.downloads.first?.message.contains("1/2") == true)
        XCTAssertFalse(store.books[0].chapters.contains(where: \.isDownloaded))
        try await store.flushSave()
    }

    func testLiveNASSearchDirectoryAndFreeChapter() async throws {
        guard let raw = ProcessInfo.processInfo.environment["YUANYUE_TEST_NAS"], let url = URL(string: raw) else {
            throw XCTSkip("Opt-in integration test requires YUANYUE_TEST_NAS")
        }
        let connection = NASConnection(name: "Live test", kind: .goNovel, baseURL: url, username: "", password: "", isEnabled: true)
        let client = GoNovelClient()
        let meta = try await client.connect(connection)
        XCTAssertTrue(meta.allSources.contains { $0.key == "qidian" })
        let result = try await client.search("玄鉴仙族", connection: connection, site: "qidian")
        let variant = try XCTUnwrap(result.results?.flatMap(\.sources).first { $0.site == "qidian" && $0.bookId == "1035420986" })
        let identity = NovelIdentity(connectionID: connection.id, serverURL: try GoNovelClient.normalizedURL(url), site: variant.site, bookID: variant.bookId)
        let book = try await client.book(identity: identity, connection: connection)
        XCTAssertGreaterThan(book.chapters?.count ?? 0, 500)
        let remote = try XCTUnwrap(book.chapters?.first { $0.id == "730944635" })
        let chapter = Chapter(index: 0, remoteID: remote.id, isLocked: remote.locked, title: remote.title, url: remote.url.flatMap(URL.init(string:)), localText: "", isDownloaded: false)
        let text = try await client.chapter(identity: identity, chapter: chapter, connection: connection)
        XCTAssertGreaterThan(text.count, 500)
        print("Live NAS verified: \(meta.allSources.count) sources, \(book.chapters?.count ?? 0) chapters, \(text.count) characters in the free chapter.")
    }
}

