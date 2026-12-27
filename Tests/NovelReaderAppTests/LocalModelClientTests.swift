import Foundation
import XCTest
@testable import NovelReaderApp

private let formulaPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!

// Intercept every request, including requests with an unexpected URL or missing key.
private final class FormulaStub: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        do {
            let url = try XCTUnwrap(request.url)
            let host = try XCTUnwrap(url.host)
            XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
            XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-store")
            var code = 200
            let output: String
            switch host {
            case "reject.local":
                XCTFail("Unexpected request")
                throw URLError(.badURL)
            case "redirect.local":
                code = 307
                output = ""
            case "timeout.local":
                throw URLError(.timedOut)
            case "api.openai.com", "api.deepseek.com", "127.0.0.1", "strata.local":
                let token = request.value(forHTTPHeaderField: "Authorization")
                switch host {
                case "127.0.0.1": XCTAssertNil(token)
                case "strata.local": XCTAssertEqual(token, "Bearer local-fixture")
                default: XCTAssertEqual(token, "Bearer cloud-fixture")
                }
                if request.httpMethod == "GET" {
                    XCTAssertEqual(url.path, "/v1/models")
                    XCTAssertNil(request.httpBodyStream)
                    output = #"{"data":[{"id":"demo:7b"},{"id":"demo:7b"},{"id":""},{"id":"demo:cloud"}]}"#
                } else {
                    output = try checkCompletion(url)
                }
            default:
                XCTFail("Unexpected host")
                throw URLError(.badURL)
            }
            let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: code, httpVersion: nil,
                headerFields: code == 307 ? ["Location": "https://reject.local/"] : nil))
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: Data(output.utf8))
            client?.urlProtocolDidFinishLoading(self)
        } catch { client?.urlProtocol(self, didFailWithError: error) }
    }

    private func checkCompletion(_ url: URL) throws -> String {
        XCTAssertEqual(request.httpMethod, "POST")
        let json: Any
        if let data = request.httpBody {
            json = try JSONSerialization.jsonObject(with: data)
        } else {
            let stream = try XCTUnwrap(request.httpBodyStream)
            stream.open()
            defer { stream.close() }
            json = try JSONSerialization.jsonObject(with: stream)
        }
        let body = try XCTUnwrap(json as? [String: Any])
        XCTAssertEqual(body["stream"] as? Bool, false)
        XCTAssertNil(body["tools"])
        let image = "data:image/png;base64," + formulaPNG.base64EncodedString()
        if url.host == "api.openai.com" {
            XCTAssertEqual(url.absoluteString, "https://api.openai.com/v1/responses")
            XCTAssertEqual(body["store"] as? Bool, false)
            XCTAssertEqual(body["tool_choice"] as? String, "none")
            let input = try XCTUnwrap(body["input"] as? [[String: Any]])
            let parts = try XCTUnwrap(input.first?["content"] as? [[String: String]])
            XCTAssertEqual(parts, [["type": "input_text", "text": "a=b"], ["type": "input_image", "image_url": image]])
            return #"{"status":"completed","output":[{"type":"message","role":"assistant","status":"completed","content":[{"type":"output_text","text":"相等"}]}]}"#
        }
        if url.host == "api.deepseek.com" {
            XCTAssertEqual(url.absoluteString, "https://api.deepseek.com/chat/completions")
            XCTAssertEqual(body["model"] as? String, "deepseek-flash")
        } else {
            XCTAssertEqual(url.path, "/v1/chat/completions")
            XCTAssertEqual(body["model"] as? String, "demo:7b")
            XCTAssertNil(body["thinking"])
        }
        let messages = try XCTUnwrap(body["messages"] as? [[String: Any]])
        XCTAssertEqual(messages.compactMap { $0["role"] as? String }, ["system", "user"])
        if let text = messages.last?["content"] as? String {
            if text == #"[[1,"a=b"]]"# {
                return #"{"choices":[{"finish_reason":"stop","message":{"content":"[[1,\"相等\"]]"}}]}"#
            }
            XCTAssertEqual(text, "a=b")
        } else {
            let parts = try XCTUnwrap(messages.last?["content"] as? [[String: Any]])
            XCTAssertEqual(parts.count, 2)
            XCTAssertEqual(parts.first?["text"] as? String, "a=b")
            XCTAssertEqual(parts.last?["type"] as? String, "image_url")
            XCTAssertEqual((parts.last?["image_url"] as? [String: String])?["url"], image)
        }
        return #"{"choices":[{"finish_reason":"stop","message":{"content":"相等"}}]}"#
    }
}

