import Foundation
import XCTest
@testable import NovelReaderApp

private final class SourceFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url, url.host == "sources.invalid" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let json = """
        [{
          "bookSourceName":"松林", "bookSourceUrl":"https://rain.invalid",
          "ruleSearch":{"bookList":".result","name":".title@text","author":".author@text","bookUrl":".title@href"},
          "ruleToc":{"chapterList":".toc a","chapterName":"@text","chapterUrl":"@href"},
          "ruleContent":{"content":"#content@html"}
        }]
        """
        let status = Int(url.lastPathComponent) ?? 200
        let body = url.path == "/valid" ? json : (url.path == "/empty" ? "[]" : "invalid")
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

final class BookSourceImportTests: XCTestCase {
    @MainActor
    func testRetryAfterInvalidURLAndHTTPFailuresImportsOnlyValidSources() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SourceFixtureProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = AppStore(loadOnLaunch: false, storageURL: directory.appendingPathComponent("qa.sqlite"))
        let original = store.sources.map(\.name)
        for path in ["bad", "empty", "401", "403", "404", "500"] {
            let imported = await store.importBookSourceURL("https://sources.invalid/" + path, session: session)
            XCTAssertFalse(imported)
            XCTAssertEqual(store.sources.map(\.name), original)
            XCTAssertFalse(store.activityMessage.isEmpty)
        }
        let invalid = await store.importBookSourceURL("invalid", session: session)
        XCTAssertFalse(invalid)
        for address in ["https://sources.invalid/valid", "legado://import?src=https%3A%2F%2Fsources.invalid%2Fvalid"] {
            let imported = await store.importBookSourceURL(address, session: session)
            XCTAssertTrue(imported)
            XCTAssertEqual(store.sources.filter { $0.name == "松林" }.count, 1)
        }
        try await store.flushScheduledSave()
    }
}
