import Foundation

struct NovelIdentity: Codable, Hashable, Sendable {
    var connectionID: UUID
    var serverURL: URL
    var site: String
    var bookID: String
}

enum NovelDownloadTarget: String, Codable, CaseIterable, Identifiable, Sendable {
    case device, server, epub, txt
    var id: String { rawValue }
    var title: String {
        switch self {
        case .device: "本机离线"
        case .server: "仅服务器"
        case .epub: "EPUB 文件"
        case .txt: "TXT 文件"
        }
    }
}

struct NovelDownloadRequest: Codable, Hashable, Sendable {
    var identity: NovelIdentity
    var target: NovelDownloadTarget
    var chapterIDs: [String]
    var serverTaskID: String?
    var exportedPaths: [String]?
}

struct NovelSite: Decodable, Identifiable, Sendable {
    var key: String
    var displayName: String
    var capabilities: Capabilities
    var id: String { key }
    struct Capabilities: Decodable, Sendable {
        var download: Bool
        var search: Bool
        enum CodingKeys: String, CodingKey { case download = "Download", search = "Search" }
    }
}

struct NovelMeta: Decodable, Sendable {
    var allSources: [NovelSite]
    var defaultSources: [NovelSite]?
}

struct NovelVariant: Decodable, Hashable, Identifiable, Sendable {
    var site: String
    var bookId: String
    var title: String
    var author: String
    var description: String?
    var url: String?
    var coverUrl: String?
    var latestChapter: String?
    var id: String { "\(site.utf8.count):\(site)\(bookId)" }
}

struct NovelSearchGroup: Decodable, Identifiable, Sendable {
    var key: String
    var title: String
    var author: String
    var description: String?
    var coverUrl: String?
    var primary: NovelVariant
    var variants: [NovelVariant]?
    var id: String { key }
    var sources: [NovelVariant] {
        var seen = Set<String>()
        return ([primary] + (variants ?? [])).filter { seen.insert($0.id).inserted }
    }
}

struct NovelSearchResponse: Decodable, Sendable {
    var results: [NovelSearchGroup]?
    var warnings: [Warning]?
    var page: Int
    var hasNext: Bool
    var total: Int
    struct Warning: Decodable, Sendable { var site: String; var error: String }
}

struct NovelRemoteChapter: Decodable, Sendable {
    var id: String
    var title: String
    var content: String?
    var url: String?
    var locked: Bool?
}

struct NovelRemoteBook: Decodable, Sendable {
    var site: String
    var id: String
    var title: String
    var author: String
    var description: String?
    var sourceUrl: String?
    var coverUrl: String?
    var chapters: [NovelRemoteChapter]?
}

struct NovelDetailResponse: Decodable, Sendable {
    var book: NovelRemoteBook
    var chapterPage: Page
    struct Page: Decodable, Sendable { var page: Int; var total: Int; var hasNext: Bool }
}

struct NovelRemoteTask: Decodable, Sendable {
    var id: String
    var site: String
    var bookId: String
    var status: String
    var phase: String
    var totalChapters: Int
    var completedChapters: Int
    var exported: [String]?
    var error: String?
    var currentChapter: String?
    var progress: Double {
        guard totalChapters > 0 else { return 0 }
        return min(1, max(0, Double(completedChapters) / Double(totalChapters)))
    }
}

enum NovelAPIError: LocalizedError {
    case message(String)
    var errorDescription: String? { if case .message(let text) = self { text } else { nil } }
}

/// DTOs use Id/Url spelling so the standard snake-case decoder preserves opaque identifiers.
struct GoNovelClient: Sendable {
    let session: URLSession
    init(session: URLSession = .shared) { self.session = session }