@MainActor
final class LocalModelClientTests: XCTestCase {
    private func client(_ base: String?) -> TranslationClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [FormulaStub.self]
        config.httpAdditionalHeaders = ["Authorization": "Bearer never-forward"]
        return TranslationClient(session: URLSession(configuration: config), localBaseURL: base)
    }

    private func expect(_ errorCase: TranslationError, _ action: () async throws -> Void) async {
        do { try await action(); XCTFail("Expected rejection") }
        catch { XCTAssertEqual(error as? TranslationError, errorCase) }
    }

    func testRestrictedAddresses() throws {
        // Account identifiers only. Never access the machine's actual Keychain.
        let accounts = try TranslationProvider.allCases.map {
            try TranslationKeys.account($0, endpoint: "http://localhost:11434")
        }
        XCTAssertEqual(Set(accounts).count, accounts.count)
        let account = try TranslationKeys.account(.ollama, endpoint: "http://localhost:11434/v1/")
        XCTAssertTrue(accounts.contains(account))
        XCTAssertNotEqual(account, try TranslationKeys.account(.ollama, endpoint: "http://localhost:1234"))
        XCTAssertThrowsError(try TranslationKeys.account(.strata, endpoint: nil))
        for host in ["localhost", "127.0.0.1", "[::1]", "172.16.0.1", "172.31.255.255", "192.168.0.1", "10.1.2.3", "mac-book.local"] {
            for path in ["", "/", "/v1", "/v1/"] {
                let url = try TranslationClient.validatedLocalBaseURL(" HTTP://\(host):11434\(path) ")
                XCTAssertEqual(url.absoluteString, "http://\(host):11434/v1")
            }
        }
        for address in ["", "file:///tmp", "https://example.com", "http://bad.local@localhost", "http://localhost:",
                        "http://127.1", "http://010.0.0.1", "https://172.32.0.1", "http://172.15.1.1",
                        "http://169.254.169.254", "http://localhost:0", "http://localhost:65536", "http://localhost/#",
                        "https://10.0.0.1?", "http://a..local", "http://%6Cocalhost", "http://localhost/../v1",
                        "http://localhost\\@evil.local", "https://localhost:443/v1/chat/completions"] {
            XCTAssertThrowsError(try TranslationClient.validatedLocalBaseURL(address), address)
        }
        for host in ["192.168.0.1", "127.evil.local", "mac.local"] {
            XCTAssertThrowsError(try TranslationClient.validatedLocalBaseURL("http://\(host)", apiKey: "test"))
        }
        for host in ["127.0.0.1", "[::1]", "localhost"] {
            XCTAssertNoThrow(try TranslationClient.validatedLocalBaseURL("http://\(host)", apiKey: "test"))
        }
    }

    func testLocalProvidersTranslatePDFAndExplainFormula() async throws {
        for provider in [TranslationProvider.ollama, .strata] {
            let client = client(provider == .ollama ? "http://127.0.0.1:11434/" : "https://strata.local/v1")
            let key = provider == .ollama ? "" : "local-fixture"
            let ids = try await client.localModels(provider: provider, apiKey: key)
            XCTAssertEqual(ids, provider == .ollama ? ["demo:7b"] : ["demo:7b", "demo:cloud"])
            let lines = try await client.translatePDFLines(["a=b"], targetLanguage: "中文", provider: provider,
                                                          model: "demo:7b", apiKey: key)
            XCTAssertEqual(lines, ["相等"])
            for image: Data? in [nil, formulaPNG] {
                let answer = try await client.explainFormula(text: "a=b", imagePNG: image, provider: provider,
                                                             model: "demo:7b", apiKey: key)
                XCTAssertEqual(answer, "相等")
            }
        }
    }

    func testCloudFormulaImageUsesOfficialEndpoint() async throws {
        for provider in [TranslationProvider.openAI, .deepSeek] {
            let answer = try await client("https://reject.local").explainFormula(
                text: "a=b", imagePNG: formulaPNG, provider: provider, model: "", apiKey: "cloud-fixture")
            XCTAssertEqual(answer, "相等")
        }
    }

    func testLocalActionsNeverOfferWebSearchAndAcceptModelsWithTags() async throws {
        for provider in [TranslationProvider.ollama, .strata] {
            XCTAssertEqual(LookupMode.available(for: provider), [.translate, .explain])
            let client = client("http://127.0.0.1:11434")
            let result = try await client.explain(text: "a=b", provider: provider, model: "demo:7b", apiKey: "")
            XCTAssertEqual(result, "相等")
        }
        XCTAssertEqual(LookupMode.available(for: .deepSeek), [.translate, .search])
        XCTAssertEqual(LookupMode.available(for: .openAI), [.translate, .search])
    }

    func testPreflightAndTransportFailures() async {
        let blocked = client("http://reject.local")
        await expect(.invalidLocalURL) { _ = try await self.client(nil).localModels(provider: .ollama, apiKey: "") }
        await expect(.insecureLocalKey) { _ = try await blocked.localModels(provider: .strata, apiKey: "fake") }
        await expect(.invalidLocalURL) { _ = try await blocked.localModels(provider: .openAI, apiKey: "fake") }
        await expect(.redirected) { _ = try await self.client("https://redirect.local").localModels(provider: .strata, apiKey: "fake") }
        await expect(.timedOut) { _ = try await self.client("http://timeout.local").localModels(provider: .ollama, apiKey: "") }
        for provider in [TranslationProvider.ollama, .strata] {
            XCTAssertFalse(provider.supportsWebSearch)
            await expect(.unsupportedSearch) { _ = try await blocked.search(text: "a=b", provider: provider, model: "x", apiKey: "") }
            await expect(.missingLocalModel) { _ = try await blocked.explain(text: "a=b", provider: provider, model: "", apiKey: "") }
        }
        await expect(.cloudModel) { _ = try await blocked.explain(text: "a=b", provider: .ollama, model: "demo:cloud", apiKey: "") }
        await expect(.unsupportedImage) {
            _ = try await blocked.explainFormula(text: "x", imagePNG: formulaPNG, provider: .deepSeek, model: "deepseek-v4-pro", apiKey: "")
        }
        await expect(.invalidFormulaImage) {
            _ = try await blocked.explainFormula(text: "", imagePNG: Data("%PDF".utf8), provider: .strata, model: "demo", apiKey: "")
        }
    }
}
