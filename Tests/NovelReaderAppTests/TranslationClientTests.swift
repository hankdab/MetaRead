import Foundation
import XCTest
@testable import NovelReaderApp

// A closed transport: even an unexpected host or missing header is intercepted.
private final class SelectionStub: URLProtocol, @unchecked Sendable {
    typealias Handler = @Sendable (URLRequest, [String: Any]) throws -> (Int, String)
    private final class Registry: @unchecked Sendable {
        let lock = NSLock()
        var handlers: [String: Handler] = [:]
    }
    private static let registry = Registry()
    static func register(_ key: String, _ handler: Handler?) {
        registry.lock.withLock { registry.handlers["Bearer " + key] = handler }
    }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        do {
            let key = request.value(forHTTPHeaderField: "Authorization") ?? ""
            let handler = try XCTUnwrap(Self.registry.lock.withLock { Self.registry.handlers[key] })
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            let body: Any
            if let data = request.httpBody {
                body = try JSONSerialization.jsonObject(with: data)
            } else {
                let stream = try XCTUnwrap(request.httpBodyStream)
                stream.open()
                defer { stream.close() }
                body = try JSONSerialization.jsonObject(with: stream)
            }
            let (status, data) = try handler(request, XCTUnwrap(body as? [String: Any]))
            var headers = ["Content-Type": "application/json"]
            if (300...399).contains(status) { headers["Location"] = "https://redirect.invalid/" }
            let response = try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status,
                                                        httpVersion: nil, headerFields: headers))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(data.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }
}

private let openAIText = #"{"status":"completed","output":[{"type":"reasoning"},{"type":"message","role":"assistant","status":"completed","content":[{"type":"output_text","text":"晨雾"}]}]}"#
private let deepSeekText = #"{"choices":[{"finish_reason":"stop","message":{"content":"晨雾","reasoning_content":"内部推理"}}]}"#

