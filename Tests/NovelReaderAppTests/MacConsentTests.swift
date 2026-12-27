#if os(macOS) && MAC_APP_STORE
import Foundation
import XCTest
import os
@testable import NovelReaderApp

/// Intercept every URL, including unexpected ones. This session never falls back to HTTP.
private final class ConsentStub: URLProtocol, @unchecked Sendable {
    private static let requests = OSAllocatedUnfairLock(initialState: 0)
    static var count: Int { requests.withLock { $0 } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        Self.requests.withLock { $0 += 1 }
        guard let url = request.url, url.host == "api.deepseek.com",
              request.value(forHTTPHeaderField: "Authorization") == "Bearer synthetic-test" else {
            XCTFail("Unexpected provider or authorization")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let json: String
        switch url.path {
        case "/chat/completions":
            json = #"{"choices":[{"finish_reason":"stop","message":{"content":"新译文"}}]}"#
        case "/v1/tools/search":
            json = #"{"results":[{"title":"结果","url":"https://books.example.org/reference","snippet":"释义"}]}"#
        default:
            XCTFail("Unexpected endpoint")
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
final class MacConsentTests: XCTestCase {
    private func waitForPhase(_ lookup: ReadingLookup, file: StaticString = #filePath, line: UInt = #line,
                              _ matches: (ReadingLookup.Phase) -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !matches(lookup.phase) {
            guard ContinuousClock.now < deadline else { return XCTFail("Phase timed out", file: file, line: line) }
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func testMacConsent() async throws {
        // The app reads standard defaults. Only run under SwiftPM's standalone XCTest domain.
        try XCTSkipUnless(Bundle.main.bundleIdentifier == "com.apple.dt.xctest.tool",
                          "Run swift test -Xswiftc -DMAC_APP_STORE --filter MacConsentTests outside the app host")
        let defaults = UserDefaults.standard
        let ds = AssistantPreferences.consentKey(.deepSeek)
        let oa = AssistantPreferences.consentKey(.openAI)
        let previous = [ds, oa].map { ($0, defaults.object(forKey: $0)) }
        defer { for (key, value) in previous { defaults.set(value, forKey: key) } }
        defaults.removeObject(forKey: ds)
        defaults.removeObject(forKey: oa)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ConsentStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let client = TranslationClient(session: session)
        func make(_ mode: LookupMode, provider: TranslationProvider = .deepSeek,
                  key: String = "synthetic-test") -> ReadingLookup {
            ReadingLookup(mode, text: "测试文字", provider: provider, client: client, readKey: { _ in key })
        }
        let initial = ConsentStub.count
        let missing = make(.translate, key: "")
        missing.start()
        try await waitForPhase(missing) { if case .failed(.missingKey) = $0 { return true }; return false }

        let lookup = make(.translate)
        lookup.start()
        try await waitForPhase(lookup) { if case .awaitingConsent = $0 { return true }; return false }
        lookup.cancel()
        lookup.allowSharingAndStart()
        XCTAssertFalse(defaults.bool(forKey: ds))
        XCTAssertEqual(ConsentStub.count, initial)

        lookup.start()
        try await waitForPhase(lookup) { if case .awaitingConsent = $0 { return true }; return false }
        lookup.allowSharingAndStart()
        try await waitForPhase(lookup) { if case .translated("新译文") = $0 { return true }; return false }
        XCTAssertTrue(defaults.bool(forKey: ds))
        XCTAssertFalse(defaults.bool(forKey: oa))
        XCTAssertEqual(ConsentStub.count, initial + 1)

        let other = make(.search, provider: .openAI)
        other.start()
        try await waitForPhase(other) { if case .awaitingConsent = $0 { return true }; return false }
        other.cancel()
        XCTAssertEqual(ConsentStub.count, initial + 1)

        let search = make(.search)
        search.start()
        try await waitForPhase(search) { if case .searched = $0 { return true }; return false }
        XCTAssertEqual(ConsentStub.count, initial + 2)
        defaults.set(false, forKey: ds)
        search.start()
        try await waitForPhase(search) { if case .awaitingConsent = $0 { return true }; return false }
        XCTAssertEqual(ConsentStub.count, initial + 2)
    }
}
#endif
