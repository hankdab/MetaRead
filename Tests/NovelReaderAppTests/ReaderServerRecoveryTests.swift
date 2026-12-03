import Foundation
import XCTest
@testable import NovelReaderApp

private final class ReaderHTTPStub: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest) throws -> [String: Any]
    private final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var handlers: [String: Handler] = [:]
    }
    private static let registry = Registry()
    static func register(_ host: String, handler: @escaping Handler) {
        registry.lock.withLock { registry.handlers[host] = handler }
    }
    static func remove(_ host: String) { _ = registry.lock.withLock { registry.handlers.removeValue(forKey: host) } }
    private static func handler(_ request: URLRequest) -> Handler? {
        registry.lock.withLock { registry.handlers[request.url?.host ?? ""] }
    }
    override class func canInit(with request: URLRequest) -> Bool { handler(request) != nil }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        do {
            let result = try XCTUnwrap(Self.handler(request))(request)
            let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: try JSONSerialization.data(withJSONObject: result))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
    override func stopLoading() {}
}

@MainActor
final class ReaderServerRecoveryTests: XCTestCase {
    private func book() -> Book {
        Book(title: "测试书", author: "测试作者", summary: "", coverSymbol: "book", format: .web,
             sourceName: "旧书源", localURL: nil, remoteBookURL: URL(string: "https://old.test/book"),
             isReaderServerBacked: true, status: .reading,
             progress: ReadingProgress(chapterIndex: 1, scrollOffset: 0, percentage: 0.5),
             chapters: [
                Chapter(index: 0, remoteIndex: 436, title: "第436章 旧缓存", url: nil, localText: "保留的正文", isDownloaded: true),
                Chapter(index: 1, remoteIndex: 447, title: "第437章 请托）", url: URL(string: "https://old.test/447"), localText: "", isDownloaded: false),
                Chapter(index: 2, remoteIndex: 448, title: "第438章 下一章", url: nil, localText: "", isDownloaded: false)
             ], addedAt: .now, updatedAt: .now)
    }