    static func normalizedURL(_ url: URL) throws -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["http", "https"].contains(parts.scheme?.lowercased() ?? ""),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil else {
            throw NovelAPIError.message("请填写 HTTP 或 HTTPS 服务地址，账号和密码请单独填写。")
        }
        parts.scheme = parts.scheme?.lowercased()
        parts.host = host.lowercased()
        var path = parts.path.split(separator: "/").map(String.init)
        if path.last != "novel" { path.append("novel") }
        parts.path = "/" + path.joined(separator: "/")
        guard let normalized = parts.url else { throw NovelAPIError.message("服务地址无效") }
        return normalized
    }

    func request(connection: NASConnection, path: String, query: [URLQueryItem] = [], body: Data? = nil) throws -> URLRequest {
        let base = try Self.normalizedURL(connection.baseURL)
        var components = URLComponents(url: base.appending(path: path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { components.queryItems = query }
        var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 90)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if !connection.username.isEmpty {
            let credential = Data("\(connection.username):\(connection.password)".utf8).base64EncodedString()
            request.setValue("Basic \(credential)", forHTTPHeaderField: "Authorization")
        }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body
        }
        return request
    }

    private func decoded<T: Decodable & Sendable>(_ type: T.Type, _ request: URLRequest) async throws -> T {
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        try validate(data: data, response: response)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        do { return try decoder.decode(type, from: data) }
        catch { throw NovelAPIError.message("服务返回格式不兼容，请确认地址指向 go-novel-dl，而非旧版 Reader。") }
    }

    private func validate(data: Data, response: URLResponse) throws {
        guard let http = response as? HTTPURLResponse else { throw NovelAPIError.message("服务响应无效") }
        guard (200..<300).contains(http.statusCode) else {
            struct Failure: Decodable { var error: String? }
            let message = (try? JSONDecoder().decode(Failure.self, from: data))?.error
            throw NovelAPIError.message(message ?? "服务器返回 HTTP \(http.statusCode)")
        }
    }

    func connect(_ connection: NASConnection) async throws -> NovelMeta {
        struct Health: Decodable, Sendable { var status: String }
        var healthRequest = try request(connection: connection, path: "healthz")
        healthRequest.timeoutInterval = 10
        let health = try await decoded(Health.self, healthRequest)
        guard health.status == "ok" else { throw NovelAPIError.message("服务健康检查未通过") }
        var metaRequest = try request(connection: connection, path: "api/meta")
        metaRequest.timeoutInterval = 15
        return try await decoded(NovelMeta.self, metaRequest)
    }

    func search(_ keyword: String, connection: NASConnection, site: String? = nil, page: Int = 1) async throws -> NovelSearchResponse {
        struct Payload: Encodable {
            var keyword: String
            var scope = "all"
            var sites: [String]
            var page: Int
            var page_size = 20
        }
        let payload = Payload(keyword: keyword, sites: site.map { [$0] } ?? [], page: page)
        var request = try request(connection: connection, path: "api/search", body: JSONEncoder().encode(payload))
        request.timeoutInterval = 195
        return try await decoded(NovelSearchResponse.self, request)
    }

    func book(identity: NovelIdentity, connection: NASConnection, local: Bool = false) async throws -> NovelRemoteBook {
        var page = 1
        var book: NovelRemoteBook?
        var chapters: [NovelRemoteChapter] = []
        var seen = Set<String>()
        var expectedTotal: Int?
        while true {
            try Task.checkCancellation()
            let query = [URLQueryItem(name: "site", value: identity.site), .init(name: "book_id", value: identity.bookID),
                         .init(name: "chapter_page", value: String(page)), .init(name: "chapter_page_size", value: "500"),
                         .init(name: "local", value: local ? "true" : "false")]
            let response = try await decoded(NovelDetailResponse.self, request(connection: connection, path: "api/books/detail", query: query))
            guard response.book.site == identity.site, response.book.id == identity.bookID,
                  response.chapterPage.page == page, response.chapterPage.total >= 0,
                  expectedTotal == nil || expectedTotal == response.chapterPage.total else {
                throw NovelAPIError.message("目录分页发生变化，请重新加载；未覆盖已有缓存。")
            }
            expectedTotal = response.chapterPage.total
            if book == nil { book = response.book }
            let batch = response.book.chapters ?? []
            for chapter in batch {
                guard !chapter.id.isEmpty, seen.insert(chapter.id).inserted else {
                    throw NovelAPIError.message("目录含空白或重复章节标识，无法保证缓存完整。")
                }
                chapters.append(chapter)
            }
            if !response.chapterPage.hasNext { break }
            guard !batch.isEmpty, chapters.count < response.chapterPage.total, page < 2000 else {
                throw NovelAPIError.message("目录分页异常，已停止读取。")
            }
            page += 1
        }
        guard var complete = book, chapters.count == expectedTotal else {
            throw NovelAPIError.message("目录不完整，请重试。")
        }
        complete.chapters = chapters
        return complete
    }

    func chapter(identity: NovelIdentity, chapter: Chapter, connection: NASConnection) async throws -> String {
        guard let remoteID = chapter.remoteID, !remoteID.isEmpty else { throw NovelAPIError.message("缺少章节标识，请刷新目录。") }
        guard chapter.isLocked != true else { throw NovelAPIError.message("此章节已锁定，需要在来源站点取得访问权限。") }
        struct Envelope: Decodable, Sendable { var chapter: NovelRemoteChapter }
        let query = [URLQueryItem(name: "site", value: identity.site), .init(name: "book_id", value: identity.bookID),
                     .init(name: "chapter_id", value: remoteID), .init(name: "title", value: chapter.title), .init(name: "url", value: chapter.url?.absoluteString)]
        let result = try await decoded(Envelope.self, request(connection: connection, path: "api/chapter-content", query: query)).chapter
        guard result.id == remoteID else { throw NovelAPIError.message("服务器返回的章节与请求不一致，未写入缓存。") }
        guard result.locked != true else { throw NovelAPIError.message("此章节已锁定，未写入缓存。") }
        let text = (result.content ?? "").replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw NovelAPIError.message("服务器返回空正文，未标记为已下载。") }
        return text
    }

    func createDownload(identity: NovelIdentity, title: String, target: NovelDownloadTarget, connection: NASConnection) async throws -> NovelRemoteTask {
        struct Payload: Encodable { var site: String; var book_id: String; var title: String; var target: String; var formats: [String] }
        struct Envelope: Decodable, Sendable { var task: NovelRemoteTask }
        let payload = Payload(site: identity.site, book_id: identity.bookID, title: title,
                              target: target == .server ? "local" : "export", formats: target == .server ? [] : [target.rawValue])
        return try await decoded(Envelope.self, request(connection: connection, path: "api/download-tasks", body: JSONEncoder().encode(payload))).task
    }

    func downloadTask(_ id: String, connection: NASConnection) async throws -> NovelRemoteTask {
        struct Envelope: Decodable, Sendable { var task: NovelRemoteTask }
        guard !id.contains("/"), !id.contains("..") else { throw NovelAPIError.message("下载任务标识无效") }
        return try await decoded(Envelope.self, request(connection: connection, path: "api/download-tasks/\(id)" )).task
    }

    func exportFile(path: String, taskID: UUID, connection: NASConnection) async throws -> URL {
        let request = try request(connection: connection, path: "api/download-file", query: [.init(name: "path", value: path)])
        let (temporary, response) = try await session.download(for: request)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try Task.checkCancellation()
        try validate(data: Data(), response: response)
        let name = URL(fileURLWithPath: path).lastPathComponent
        guard !name.isEmpty else { throw NovelAPIError.message("导出文件名称无效") }
        let folder = LibraryCache().rootURL.appending(path: "Exports/\(taskID.uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appending(path: name)
        if FileManager.default.fileExists(atPath: destination.path) { try FileManager.default.removeItem(at: destination) }
        try FileManager.default.moveItem(at: temporary, to: destination)
        return destination
    }
}
