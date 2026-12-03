import Foundation
import SwiftUI

private struct ReaderServerEnvelope<T: Decodable>: Decodable {
    var isSuccess: Bool
    var errorMsg: String?   // optional — server may omit it on success
    var data: T?            // optional — server sends null when isSuccess=false
}

private struct ReaderServerStatusEnvelope: Decodable {
    var isSuccess: Bool
    var errorMsg: String?
}

struct ReaderServerShelfBook: Decodable {
    var bookUrl: String
    var tocUrl: String?
    var originName: String?
    var name: String
    var author: String?
    var coverUrl: String?
    var intro: String?
    var durChapterTitle: String?
    var durChapterIndex: Int?
}

struct ReaderServerChapter: Decodable {
    var url: String?
    var title: String
    var index: Int?
}

struct ReaderServerRoute {
    var book: ReaderServerShelfBook
    var chapters: [ReaderServerChapter]
}

private enum ReaderServerReadError: LocalizedError {
    case emptyDirectory
    case chapterNotMatched
    case emptyContent

    var errorDescription: String? {
        switch self {
        case .emptyDirectory:
            "服务器已连接，但这本书的书源目录已失效。请在阅读服务器中为这本书换源，再重新读取；本地缓存不会删除。"
        case .chapterNotMatched:
            "服务器上的书源已变化，但无法唯一匹配当前章节。为避免读错章节，已停止读取；请从服务器书架确认目录。"
        case .emptyContent:
            "服务器返回了空正文，未将此章标记为已缓存。请稍后重试或在服务器中检查书源。"
        }
    }
}

enum ReaderServerChapterMatching {
    static func titleKey(_ title: String) -> String {
        // Ignore source-specific reward notes, but retain meaningful parts such as (上)/(下).
        let withoutNote = title.replacingOccurrences(
            of: #"[（(][^（(]*(?:盟主|加更|月票|求订阅|求票).*$"#,
            with: "", options: .regularExpression
        )
        return withoutNote.unicodeScalars.filter {
            !CharacterSet.whitespacesAndNewlines.contains($0) && !CharacterSet.punctuationCharacters.contains($0)
        }.map(String.init).joined()
    }
}

extension AppStore {
    func canLoadReaderServerContent(for book: Book) -> Bool {
        book.novelIdentity != nil || isReaderServerBackedBook(book)
    }

    @discardableResult
    func loadChapterContentIfNeeded(bookID: UUID, chapterIndex: Int) async -> Bool {
        if let book = books.first(where: { $0.id == bookID }), book.chapters.indices.contains(chapterIndex),
           let pending = prefetchTasks[book.chapters[chapterIndex].id], await pending.value { return true }
        return await readChapter(bookID: bookID, chapterIndex: chapterIndex, silent: false)
    }

    func readChapter(bookID: UUID, chapterIndex: Int, silent: Bool) async -> Bool {
        do { try hydrateIfNeeded(bookID) } catch { activityMessage = error.localizedDescription; return false }
        func report(_ message: String) { if !silent { activityMessage = message } }
        if books.first(where: { $0.id == bookID })?.novelIdentity != nil {
            do { try await loadNovelChapter(bookID: bookID, chapterIndex: chapterIndex, persistImmediately: !silent); return true }
            catch { report(error.localizedDescription); return false }
        }
        guard let bookIndex = books.firstIndex(where: { $0.id == bookID }),
              books[bookIndex].chapters.indices.contains(chapterIndex) else {
            report("未找到要阅读的章节")
            return false
        }
        let chapter = books[bookIndex].chapters[chapterIndex]
        guard chapter.localText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return true
        }
        guard isReaderServerBackedBook(books[bookIndex]) else {
            return false
        }
        guard let remoteBookURLString = books[bookIndex].remoteBookURLString ?? books[bookIndex].remoteBookURL?.absoluteString,
              let connection = readerServerConnection else {
            report("Reader 服务不可用，无法在线读取正文")
            return false
        }