    private func fixture(_ handler: @escaping ReaderHTTPStub.Handler) -> (AppStore, URL) {
        let host = UUID().uuidString.lowercased() + ".test"
        ReaderHTTPStub.register(host, handler: handler)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ReaderHTTPStub.self]
        let session = URLSession(configuration: config)
        let file = FileManager.default.temporaryDirectory.appending(path: "reader-recovery-\(UUID()).sqlite")
        let store = AppStore(loadOnLaunch: false, storageURL: file, readerSession: session)
        store.books = [book()]
        store.nasConnections = [NASConnection(name: "Test", kind: .readerServer, baseURL: URL(string: "https://\(host)/")!, username: "", password: "", isEnabled: true)]
        addTeardownBlock {
            session.invalidateAndCancel()
            ReaderHTTPStub.remove(host)
            try? FileManager.default.removeItem(at: file)
        }
        return (store, file)
    }

    nonisolated private static func payload(_ request: URLRequest) throws -> [String: Any] {
        var data = request.httpBody ?? Data()
        if data.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(contentsOf: buffer.prefix(count))
            }
        }
        return data.isEmpty ? [:] : try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    nonisolated private static func ok(_ data: Any) -> [String: Any] { ["isSuccess": true, "data": data] }
    nonisolated private static func tocError() -> [String: Any] {
        ["isSuccess": false, "errorMsg": "io.legado.app.exception.TocEmptyException: 目录为空"]
    }
    nonisolated private static func shelf(author: String = "测试作者") -> [[String: Any]] {
        [["name": "测试书", "author": author, "bookUrl": "https://new.test/book", "originName": "当前书源"]]
    }
    nonisolated private static func chapters() -> [[String: Any]] {
        [["title": "第437章 请托（盟主加更（2/2））", "index": 900, "url": "/new/900"],
         ["title": "第438章 下一章", "index": 902, "url": "/new/902"]]
    }

    func testRecoveryMatchesTitleNotOldIndexAndPersistsWithoutReplacingCache() async throws {
        let (store, file) = fixture { request in
            let body = try Self.payload(request)
            switch request.url!.lastPathComponent {
            case "getShelfBookWithCacheInfo": return Self.ok(Self.shelf())
            case "getChapterList":
                XCTAssertEqual(body["url"] as? String, "https://new.test/book")
                return Self.ok(Self.chapters())
            case "getBookContent":
                if body["url"] as? String == "https://old.test/book" { return Self.tocError() }
                XCTAssertEqual(body["url"] as? String, "https://new.test/book")
                XCTAssertEqual(body["index"] as? Int, 900)
                return Self.ok("恢复的正文\n第二段")
            default: XCTFail("Unexpected request"); return Self.tocError()
            }
        }
        let original = store.books[0]
        let success = await store.loadChapterContentIfNeeded(bookID: original.id, chapterIndex: 1)
        XCTAssertTrue(success, store.activityMessage)
        XCTAssertEqual(store.books[0].chapters.map(\.id), original.chapters.map(\.id))
        XCTAssertEqual(store.books[0].progress.chapterIndex, 1)
        XCTAssertEqual(store.books[0].chapters[0].localText, "保留的正文")
        XCTAssertEqual(store.books[0].chapters[1].localText, "恢复的正文\n第二段")
        XCTAssertEqual(store.books[0].remoteBookURLString, original.remoteBookURLString)
        XCTAssertTrue(store.readerServerRecoveryNotes[original.chapters[1].id]?.contains("当前书源") == true)
        let saved = try SQLiteLibraryStorage(fileURL: file).load()
        XCTAssertEqual(saved.books[0].chapters[1].localText, "恢复的正文\n第二段")
    }

    func testDifferentAuthorOrAmbiguousBookNeverFallsBack() async throws {
        for ambiguous in [false, true] {
            let (store, _) = fixture { request in
                switch request.url!.lastPathComponent {
                case "getBookContent": return Self.tocError()
                case "getShelfBookWithCacheInfo":
                    return Self.ok(ambiguous ? Self.shelf() + Self.shelf() : Self.shelf(author: "另一作者"))
                default: XCTFail("Must not fetch a different or ambiguous book"); return Self.tocError()
                }
            }
            let success = await store.loadChapterContentIfNeeded(bookID: store.books[0].id, chapterIndex: 1)
            XCTAssertFalse(success)
            XCTAssertFalse(store.books[0].chapters[1].isDownloaded)
        }
    }

    func testDuplicateOrMissingChapterNeverUsesSameNumericIndex() async throws {
        for duplicate in [false, true] {
            let (store, _) = fixture { request in
                switch request.url!.lastPathComponent {
                case "getBookContent":
                    XCTAssertEqual(try Self.payload(request)["url"] as? String, "https://old.test/book")
                    return Self.tocError()
                case "getShelfBookWithCacheInfo": return Self.ok(Self.shelf())
                case "getChapterList": return Self.ok(duplicate ? Self.chapters() + Self.chapters() : [["title": "别的章节", "index": 447]])
                default: XCTFail("Unexpected request"); return Self.tocError()
                }
            }
            let success = await store.loadChapterContentIfNeeded(bookID: store.books[0].id, chapterIndex: 1)
            XCTAssertFalse(success)
            XCTAssertTrue(store.activityMessage.contains("无法唯一匹配"))
        }
    }

    func testEmptyContentIsNotCachedAsSuccess() async throws {
        let (store, _) = fixture { _ in Self.ok(" \r\n　 ") }
        let success = await store.loadChapterContentIfNeeded(bookID: store.books[0].id, chapterIndex: 1)
        XCTAssertFalse(success)
        XCTAssertFalse(store.books[0].chapters[1].isDownloaded)
        XCTAssertTrue(store.activityMessage.contains("空正文"))
    }

    func testRawBookURLWithEmbeddedJSONIsNotReencoded() async throws {
        let raw = #"https://old.test/book,{"body":"书籍"}"#
        let (store, _) = fixture { request in
            XCTAssertEqual(try Self.payload(request)["url"] as? String, raw)
            return Self.ok("正文")
        }
        store.books[0].remoteBookURLString = raw
        let success = await store.loadChapterContentIfNeeded(bookID: store.books[0].id, chapterIndex: 1)
        XCTAssertTrue(success)
    }

    func testAdjacentPrefetchIsSilentAndSkipsCachedChapters() async throws {
        let requested = expectation(description: "Fetch the uncached adjacent chapter once")
        requested.assertForOverFulfill = true
        let (store, file) = fixture { request in
            XCTAssertEqual(request.url?.lastPathComponent, "getBookContent")
            XCTAssertEqual(try Self.payload(request)["index"] as? Int, 448)
            requested.fulfill()
            return Self.ok("预读的下一章")
        }
        let bookID = store.books[0].id
        store.activityMessage = "阅读中"
        await store.prefetchAdjacentChaptersIfNeeded(bookID: bookID, chapterIndex: 1)
        await store.prefetchAdjacentChaptersIfNeeded(bookID: bookID, chapterIndex: 1)
        XCTAssertEqual(store.activityMessage, "阅读中")
        XCTAssertEqual(store.books[0].chapters[0].localText, "保留的正文")
        XCTAssertTrue(store.books[0].chapters[2].isDownloaded)
        try await store.flushSave()
        XCTAssertEqual(try SQLiteLibraryStorage(fileURL: file).load().books.first?.chapters[2].localText, "预读的下一章")
        XCTAssertEqual(XCTWaiter.wait(for: [requested], timeout: 0), .completed)
    }

    func testCachedChapterNeedsNoServer() async throws {
        let (store, _) = fixture { _ in XCTFail("Cached reading must be offline"); return Self.tocError() }
        store.nasConnections = []
        let success = await store.loadChapterContentIfNeeded(bookID: store.books[0].id, chapterIndex: 0)
        XCTAssertTrue(success)
        XCTAssertEqual(store.books[0].chapters[0].localText, "保留的正文")
    }

    func testRecoveryRetainsMeaningfulTitleSuffixes() {
        XCTAssertEqual(ReaderServerChapterMatching.titleKey("第437章 请托）"), ReaderServerChapterMatching.titleKey("第437章 请托（盟主加更（2/2））"))
        XCTAssertNotEqual(ReaderServerChapterMatching.titleKey("第437章 请托（上）"), ReaderServerChapterMatching.titleKey("第437章 请托（下）"))
        XCTAssertNotEqual(ReaderServerChapterMatching.titleKey("第437章 请托"), ReaderServerChapterMatching.titleKey("第438章 请托"))
    }

    func testInvalidRefreshedDirectoryDoesNotRetryContentBlindly() async throws {
        let (store, _) = fixture { request in
            switch request.url!.lastPathComponent {
            case "getBookContent":
                XCTAssertEqual(try Self.payload(request)["url"] as? String, "https://old.test/book")
                return Self.tocError()
            case "getShelfBookWithCacheInfo": return Self.ok(Self.shelf())
            case "getChapterList": return Self.ok([])
            default: XCTFail("Unexpected request"); return Self.tocError()
            }
        }
        let success = await store.loadChapterContentIfNeeded(bookID: store.books[0].id, chapterIndex: 1)
        XCTAssertFalse(success)
        XCTAssertTrue(store.activityMessage.contains("目录已失效"))
    }

    func testProgressSyncUsesMatchedSourceAndChapterWithAuthentication() async throws {
        let defaults = UserDefaults.standard
        let keys = ["NovelReaderApp.pendingReaderSyncBookIDs", "NovelReaderApp.lastReaderServerSyncAt"]
        let previous = keys.map { defaults.object(forKey: $0) }
        defer {
            for (key, value) in zip(keys, previous) {
                if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
            }
        }
        let (store, _) = fixture { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic " + Data("reader:secret".utf8).base64EncodedString())
            switch request.url!.lastPathComponent {
            case "getShelfBookWithCacheInfo": return Self.ok(Self.shelf())
            case "getChapterList": return Self.ok(Self.chapters())
            case "saveBookProgress":
                let body = try Self.payload(request)
                XCTAssertEqual(body["url"] as? String, "https://new.test/book")
                XCTAssertEqual(body["index"] as? Int, 900)
                return Self.ok(NSNull())
            case "", "/": return Self.ok(NSNull())
            default: XCTFail("Unexpected request"); return Self.tocError()
            }
        }
        store.nasConnections[0].username = "reader"
        store.nasConnections[0].password = "secret"
        store.pendingReaderSyncBookIDs = [store.books[0].id]
        await store.syncLocalReadingStateWithReaderServer()
        XCTAssertTrue(store.pendingReaderSyncBookIDs.isEmpty, store.activityMessage)
    }

    func testFollowingChapterUsesResolvedDirectoryWithoutReusingOldOffset() async throws {
        let (store, _) = fixture { request in
            let body = try Self.payload(request)
            switch request.url!.lastPathComponent {
            case "getShelfBookWithCacheInfo": return Self.ok(Self.shelf())
            case "getChapterList": return Self.ok(Self.chapters())
            case "getBookContent":
                if body["url"] as? String == "https://old.test/book" {
                    XCTAssertEqual(body["index"] as? Int, 447)
                    return Self.tocError()
                }
                let index = try XCTUnwrap(body["index"] as? Int)
                XCTAssertTrue([900, 902].contains(index))
                return Self.ok("正文-\(index)")
            default: XCTFail("Unexpected request"); return Self.tocError()
            }
        }
        let first = await store.loadChapterContentIfNeeded(bookID: store.books[0].id, chapterIndex: 1)
        let second = await store.loadChapterContentIfNeeded(bookID: store.books[0].id, chapterIndex: 2)
        XCTAssertTrue(first && second, store.activityMessage)
        XCTAssertEqual(store.books[0].chapters[1].localText, "正文-900")
        XCTAssertEqual(store.books[0].chapters[2].localText, "正文-902")
    }

    func testSameSourceCanRebuildEmptyDirectoryBeforeRetry() async throws {
        let (store, _) = fixture { request in
            let body = try Self.payload(request)
            switch request.url!.lastPathComponent {
            case "getShelfBookWithCacheInfo":
                return Self.ok([["name": "测试书", "author": "测试作者", "bookUrl": "https://old.test/book"]])
            case "getChapterList": return body["refresh"] as? Int == 1 ? Self.ok(Self.chapters()) : Self.tocError()
            case "getBookContent":
                if body["index"] as? Int == 447 { return Self.tocError() }
                XCTAssertEqual(body["index"] as? Int, 900)
                return Self.ok("刷新目录后的正文")
            default: XCTFail("Unexpected request"); return Self.tocError()
            }
        }
        let success = await store.loadChapterContentIfNeeded(bookID: store.books[0].id, chapterIndex: 1)
        XCTAssertTrue(success, store.activityMessage)
        XCTAssertEqual(store.books[0].chapters[1].localText, "刷新目录后的正文")
    }

    func testLiveNASRecoversReportedChapter() async throws {
        guard let raw = ProcessInfo.processInfo.environment["YUANYUE_TEST_READER"], let base = URL(string: raw) else {
            throw XCTSkip("Opt-in integration test requires YUANYUE_TEST_READER")
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "reader-live-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = AppStore(loadOnLaunch: false, storageURL: file)
        var live = book()
        live.title = "玄鉴仙族"
        live.author = "季越人"
        live.remoteBookURL = URL(string: "http://api.lemiyigou.com/novel/eZWGg2?isSearch=1")
        live.remoteBookURLString = live.remoteBookURL!.absoluteString
        store.books = [live]
        store.nasConnections = [NASConnection(name: "Live reader", kind: .readerServer, baseURL: base, username: "", password: "", isEnabled: true)]
        let success = await store.loadChapterContentIfNeeded(bookID: live.id, chapterIndex: 1)
        XCTAssertTrue(success, store.activityMessage)
        XCTAssertGreaterThan(store.books[0].chapters[1].localText.count, 1000)
        XCTAssertEqual(store.books[0].chapters[0].localText, "保留的正文")
        XCTAssertNotNil(store.readerServerRecoveryNotes[live.chapters[1].id])
        print("Legacy NAS recovery verified: chapter 437, \(store.books[0].chapters[1].localText.count) characters.")
    }
}
