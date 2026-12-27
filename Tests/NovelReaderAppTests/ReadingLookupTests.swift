import Foundation
import XCTest
#if os(macOS)
import AppKit
#endif
@testable import NovelReaderApp

/// No pass-through. Each synthetic key names one isolated response, even in parallel test runs.
private final class LookupStub: URLProtocol, @unchecked Sendable {
    final class Exchange: @unchecked Sendable {
        enum Reply { case hold, unauthorized, translation, search }
        let key = UUID().uuidString
        let reply: Reply
        private let lock = NSLock()
        private var incoming: [URL] = []
        private var cancelled = false
        var urls: [URL] { lock.withLock { incoming } }
        var stopped: Bool { lock.withLock { cancelled } }
        init(_ reply: Reply) { self.reply = reply }
        func receive(_ url: URL) { lock.withLock { incoming.append(url) } }
        func stop() { lock.withLock { cancelled = true } }
    }

    private final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var exchanges: [String: Exchange] = [:]
    }
    private static let registry = Registry()
    static func register(_ exchange: Exchange) {
        registry.lock.withLock { registry.exchanges["Bearer " + exchange.key] = exchange }
    }
    static func remove(_ exchange: Exchange) {
        registry.lock.withLock { registry.exchanges["Bearer " + exchange.key] = nil }
    }

    private var exchange: Exchange? {
        let key = request.value(forHTTPHeaderField: "Authorization") ?? ""
        return Self.registry.lock.withLock { Self.registry.exchanges[key] }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() { exchange?.stop() }
    override func startLoading() {
        guard let exchange, let url = request.url else {
            XCTFail("Unexpected request or synthetic key")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        exchange.receive(url)
        let data: String
        switch exchange.reply {
        case .hold: return // No race with the test clock. Cancellation must reach stopLoading().
        case .unauthorized: data = "{}"
        case .translation: data = #"{"choices":[{"finish_reason":"stop","message":{"content":"新译文"}}]}"#
        case .search: data = #"{"results":[{"title":"结果","url":"https://books.example.org/reference","snippet":"释义"}]}"#
        }
        let response = HTTPURLResponse(url: url, statusCode: exchange.reply == .unauthorized ? 401 : 200,
                                       httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(data.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class ReadingLookupTests: XCTestCase {
    #if os(macOS) && MAC_APP_STORE
    // These tests exercise request state after consent. MacConsentTests covers the prompt.
    override func setUpWithError() throws {
        try super.setUpWithError()
        try XCTSkipUnless(Bundle.main.bundleIdentifier == "com.apple.dt.xctest.tool")
        let key = AssistantPreferences.consentKey(.deepSeek)
        let wasGranted = UserDefaults.standard.object(forKey: key) as? Bool
        UserDefaults.standard.set(true, forKey: key)
        addTeardownBlock { UserDefaults.standard.set(wasGranted, forKey: key) }
    }
    #endif

    private func exchange(_ reply: LookupStub.Exchange.Reply) -> LookupStub.Exchange {
        let exchange = LookupStub.Exchange(reply)
        LookupStub.register(exchange)
        addTeardownBlock { LookupStub.remove(exchange) }
        return exchange
    }

    private func makeLookup(_ mode: LookupMode = .translate, text: String = " 测试文字\n",
                            read: @escaping (TranslationProvider) throws -> String) -> ReadingLookup {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LookupStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        return ReadingLookup(mode, text: text, provider: .deepSeek,
                             client: TranslationClient(session: session), readKey: read)
    }

    private func eventually(file: StaticString = #filePath, line: UInt = #line,
                            _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition() {
            guard ContinuousClock.now < deadline else {
                return XCTFail("Lookup transition timed out", file: file, line: line)
            }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testInvalidSelectionsDoNotAccessKeychainOrNetwork() {
        for (input, reason) in [(" \n ", TranslationError.emptyText),
                                (String(repeating: "字", count: TranslationClient.maxTextLength + 1), .textTooLong)] {
            let lookup = makeLookup(text: input) { _ in XCTFail("Unexpected key read"); return "" }
            lookup.start()
            guard case .failed(let error) = lookup.phase else { return XCTFail("Expected validation") }
            XCTAssertEqual(error, reason)
        }
    }

    func testClosingImmediatelySkipsKeyAndRequest() async {
        let lookup = makeLookup { _ in XCTFail("Read key after cancellation"); return "" }
        lookup.start()
        lookup.cancel()
        await Task.yield()
        guard case .failed(.cancelled) = lookup.phase else { return XCTFail("Lost cancellation") }
    }

    func testCancelWhileLoadingStopsRequestAndCanRetry() async throws {
        let first = exchange(.hold)
        let next = exchange(.translation)
        var useFirst = true
        let lookup = makeLookup { _ in
            defer { useFirst = false }
            return useFirst ? first.key : next.key
        }
        lookup.start()
        try await eventually { first.urls.count == 1 }
        lookup.cancel()
        lookup.cancel()
        try await eventually { first.stopped }
        guard case .failed(.cancelled) = lookup.phase else { return XCTFail("Expected cancellation") }
        lookup.start()
        try await eventually { if case .translated("新译文") = lookup.phase { return true }; return false }
        lookup.cancel()
        guard case .translated("新译文") = lookup.phase else { return XCTFail("Completed result changed") }
    }

    func testRapidRestartNeverOverwritesLatestResult() async throws {
        let initial = exchange(.hold)
        let latest = exchange(.translation)
        var reads = 0
        let lookup = makeLookup { provider in
            XCTAssertEqual(provider, .deepSeek)
            reads += 1
            return reads == 1 ? initial.key : latest.key
        }
        XCTAssertEqual(lookup.selection, "测试文字")
        lookup.start()
        try await eventually { initial.urls.count == 1 }
        // The middle attempt is superseded before its MainActor task can read a key.
        lookup.start()
        lookup.start()
        try await eventually {
            guard case .translated("新译文") = lookup.phase else { return false }
            return initial.stopped
        }
        XCTAssertEqual(reads, 2)
        XCTAssertEqual(latest.urls.map(\.absoluteString), ["https://api.deepseek.com/chat/completions"])
        guard case .translated("新译文") = lookup.phase else { return XCTFail("Stale response won") }
    }

    func testFailedSearchRetriesWithUpdatedKeyForSameProvider() async throws {
        let rejected = exchange(.unauthorized)
        let accepted = exchange(.search)
        var reads = [TranslationProvider]()
        let lookup = makeLookup(.search) { provider in
            reads.append(provider)
            return reads.count == 1 ? rejected.key : accepted.key
        }
        lookup.start()
        try await eventually { if case .failed(.invalidKey) = lookup.phase { return true }; return false }
        lookup.start()
        guard case .loading = lookup.phase else { return XCTFail("Previous error still visible") }
        try await eventually { if case .searched = lookup.phase { return true }; return false }
        guard case .searched(let answer) = lookup.phase else { return XCTFail("Search did not finish") }
        XCTAssertEqual(reads, [.deepSeek, .deepSeek])
        XCTAssertEqual(rejected.urls, accepted.urls)
        XCTAssertEqual(accepted.urls.map(\.absoluteString), ["https://api.deepseek.com/v1/tools/search"])
        XCTAssertEqual(answer.sources.map(\.title), ["结果"])
        XCTAssertTrue(answer.text.contains("释义"))
    }

    func testClosingSelectionReleasesLookupAndCancelsInFlightTask() async throws {
        let request = exchange(.hold)
        var lookup: ReadingLookup? = makeLookup(.search) { _ in request.key }
        let released = { [weak lookup] in lookup == nil }
        lookup?.start()
        try await eventually { request.urls.count == 1 }
        lookup = nil
        try await eventually { released() && request.stopped }
    }

    func testMissingKeyAndKeychainErrorsStayActionable() async throws {
        let missing = makeLookup { _ in "" }
        let unavailable = makeLookup { _ in throw TranslationError.keychain }
        missing.start()
        unavailable.start()
        try await eventually {
            guard case .failed(.missingKey) = missing.phase, case .failed(.keychain) = unavailable.phase else { return false }
            return true
        }
    }

    #if os(macOS)
    func testMenuPreservesSystemActionsAndWaitsForExplicitSelection() throws {
        let presenter = MacLookupPresenter()
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 320, height: 180))
        let base = NSMenu()
        base.addItem(withTitle: "复制", action: nil, keyEquivalent: "c")
        let empty = presenter.extend(base, text: " \n ", source: view, rect: view.bounds)
        XCTAssertTrue(empty === base)
        let menu = try XCTUnwrap(presenter.extend(base, text: "选中文字", source: view, rect: view.bounds))
        let name = AssistantPreferences.provider.title
        XCTAssertEqual(menu.items.prefix(2).map(\.title), ["翻译 · " + name, "搜索 · " + name])
        XCTAssertEqual(menu.items.last?.title, "复制")
        XCTAssertEqual(base.items.map(\.title), ["复制"])
        XCTAssertTrue(menu.items.prefix(2).allSatisfy { $0.toolTip?.contains(name) == true })
        XCTAssertNil(presenter.active)
        presenter.close()
        XCTAssertNil(presenter.active)
    }
    #endif
}

final class LookupPlacementTests: XCTestCase {
    func testVerticalHingePlacesResultsInTheOtherPane() {
        let size = CGSize(width: 820, height: 600)
        let division = CGRect(x: 390, y: -8, width: 12, height: 620)
        let left = CGRect(x: 0, y: 0, width: 390, height: 600)
        let right = CGRect(x: 402, y: 0, width: 418, height: 600)
        XCTAssertEqual(LookupPlacement.otherPane(size: size, divisions: [division], selection: CGPoint(x: 42, y: 200)), right)
        XCTAssertEqual(LookupPlacement.otherPane(size: size, divisions: [division], selection: CGPoint(x: 802, y: 130)), left)
        XCTAssertNil(LookupPlacement.otherPane(size: size, divisions: [division], selection: CGPoint(x: 396, y: 130)))
    }

    func testHorizontalHingePlacesResultsOppositeTheSelection() {
        let size = CGSize(width: 460, height: 720)
        let division = CGRect(x: 0, y: 330, width: 460, height: 20)
        let top = CGRect(x: 0, y: 0, width: 460, height: 330)
        let bottom = CGRect(x: 0, y: 350, width: 460, height: 370)
        XCTAssertEqual(LookupPlacement.otherPane(size: size, divisions: [division], selection: CGPoint(x: 90, y: 20)), bottom)
        XCTAssertEqual(LookupPlacement.otherPane(size: size, divisions: [division], selection: CGPoint(x: 300, y: 705)), top)
    }

    func testFallbackForSmallPaneNoHingeAndOffscreenSelections() {
        let size = CGSize(width: 720, height: 540)
        let narrow = CGRect(x: 280, y: 0, width: 10, height: 540)
        let short = CGRect(x: 0, y: 230, width: 720, height: 12)
        let point = CGPoint(x: 600, y: 480)
        for divisions in [[], [narrow], [short], [CGRect(x: 10, y: 0, width: 10, height: 20)],
                          [CGRect(x: 740, y: 0, width: 10, height: 540)]] {
            XCTAssertNil(LookupPlacement.otherPane(size: size, divisions: divisions, selection: point))
        }
        XCTAssertNil(LookupPlacement.otherPane(size: size, divisions: [narrow], selection: CGPoint(x: -1, y: 42)))
    }
}