@MainActor
final class TranslationClientTests: XCTestCase {
    private func fixture(_ handler: @escaping SelectionStub.Handler) -> (TranslationClient, String) {
        let key = "fixture-" + UUID().uuidString
        SelectionStub.register(key, handler)
        addTeardownBlock { SelectionStub.register(key, nil) }
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SelectionStub.self]
        return (TranslationClient(session: URLSession(configuration: config)), key)
    }

    private func expect(_ expected: TranslationError, _ op: () async throws -> Void) async {
        do { try await op(); XCTFail("Expected error") }
        catch {
            XCTAssertEqual(error as? TranslationError, expected)
            XCTAssertFalse(error.localizedDescription.contains("fixture-"))
            XCTAssertFalse(error.localizedDescription.contains("用户原文"))
        }
    }

    func testOpenAITranslationUsesResponsesWithoutSearchOrPersistence() async throws {
        let (client, key) = fixture { request, body in
            XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
            XCTAssertEqual(Set(body.keys), ["model", "input", "instructions", "store", "stream", "tool_choice"])
            XCTAssertEqual(body["input"] as? String, "morning fog")
            XCTAssertTrue((body["instructions"] as? String)?.contains("简体中文") == true)
            XCTAssertEqual(body["model"] as? String, "gpt-5.4-mini")
            XCTAssertEqual(body["store"] as? Bool, false)
            XCTAssertEqual(body["stream"] as? Bool, false)
            XCTAssertEqual(body["tool_choice"] as? String, "none")
            return (200, openAIText)
        }
        let translated = try await client.translate(text: "morning fog", targetLanguage: "简体中文",
                                                    provider: .openAI, model: "", apiKey: key)
        XCTAssertEqual(translated, "晨雾")
    }

    func testDeepSeekTranslationUsesChatAndOnlyFinalText() async throws {
        let (client, key) = fixture { request, body in
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/chat/completions")
            XCTAssertEqual(Set(body.keys), ["model", "messages", "stream", "thinking"])
            XCTAssertEqual(body["model"] as? String, "deepseek-flash")
            XCTAssertEqual(body["stream"] as? Bool, false)
            XCTAssertEqual((body["thinking"] as? [String: String])?["type"], "disabled")
            let messages = try XCTUnwrap(body["messages"] as? [[String: String]])
            XCTAssertEqual(messages.map { $0["role"] }, ["system", "user"])
            XCTAssertTrue(messages.first?["content"]?.contains("中文") == true)
            XCTAssertEqual(messages.last?["content"], "fog")
            return (200, deepSeekText)
        }
        let translated = try await client.translate(text: "fog", targetLanguage: "中文",
                                                    provider: .deepSeek, model: " ", apiKey: key)
        XCTAssertEqual(translated, "晨雾")
    }

    func testExplanationForBothProvidersUsesCustomModelAndNoTools() async throws {
        for provider in TranslationProvider.allCases where !provider.isLocal {
            let (client, key) = fixture { request, body in
                XCTAssertEqual(body["model"] as? String, "my-model")
                XCTAssertNil(body["tools"])
                let instructions = body["instructions"] as? String ?? (body["messages"] as? [[String:String]])?.first?["content"]
                XCTAssertTrue(instructions?.contains("解释") == true)
                return (200, provider == .openAI ? openAIText : deepSeekText)
            }
            let explanation = try await client.explain(text: "fog", provider: provider, model: "my-model", apiKey: key)
            XCTAssertEqual(explanation, "晨雾")
        }
    }

    func testOpenAISearchRequiresRealSearchAndLinksOnlyMatchingAnnotations() async throws {
        let (client, key) = fixture { request, body in
            XCTAssertEqual(request.url?.absoluteString, "https://api.openai.com/v1/responses")
            XCTAssertEqual(body["tool_choice"] as? String, "required")
            XCTAssertEqual(body["tools"] as? [[String:String]], [["type":"web_search"]])
            XCTAssertEqual(body["input"] as? String, "天气")
            XCTAssertEqual(body["include"] as? [String], ["web_search_call.action.sources"])
            XCTAssertEqual(body["store"] as? Bool, false)
            return (200, """
            {"status":"completed","output":[
              {"type":"web_search_call","status":"completed","action":{"type":"search","sources":[{"url":"https://weather.example.org/"}]}},
              {"type":"message","status":"completed","role":"assistant","content":[
                {"type":"output_text","text":"今晨有雾[1]。","annotations":[
                  {"type":"url_citation","url":"https://weather.example.org/","title":"天气记录","start_index":4,"end_index":7},
                  {"type":"url_citation","url":"https://other.example.org/","title":"未经核对","start_index":0,"end_index":1}
                ]}
              ]}
            ]}
            """)
        }
        let answer = try await client.search(text: "天气", provider: .openAI, model: "", apiKey: key)
        XCTAssertEqual(answer.text, "今晨有雾 [1]。")
        XCTAssertEqual(answer.sources.map(\.title), ["天气记录"])
        XCTAssertEqual(answer.attributedText.runs.compactMap(\.link).map(\.absoluteString), ["https://weather.example.org/"])
    }

    func testOpenAISearchWillNotInventSources() async {
        let msg = #"{"type":"message","status":"completed","role":"assistant","content":[{"type":"output_text","text":"[link](https://example.org)"}]}"#
        let search = #"{"type":"web_search_call","status":"completed","action":{"type":"search"}}"#
        let annotation = #"{"type":"message","status":"completed","role":"assistant","content":[{"type":"output_text","text":"a[1]","annotations":[{"type":"url_citation","url":"https://example.org","start_index":1,"end_index":4}]}]}"#
        for items in [msg, search + "," + msg, annotation, search + "," + annotation.replacingOccurrences(of: "https:", with: "http:")] {
            let (client, key) = fixture { _, _ in (200, "{\"status\":\"completed\",\"output\":[\(items)]}") }
            await expect(.noSources) { _ = try await client.search(text: "x", provider: .openAI, model: "", apiKey: key) }
        }
    }

    func testDeepSeekSearchUsesStructuredResultsAndNoSecondRequest() async throws {
        let (client, key) = fixture { request, body in
            XCTAssertEqual(request.url?.absoluteString, "https://api.deepseek.com/v1/tools/search")
            XCTAssertEqual(Set(body.keys), ["query", "count", "need_content"])
            XCTAssertEqual(body["query"] as? String, "晨雾")
            XCTAssertEqual(body["need_content"] as? Bool, false)
            return (200, """
            {"results":[
                {"url":"javascript:alert(1)"},{"url":"http://example.org/"},
                {"url":"https://user:pwd@example.org/"},{"url":"https://127.0.0.1/"},
                {"url":"https://example.org/story","title":"故事","snippet":"短摘要","summary":"忽略长摘要"},
                {"url":"https://example.org/story","title":"重复"}
            ]}
            """)
        }
        let result = try await client.search(text: "晨雾", provider: .deepSeek, model: "unused", apiKey: key)
        XCTAssertEqual(result.sources.map(\.title), ["故事"])
        XCTAssertEqual(result.text, "1. 故事\n短摘要")
        XCTAssertEqual(result.attributedText.runs.compactMap(\.link).count, 1)
    }

    func testInvalidInputNeverReachesNetwork() async {
        let (client, key) = fixture { _, _ in XCTFail("Client must reject before sending"); return (200, deepSeekText) }
        for (text, token, error) in [("x", "", TranslationError.missingKey), ("x", "a\nb", .invalidKey),
                                     ("  ", key, .emptyText), (String(repeating: "字", count: 4001), key, .textTooLong)] {
            await expect(error) { _ = try await client.explain(text: text, provider: .deepSeek, model: "", apiKey: token) }
        }
    }

    func testRedirectDelegateDeclinesSameAndCrossOriginRedirects() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [SelectionStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let original = try XCTUnwrap(URL(string: "https://api.openai.com/v1/responses"))
        let task = session.dataTask(with: original) // Intentionally never resumed.
        for destination in ["https://api.openai.com/other", "https://redirect.invalid/"] {
            let response = try XCTUnwrap(HTTPURLResponse(url: original, statusCode: 307,
                                                         httpVersion: nil, headerFields: ["Location": destination]))
            let request = URLRequest(url: try XCTUnwrap(URL(string: destination)))
            let approval: URLRequest? = await withCheckedContinuation { continuation in
                RejectTranslationRedirects().urlSession(session, task: task, willPerformHTTPRedirection: response,
                                                         newRequest: request) { continuation.resume(returning: $0) }
            }
            XCTAssertNil(approval)
        }
    }

    func testHTTPFailuresDoNotEchoBodyOrSecret() async {
        for (code, expected) in [(302, TranslationError.redirected), (307, .redirected), (401, .invalidKey), (402, .balance),
                                 (403, .forbidden), (429, .rateLimited), (503, .serviceUnavailable), (200, .badResponse)] {
            let (client, key) = fixture { req, _ in
                guard req.url?.host == "api.deepseek.com" else {
                    XCTFail("Redirect left the provider")
                    throw URLError(.badURL)
                }
                return (code, "用户原文" + (req.value(forHTTPHeaderField: "Authorization") ?? ""))
            }
            await expect(expected) { _ = try await client.explain(text: "用户原文", provider: .deepSeek, model: "", apiKey: key) }
        }
    }

    func testRejectsTruncatedAnswersInsteadOfDisplayingPartialTranslations() async {
        for provider in TranslationProvider.allCases where !provider.isLocal {
            let (client, key) = fixture { _, _ in
                (200, provider == .openAI
                 ? openAIText.replacingOccurrences(of: "completed", with: "incomplete")
                 : deepSeekText.replacingOccurrences(of: "stop", with: "length"))
            }
            await expect(.incomplete) {
                _ = try await client.translate(text: "fog", targetLanguage: "中文", provider: provider, model: "", apiKey: key)
            }
        }
    }

    func testCancelledSelectionDoesNotSendText() async {
        let (client, key) = fixture { _, _ in XCTFail("Cancelled before submission"); return (200, openAIText) }
        let task = Task { @MainActor in
            try await client.search(text: "用户原文", provider: .openAI, model: "", apiKey: key)
        }
        task.cancel()
        await expect(.cancelled) { _ = try await task.value }
    }

    func testNetworkFailureCancellationAndTimeout() async {
        for (code, expected) in [(URLError.Code.timedOut, TranslationError.timedOut), (.cancelled, .cancelled),
                                 (.notConnectedToInternet, .offline), (.serverCertificateUntrusted, .transport)] {
            let (client, key) = fixture { _, _ in throw URLError(code) }
            await expect(expected) { _ = try await client.explain(text: "x", provider: .openAI, model: "", apiKey: key) }
        }
    }
}