        let requestedBook = books[bookIndex]
        report("正在从 Reader 服务读取：\(chapter.title)")
        do {
            let content = try await readerServerContent(for: requestedBook, chapter: chapter, connection: connection)
            try Task.checkCancellation()
            guard let latestBook = books.first(where: { $0.id == bookID }),
                  latestBook.chapters.indices.contains(chapterIndex),
                  latestBook.chapters[chapterIndex].id == chapter.id,
                  (latestBook.remoteBookURLString ?? latestBook.remoteBookURL?.absoluteString) == remoteBookURLString else {
                return false
            }
            storeReaderServerContent(content, bookID: bookID, chapterIndex: chapterIndex)
            if !silent { try await flushSave() }
            report("已读取并缓存：\(chapter.title)")
            return true
        } catch let error as ReaderServerReadError {
            report(error.localizedDescription)
            return false
        } catch let appErr as AppServiceError {
            // Server returned isSuccess:false with an errorMsg
            report(appErr.localizedDescription)
            return false
        } catch {
            let nsErr = error as NSError
            let isNetworkError = nsErr.domain == NSURLErrorDomain
            if isNetworkError {
                switch nsErr.code {
                case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost:
                    report("当前无网络连接")
                case NSURLErrorTimedOut:
                    report("连接超时，服务器可能不在线")
                case NSURLErrorCannotConnectToHost, NSURLErrorCannotFindHost:
                    report("无法连接到阅读服务器，请检查地址和端口")
                default:
                    report("网络错误：\(nsErr.localizedDescription)")
                }
            } else if let decodingErr = error as? DecodingError {
                // JSON format mismatch
                report("服务器返回了无法识别的格式，请确认 Reader 版本兼容")
                _ = decodingErr
            } else {
                report("读取失败：\(nsErr.localizedDescription)")
            }
            return false
        }
    }

    func isReaderServerBackedBook(_ book: Book) -> Bool {
        if book.novelIdentity != nil { return false }
        if book.isReaderServerBacked == true { return true }
        guard book.format == .web, book.remoteBookURL != nil else { return false }
        return !sources.contains { $0.name == book.sourceName }
    }

    func syncLocalReadingStateWithReaderServerIfNeeded() async {
        guard !pendingReaderSyncBookIDs.isEmpty else { return }
        await syncLocalReadingStateWithReaderServer()
    }

    func syncLocalReadingStateWithReaderServer() async {
        guard let connection = readerServerConnection else {
            isReaderServerReachable = false
            activityMessage = "还没有配置阅读服务器"
            return
        }

        let pendingIDs = pendingReaderSyncBookIDs
        guard !pendingIDs.isEmpty else {
            let reachable = await checkReaderServerReachability(connection)
            isReaderServerReachable = reachable
            activityMessage = reachable ? "阅读服务器在线，没有待同步进度" : "阅读服务器暂时不在线"
            return
        }

        isReaderServerSyncing = true
        defer { isReaderServerSyncing = false }

        let reachable = await checkReaderServerReachability(connection)
        isReaderServerReachable = reachable
        guard reachable else {
            activityMessage = "阅读服务器不在线，已保留 \(pendingIDs.count) 本待同步"
            return
        }

        var completedIDs = Set<UUID>()
        var pushedCount = 0
        var localOnlyCount = 0

        for bookID in pendingIDs {
            guard let book = books.first(where: { $0.id == bookID }) else {
                completedIDs.insert(bookID)
                continue
            }

            guard isReaderServerBackedBook(book) else {
                localOnlyCount += 1
                completedIDs.insert(bookID)
                continue
            }

            do {
                try await pushProgress(book, toReaderServer: connection)
                pushedCount += 1
                completedIDs.insert(bookID)
            } catch {
                activityMessage = "部分进度暂未同步：\(error.localizedDescription)"
            }
        }

        pendingReaderSyncBookIDs.subtract(completedIDs)
        if !completedIDs.isEmpty {
            lastReaderServerSyncAt = .now
        }
        persistReaderSyncState()

        if pendingReaderSyncBookIDs.isEmpty {
            if pushedCount > 0 {
                activityMessage = "已同步 \(pushedCount) 本阅读进度到 Reader 服务"
            } else if localOnlyCount > 0 {
                activityMessage = "本机书架进度已保留，纯本地书无需上传"
            } else {
                activityMessage = "阅读状态已同步"
            }
        } else {
            activityMessage = "已同步 \(pushedCount) 本，仍有 \(pendingReaderSyncBookIDs.count) 本待同步"
        }
    }

    func syncReaderServerShelfToLocal() async {
        guard let connection = readerServerConnection else {
            isReaderServerReachable = false
            activityMessage = "还没有配置阅读服务器"
            return
        }

        isReaderServerSyncing = true
        defer { isReaderServerSyncing = false }

        do {
            let shelf: ReaderServerEnvelope<[ReaderServerShelfBook]> = try await readerServerGET("reader3/getShelfBookWithCacheInfo", connection: connection)
            guard shelf.isSuccess, let shelfBooks = shelf.data else {
                activityMessage = shelf.errorMsg?.isEmpty == false ? shelf.errorMsg! : "Reader 书架同步失败"
                return
            }

            var importedCount = 0
            var updatedCount = 0

            for shelfBook in shelfBooks {
                guard let remoteURL = URL(string: shelfBook.bookUrl) else { continue }
                let originalBookURLString = shelfBook.bookUrl
                let chapters = (try? await readerServerChapters(for: shelfBook, connection: connection)) ?? []
                let currentIndex = max(shelfBook.durChapterIndex ?? 0, 0)
                let currentContent = (try? await readerServerContent(bookURLString: originalBookURLString, index: currentIndex, connection: connection)) ?? ""
                let coverImageURL = await readerServerCoverURL(for: shelfBook, connection: connection)
                let book = makeLocalBook(from: shelfBook, chapters: chapters, currentContent: currentContent, coverImageURL: coverImageURL)

                if let index = books.firstIndex(where: { $0.remoteBookURL == remoteURL }) {
                    try hydrateIfNeeded(books[index].id)
                    books[index].summary = book.summary
                    books[index].sourceName = book.sourceName
                    books[index].remoteBookURL = remoteURL
                    books[index].remoteBookURLString = originalBookURLString
                    books[index].isReaderServerBacked = true
                    books[index].coverImageURL = book.coverImageURL ?? books[index].coverImageURL
                    books[index].progress = book.progress
                    books[index].updatedAt = .now
                    if !book.chapters.isEmpty {
                        books[index].chapters = mergeLocalChapters(existing: books[index].chapters, incoming: book.chapters)
                    }
                    updatedCount += 1
                } else {
                    books.insert(book, at: 0)
                    importedCount += 1
                }
            }

            lastReaderServerSyncAt = .now
            persistReaderSyncState()
            save()
            activityMessage = "已同步 Reader 书架：新增 \(importedCount) 本，更新 \(updatedCount) 本"
        } catch {
            activityMessage = "Reader 书架同步失败：\(error.localizedDescription)"
        }
    }

    var readerServerConnection: NASConnection? {
        nasConnections.first { $0.kind == .readerServer && $0.isEnabled }
    }

    func markBookNeedsReaderSync(_ bookID: UUID) {
        pendingReaderSyncBookIDs.insert(bookID)
        persistReaderSyncState()
    }

    func loadReaderSyncState() {
        let defaults = UserDefaults.standard
        let rawIDs = defaults.array(forKey: pendingReaderSyncKey) as? [String] ?? []
        pendingReaderSyncBookIDs = Set(rawIDs.compactMap(UUID.init(uuidString:)))
        lastReaderServerSyncAt = defaults.object(forKey: lastReaderSyncKey) as? Date
    }

    func persistReaderSyncState() {
        let defaults = UserDefaults.standard
        defaults.set(pendingReaderSyncBookIDs.map(\.uuidString), forKey: pendingReaderSyncKey)
        if let lastReaderServerSyncAt {
            defaults.set(lastReaderServerSyncAt, forKey: lastReaderSyncKey)
        } else {
            defaults.removeObject(forKey: lastReaderSyncKey)
        }
    }

    private func checkReaderServerReachability(_ connection: NASConnection) async -> Bool {
        var request = URLRequest(url: connection.baseURL, timeoutInterval: 3.5)
        request.httpMethod = "GET"
        request.setValue("Mozilla/5.0 YuanYue", forHTTPHeaderField: "User-Agent")
        if let auth = readerServerAuthHeader(for: connection) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        do {
            let (_, response) = try await readerSession.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200..<500).contains(http.statusCode)
        } catch {
            return false
        }
    }

    private func pushProgress(_ book: Book, toReaderServer connection: NASConnection) async throws {
        guard let url = URL(string: "reader3/saveBookProgress", relativeTo: connection.baseURL)?.absoluteURL,
              book.chapters.indices.contains(book.progress.chapterIndex) else {
            throw AppServiceError.invalidResponse
        }

        // A server-side source change also changes the chapter indices used for progress.
        let route = try await resolveReaderServerRoute(for: book, connection: connection)
        let serverIndex = try matchedReaderServerIndex(for: book.chapters[book.progress.chapterIndex], route: route)

        var request = URLRequest(url: url, timeoutInterval: 5)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Mozilla/5.0 YuanYue", forHTTPHeaderField: "User-Agent")
        if let auth = readerServerAuthHeader(for: connection) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "url": route.book.bookUrl,
            "index": serverIndex
        ])

        let (data, response) = try await readerSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AppServiceError.invalidResponse
        }
        if let envelope = try? JSONDecoder.appDecoder.decode(ReaderServerStatusEnvelope.self, from: data),
           !envelope.isSuccess {
            throw AppServiceError.invalidResponse
        }
    }

    private func readerServerAuthHeader(for connection: NASConnection) -> String? {
        guard !connection.username.isEmpty else { return nil }
        let cred = "\(connection.username):\(connection.password)"
        guard let data = cred.data(using: .utf8) else { return nil }
        return "Basic \(data.base64EncodedString())"
    }

    private func readerServerGET<T: Decodable>(_ path: String, connection: NASConnection) async throws -> T {
        guard let url = URL(string: path, relativeTo: connection.baseURL)?.absoluteURL else {
            throw AppServiceError.invalidResponse
        }
        var request = URLRequest(url: url, timeoutInterval: 8)
        request.httpMethod = "GET"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Mozilla/5.0 YuanYue", forHTTPHeaderField: "User-Agent")
        if let auth = readerServerAuthHeader(for: connection) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        let (data, response) = try await readerSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AppServiceError.invalidResponse
        }
        return try JSONDecoder.appDecoder.decode(T.self, from: data)
    }

    private func readerServerPOST<T: Decodable>(_ path: String, body: [String: Any], connection: NASConnection) async throws -> T {
        guard let url = URL(string: path, relativeTo: connection.baseURL)?.absoluteURL else {
            throw AppServiceError.invalidResponse
        }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Mozilla/5.0 YuanYue", forHTTPHeaderField: "User-Agent")
        if let auth = readerServerAuthHeader(for: connection) {
            request.setValue(auth, forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await readerSession.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw AppServiceError.invalidResponse
        }
        return try JSONDecoder.appDecoder.decode(T.self, from: data)
    }

    private func readerServerChapters(for book: ReaderServerShelfBook, connection: NASConnection, refresh: Bool = false) async throws -> [ReaderServerChapter] {
        let response: ReaderServerEnvelope<[ReaderServerChapter]> = try await readerServerPOST(
            "reader3/getChapterList",
            body: ["url": book.bookUrl, "refresh": refresh ? 1 : 0],
            connection: connection
        )
        guard response.isSuccess, let chapters = response.data else {
            if isEmptyReaderDirectoryError(response.errorMsg) { throw ReaderServerReadError.emptyDirectory }
            throw AppServiceError.serverError(response.errorMsg ?? "获取章节列表失败")
        }
        guard !chapters.isEmpty else { throw ReaderServerReadError.emptyDirectory }
        return chapters.sorted { ($0.index ?? 0) < ($1.index ?? 0) }
    }

    private func isEmptyReaderDirectoryError(_ message: String?) -> Bool {
        message?.contains("TocEmpty") == true || message?.contains("目录为空") == true
    }

    private func readerServerRouteKey(for book: Book, connection: NASConnection) -> String {
        "\(connection.id)|\(connection.baseURL.absoluteString)|\(connection.username)|\(book.remoteBookURLString ?? book.remoteBookURL?.absoluteString ?? "")"
    }

    private func resolveReaderServerRoute(for book: Book, connection: NASConnection) async throws -> ReaderServerRoute {
        let key = readerServerRouteKey(for: book, connection: connection)
        if let pending = readerServerRouteRequests[key] { return try await pending.value }
        let task = Task { @MainActor in
            let shelf: ReaderServerEnvelope<[ReaderServerShelfBook]> = try await self.readerServerGET(
                "reader3/getShelfBookWithCacheInfo", connection: connection
            )
            guard shelf.isSuccess, let items = shelf.data else {
                throw AppServiceError.serverError(shelf.errorMsg ?? "无法核对服务器书架")
            }
            let originalURL = book.remoteBookURLString ?? book.remoteBookURL?.absoluteString
            let exact = items.filter { $0.bookUrl == originalURL }
            let sameBook = items.filter {
                $0.name.trimmingCharacters(in: .whitespacesAndNewlines) == book.title.trimmingCharacters(in: .whitespacesAndNewlines)
                    && $0.author?.trimmingCharacters(in: .whitespacesAndNewlines) == book.author.trimmingCharacters(in: .whitespacesAndNewlines)
                    && !book.author.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && book.author != "未知作者"
            }
            let candidates = exact.isEmpty ? sameBook : exact
            guard candidates.count == 1, let current = candidates.first else {
                throw candidates.isEmpty ? ReaderServerReadError.emptyDirectory : ReaderServerReadError.chapterNotMatched
            }
            let chapters: [ReaderServerChapter]
            do {
                chapters = try await self.readerServerChapters(for: current, connection: connection)
            } catch ReaderServerReadError.emptyDirectory {
                chapters = try await self.readerServerChapters(for: current, connection: connection, refresh: true)
            }
            return ReaderServerRoute(book: current, chapters: chapters)
        }
        readerServerRouteRequests[key] = task
        defer { readerServerRouteRequests[key] = nil }
        let route = try await task.value
        try Task.checkCancellation()
        readerServerRoutes[key] = route
        return route
    }

    private func matchedReaderServerIndex(for chapter: Chapter, route: ReaderServerRoute) throws -> Int {
        let urlMatches = route.chapters.enumerated().filter { item in
            guard let url = chapter.url, let remoteURL = item.element.url else { return false }
            return remoteURL == url.absoluteString
        }
        let titleKey = ReaderServerChapterMatching.titleKey(chapter.title)
        let matches = urlMatches.isEmpty ? route.chapters.enumerated().filter {
            !titleKey.isEmpty && ReaderServerChapterMatching.titleKey($0.element.title) == titleKey
        } : urlMatches
        guard matches.count == 1, let match = matches.first else { throw ReaderServerReadError.chapterNotMatched }
        let index = match.element.index ?? match.offset
        guard index >= 0 else { throw ReaderServerReadError.chapterNotMatched }
        return index
    }

    func readerServerContent(for book: Book, chapter: Chapter, connection: NASConnection) async throws -> String {
        guard let originalURL = book.remoteBookURLString ?? book.remoteBookURL?.absoluteString else {
            throw AppServiceError.invalidResponse
        }
        let key = readerServerRouteKey(for: book, connection: connection)
        if let route = readerServerRoutes[key] {
            do {
                return try await readMatchedReaderServerContent(book: book, chapter: chapter, route: route, connection: connection)
            } catch ReaderServerReadError.emptyDirectory {
                readerServerRoutes[key] = nil
            }
        } else {
            do {
                return try await readerServerContent(bookURLString: originalURL, index: readerServerIndex(for: chapter, fallback: chapter.index), connection: connection)
            } catch ReaderServerReadError.emptyDirectory {
                // The NAS may have changed this book's source since our last shelf sync.
            }
        }
        let route = try await resolveReaderServerRoute(for: book, connection: connection)
        return try await readMatchedReaderServerContent(book: book, chapter: chapter, route: route, connection: connection)
    }

    private func readMatchedReaderServerContent(book: Book, chapter: Chapter, route: ReaderServerRoute, connection: NASConnection) async throws -> String {
        let index = try matchedReaderServerIndex(for: chapter, route: route)
        let content = try await readerServerContent(bookURLString: route.book.bookUrl, index: index, connection: connection)
        try Task.checkCancellation()
        if route.book.bookUrl != (book.remoteBookURLString ?? book.remoteBookURL?.absoluteString) {
            readerServerRecoveryNotes[chapter.id] = "已按服务器当前书源“\(route.book.originName ?? "Reader")”匹配章节，本地缓存已保留。"
        }
        return content
    }

    /// Fetch chapter content from the reader server.
    /// - Parameter bookURLString: The **original, unmodified** bookUrl string from the server.
    ///   Using `URL.absoluteString` would percent-encode embedded JSON and break books
    ///   from sources like "阅读助手" (e.g. 剑来, 神秘复苏).
    func readerServerContent(bookURLString: String, index: Int, connection: NASConnection) async throws -> String {
        let response: ReaderServerEnvelope<String> = try await readerServerPOST(
            "reader3/getBookContent",
            body: ["url": bookURLString, "index": index],
            connection: connection
        )
        guard response.isSuccess, let text = response.data else {
            let errorMsg = response.errorMsg ?? "服务器未返回正文"
            if isEmptyReaderDirectoryError(errorMsg) { throw ReaderServerReadError.emptyDirectory }
            throw AppServiceError.serverError(errorMsg)
        }
        let content = normalizeReaderServerContent(text)
        guard !content.isEmpty else { throw ReaderServerReadError.emptyContent }
        return content
    }

    private func readerServerIndex(for chapter: Chapter, fallback: Int) -> Int {
        max(chapter.remoteIndex ?? fallback, 0)
    }

    private func normalizeReaderServerContent(_ content: String) -> String {
        content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func storeReaderServerContent(_ content: String, bookID: UUID, chapterIndex: Int) {
        guard let bookIndex = books.firstIndex(where: { $0.id == bookID }),
              books[bookIndex].chapters.indices.contains(chapterIndex) else {
            return
        }
        books[bookIndex].chapters[chapterIndex].localText = normalizeReaderServerContent(content)
        books[bookIndex].chapters[chapterIndex].isDownloaded = true
        saveChapter(books[bookIndex], at: chapterIndex)
        books[bookIndex].updatedAt = .now
        if selectedBook?.id == books[bookIndex].id {
            selectedBook = books[bookIndex]
        }
    }

    private func readerServerCoverURL(for book: ReaderServerShelfBook, connection: NASConnection) async -> URL? {
        guard let rawCover = book.coverUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawCover.isEmpty,
              let remoteURL = URL(string: rawCover, relativeTo: connection.baseURL)?.absoluteURL else {
            return nil
        }
        return await cacheRemoteCover(remoteURL, fallback: remoteURL)
    }

    private func cacheRemoteCover(_ remoteURL: URL, fallback: URL) async -> URL? {
        guard remoteURL.scheme == "http" || remoteURL.scheme == "https" else { return fallback }
        do {
            var request = URLRequest(url: remoteURL, timeoutInterval: 8)
            request.setValue("image/avif,image/webp,image/apng,image/svg+xml,image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
            request.setValue("Mozilla/5.0 YuanYue", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty else {
                return fallback
            }
            let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
                .appending(path: "NovelReaderApp/Covers", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let ext = remoteURL.pathExtension.isEmpty ? "jpg" : remoteURL.pathExtension
            let safeBase = remoteURL.absoluteString
                .replacingOccurrences(of: #"[^A-Za-z0-9_-]+"#, with: "-", options: .regularExpression)
                .prefix(80)
            let destination = directory.appending(path: "\(safeBase).\(ext)")
            try data.write(to: destination, options: [.atomic])
            return destination
        } catch {
            return fallback
        }
    }

    private func makeLocalBook(from shelfBook: ReaderServerShelfBook, chapters: [ReaderServerChapter], currentContent: String, coverImageURL: URL?) -> Book {
        let currentRemoteIndex = max(shelfBook.durChapterIndex ?? 0, 0)
        let chapterModels: [Chapter]
        if chapters.isEmpty {
            chapterModels = [
                Chapter(
                    index: 0,
                    title: shelfBook.durChapterTitle ?? "当前章节",
                    url: shelfBook.tocUrl.flatMap(URL.init(string:)),
                    localText: normalizeReaderServerContent(currentContent),
                    isDownloaded: !currentContent.isEmpty
                )
            ]
        } else {
            let currentLocalIndex = chapters.firstIndex { ($0.index ?? 0) == currentRemoteIndex } ?? min(currentRemoteIndex, max(chapters.count - 1, 0))
            chapterModels = chapters.enumerated().map { offset, chapter in
                Chapter(
                    index: offset,
                    remoteIndex: chapter.index,
                    title: chapter.title,
                    url: chapter.url.flatMap(URL.init(string:)),
                    localText: offset == currentLocalIndex ? normalizeReaderServerContent(currentContent) : "",
                    isDownloaded: offset == currentLocalIndex && !currentContent.isEmpty
                )
            }
        }

        let chapterCount = max(chapterModels.count - 1, 1)
        let safeIndex = chapterModels.firstIndex { ($0.remoteIndex ?? $0.index) == currentRemoteIndex } ?? min(currentRemoteIndex, max(chapterModels.count - 1, 0))
        let remoteURL = URL(string: shelfBook.bookUrl)
        return Book(
            title: shelfBook.name,
            author: shelfBook.author?.isEmpty == false ? shelfBook.author ?? "未知作者" : "未知作者",
            summary: shelfBook.intro ?? "",
            coverSymbol: "books.vertical.fill",
            coverImageURL: coverImageURL,
            format: .web,
            sourceName: shelfBook.originName ?? "Reader 服务",
            localURL: nil,
            remoteBookURL: remoteURL,
            remoteBookURLString: shelfBook.bookUrl,
            isReaderServerBacked: true,
            status: safeIndex > 0 ? .reading : .unread,
            progress: ReadingProgress(chapterIndex: safeIndex, scrollOffset: 0, percentage: Double(safeIndex) / Double(chapterCount)),
            chapters: chapterModels,
            addedAt: .now,
            updatedAt: .now
        )
    }

    private func mergeLocalChapters(existing: [Chapter], incoming: [Chapter]) -> [Chapter] {
        guard !existing.isEmpty else { return incoming }
        var merged = incoming
        for index in merged.indices {
            if merged[index].localText.isEmpty,
               let oldChapter = matchingExistingChapter(for: merged[index], in: existing),
               !oldChapter.localText.isEmpty {
                merged[index].localText = oldChapter.localText
                merged[index].isDownloaded = oldChapter.isDownloaded
            }
        }
        return merged
    }

    private func matchingExistingChapter(for incoming: Chapter, in existing: [Chapter]) -> Chapter? {
        if let remoteIndex = incoming.remoteIndex,
           let match = existing.first(where: { $0.remoteIndex == remoteIndex }) {
            return match
        }
        if let url = incoming.url,
           let match = existing.first(where: { $0.url == url }) {
            return match
        }
        if let match = existing.first(where: { $0.title == incoming.title }) {
            return match
        }
        guard incoming.remoteIndex == nil else { return nil }
        return existing.first { $0.remoteIndex == nil && $0.index == incoming.index }
    }
}
