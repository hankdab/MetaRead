import Foundation

extension AppStore {
    var novelConnections: [NASConnection] { nasConnections.filter { $0.kind == .goNovel && $0.isEnabled } }
    var novelConnection: NASConnection? {
        novelConnections.first { $0.id == novelSelectedConnectionID } ?? novelConnections.first
    }

    func connection(for identity: NovelIdentity) throws -> NASConnection {
        guard let connection = nasConnections.first(where: { $0.id == identity.connectionID && $0.kind == .goNovel && $0.isEnabled }),
              try GoNovelClient.normalizedURL(connection.baseURL) == identity.serverURL else {
            throw NovelAPIError.message("这本书的原服务器已移除、停用或地址已改变；本机缓存仍可阅读。")
        }
        return connection
    }

    func selectNovelConnection(_ id: UUID?) {
        cancelNovelSearch()
        novelSelectedConnectionID = id
        UserDefaults.standard.set(id?.uuidString, forKey: "YuanYue.currentNovelConnection")
        novelSelectedSite = ""
        novelSites = []
        novelResults = []
        novelHasNextPage = false
        hasNovelSearched = false
        novelSearchError = nil
    }

    func refreshNovelSites() async {
        guard let connection = novelConnection else { return }
        do {
            let meta = try await novelClient.connect(connection)
            guard novelConnection?.id == connection.id, novelConnection?.baseURL == connection.baseURL else { return }
            novelSites = meta.allSources.filter(\.capabilities.search)
            novelSearchError = nil
        } catch {
            guard !Task.isCancelled, novelConnection?.id == connection.id, novelConnection?.baseURL == connection.baseURL else { return }
            novelSearchError = error.localizedDescription
        }
    }

    func startNovelSearch(keyword: String, nextPage: Bool = false) {
        let keyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keyword.isEmpty, let connection = novelConnection else { return }
        if nextPage && (isNovelSearching || !novelHasNextPage) { return }
        cancelNovelSearch()
        let requestID = UUID()
        novelSearchID = requestID
        let page = nextPage ? novelSearchPage + 1 : 1
        let site = novelSelectedSite.isEmpty ? nil : novelSelectedSite
        if !nextPage { novelResults = []; novelSearchPage = 0; novelHasNextPage = false }
        novelSearchKeyword = keyword
        novelSearchError = nil
        novelSearchWarnings = []
        isNovelSearching = true
        hasNovelSearched = true
        novelSearchTask = Task { [weak self] in
            guard let self else { return }
            defer { if self.novelSearchID == requestID { self.isNovelSearching = false } }
            do {
                let response = try await self.novelClient.search(keyword, connection: connection, site: site, page: page)
                guard !Task.isCancelled, self.novelSearchID == requestID,
                      self.novelConnection?.id == connection.id, self.novelConnection?.baseURL == connection.baseURL else { return }
                guard response.page == page else { throw NovelAPIError.message("搜索分页响应不一致，请重试。") }
                var seen = Set(self.novelResults.map(\.id))
                self.novelResults.append(contentsOf: (response.results ?? []).filter { seen.insert($0.id).inserted })
                self.novelSearchPage = page
                self.novelHasNextPage = response.hasNext
                self.novelSearchWarnings = (response.warnings ?? []).map { "\($0.site)：\($0.error)" }
            } catch {
                guard !Task.isCancelled, self.novelSearchID == requestID else { return }
                self.novelSearchError = error.localizedDescription
            }
        }
    }

    func cancelNovelSearch() {
        novelSearchTask?.cancel()
        novelSearchTask = nil
        novelSearchID = UUID()
        isNovelSearching = false
    }

    func novelBook(for variant: NovelVariant) async throws -> Book {
        guard let connection = novelConnection else { throw NovelAPIError.message("请先连接 go-novel-dl 服务。") }
        let identity = NovelIdentity(connectionID: connection.id, serverURL: try GoNovelClient.normalizedURL(connection.baseURL), site: variant.site, bookID: variant.bookId)
        if let book = books.first(where: { $0.novelIdentity == identity }) { return book }
        if let pending = novelBookRequests[identity] { return try await pending.value }
        novelOpeningIDs.insert(variant.id)
        let client = novelClient
        let request = Task<Book, Error> { @MainActor [weak self] in
            let remote = try await client.book(identity: identity, connection: connection)
            try Task.checkCancellation()
            guard let self else { throw CancellationError() }
            _ = try self.connection(for: identity)
            if let existing = self.books.first(where: { $0.novelIdentity == identity }) { return existing }
            guard !(remote.chapters ?? []).isEmpty else { throw NovelAPIError.message("来源没有返回可阅读目录。") }
            let book = Book(title: remote.title, author: remote.author, summary: remote.description ?? "",
                            coverSymbol: "book.closed", coverImageURL: Self.coverURL(remote.coverUrl ?? variant.coverUrl, base: connection.baseURL),
                            format: .web, sourceName: self.novelSites.first(where: { $0.key == variant.site })?.displayName ?? variant.site,
                            localURL: nil, remoteBookURL: remote.sourceUrl.flatMap(URL.init(string:)), novelIdentity: identity,
                            status: .unread, progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
                            chapters: (remote.chapters ?? []).enumerated().map { index, chapter in
                                Chapter(index: index, remoteID: chapter.id, isLocked: chapter.locked, title: chapter.title,
                                        url: chapter.url.flatMap(URL.init(string:)), localText: "", isDownloaded: false)
                            }, addedAt: .now, updatedAt: .now)
            self.books.insert(book, at: 0)
            self.save()
            return book
        }
        novelBookRequests[identity] = request
        defer { novelBookRequests[identity] = nil; novelOpeningIDs.remove(variant.id) }
        return try await request.value
    }

    static func coverURL(_ raw: String?, base: URL) -> URL? {
        guard let raw, !raw.isEmpty, let url = URL(string: raw, relativeTo: base)?.absoluteURL,
              ["http", "https"].contains(url.scheme ?? "") else { return nil }
        return url
    }

    func refreshNovelBook(_ book: Book) async throws {
        guard let identity = book.novelIdentity else { return }
        let connection = try connection(for: identity)
        let remote = try await novelClient.book(identity: identity, connection: connection)
        guard let index = books.firstIndex(where: { $0.id == book.id && $0.novelIdentity == identity }) else { return }
        let current = books[index]
        let byID = Dictionary(uniqueKeysWithValues: current.chapters.compactMap { chapter in chapter.remoteID.map { ($0, chapter) } })
        let readingID = current.chapters.indices.contains(current.progress.chapterIndex) ? current.chapters[current.progress.chapterIndex].remoteID : nil
        books[index].chapters = (remote.chapters ?? []).enumerated().map { offset, remote in
            var chapter = byID[remote.id] ?? Chapter(index: offset, remoteID: remote.id, title: remote.title, url: nil, localText: "", isDownloaded: false)
            chapter.index = offset
            chapter.title = remote.title
            chapter.url = remote.url.flatMap(URL.init(string:))
            chapter.isLocked = remote.locked
            return chapter
        }
        books[index].progress.chapterIndex = books[index].chapters.firstIndex(where: { $0.remoteID == readingID }) ?? 0
        save()
    }

    func invalidateNovelChapterRequests(bookID: UUID) {
        novelCacheVersions[bookID] = UUID()
        for key in Array(novelChapterRequests.keys) where key.hasPrefix(bookID.uuidString + "/") {
            novelChapterRequests.removeValue(forKey: key)?.task.cancel()
        }
    }

    func loadNovelChapter(bookID: UUID, chapterIndex: Int, persistImmediately: Bool = true) async throws {
        try hydrateIfNeeded(bookID)
        guard let book = books.first(where: { $0.id == bookID }), let identity = book.novelIdentity,
              book.chapters.indices.contains(chapterIndex) else { throw NovelAPIError.message("未找到章节") }
        let chapter = book.chapters[chapterIndex]
        if chapter.isDownloaded && !chapter.localText.isEmpty { return }
        let connection = try connection(for: identity)
        let key = "\(bookID.uuidString)/\(chapter.id.uuidString)"
        let version = novelCacheVersions[bookID]
        let pending: (id: UUID, task: Task<String, Error>)
        if let existing = novelChapterRequests[key] { pending = existing }
        else {
            let client = novelClient
            pending = (UUID(), Task { try await client.chapter(identity: identity, chapter: chapter, connection: connection) })
            novelChapterRequests[key] = pending
        }
        defer { if novelChapterRequests[key]?.id == pending.id { novelChapterRequests[key] = nil } }
        let text = try await pending.task.value
        try Task.checkCancellation()
        guard novelCacheVersions[bookID] == version else { throw CancellationError() }
        _ = try self.connection(for: identity)
        guard let index = books.firstIndex(where: { $0.id == bookID && $0.novelIdentity == identity }),
              let offset = books[index].chapters.firstIndex(where: { $0.remoteID == chapter.remoteID }) else { throw CancellationError() }
        books[index].chapters[offset].localText = text
        books[index].chapters[offset].isDownloaded = true
        saveChapter(books[index], at: offset)
        if persistImmediately { try await flushSave() }
    }

    func queueNovelDownload(book: Book, target: NovelDownloadTarget, followingLimit: Int? = nil, followingOnly: Bool = false) {
        guard let book = books.first(where: { $0.id == book.id }), let identity = book.novelIdentity else { return }
        guard !downloads.contains(where: { $0.bookID == book.id && $0.novelRequest?.target == target && [.queued, .running, .paused].contains($0.state) }) else {
            activityMessage = "已有相同下载任务，请在下载页查看。"
            return
        }
        let candidates = followingOnly ? Array(book.chapters.dropFirst(book.progress.chapterIndex + 1)) : book.chapters
        let selected = followingLimit.map { Array(candidates.prefix($0)) } ?? candidates
        let ids = selected.compactMap(\.remoteID)
        guard target != .device || !ids.isEmpty else { activityMessage = "没有待下载的章节"; return }
        var task = DownloadTaskItem(bookID: book.id, title: book.title, sourceName: book.sourceName, progress: 0,
                                    state: .queued, message: target.title, createdAt: .now)
        task.novelRequest = NovelDownloadRequest(identity: identity, target: target, chapterIDs: ids)
        downloads.insert(task, at: 0)
        activityMessage = "已加入下载：\(book.title) · \(target.title)"
        saveMetadata()
        startNovelDownloads()
    }

    func startNovelDownloads(includePaused: Bool = false) {
        if includePaused {
            for i in downloads.indices where downloads[i].novelRequest?.target == .device && downloads[i].state == .paused { downloads[i].state = .queued }
        }
        let slots = max(0, 2 - novelWorkers.count)
        let pending = downloads.filter { $0.novelRequest != nil && $0.state == .queued && novelWorkers[$0.id] == nil }.prefix(slots)
        for item in pending {
            guard let index = downloads.firstIndex(where: { $0.id == item.id }) else { continue }
            downloads[index].state = .running
            novelWorkers[item.id] = Task { @MainActor [weak self] in
                guard let self else { return }
                defer { self.novelWorkers[item.id] = nil; self.startNovelDownloads() }
                do { try await self.runNovelDownload(item.id) }
                catch {
                    guard !Task.isCancelled, let index = self.downloads.firstIndex(where: { $0.id == item.id }) else { return }
                    self.downloads[index].state = .failed
                    self.downloads[index].message = error.localizedDescription
                    self.saveMetadata()
                }
            }
        }
    }

    func pauseNovelDownload(_ task: DownloadTaskItem) {
        guard task.novelRequest?.target == .device, let index = downloads.firstIndex(where: { $0.id == task.id }) else { return }
        downloads[index].state = .paused
        downloads[index].message = "本机下载已暂停"
        novelWorkers[task.id]?.cancel()
        saveMetadata()
    }

    func resumeNovelDownload(_ task: DownloadTaskItem) {
        guard let index = downloads.firstIndex(where: { $0.id == task.id }) else { return }
        downloads[index].state = .queued
        downloads[index].message = "等待继续"
        saveMetadata()
        startNovelDownloads()
    }

    private func updateNovelTask(_ id: UUID, state: DownloadState = .running, progress: Double, message: String) {
        guard let i = downloads.firstIndex(where: { $0.id == id }) else { return }
        downloads[i].state = state
        downloads[i].progress = progress
        downloads[i].message = message
        saveMetadata()
    }

    private func runNovelDownload(_ id: UUID) async throws {
        guard let task = downloads.first(where: { $0.id == id }), var request = task.novelRequest else { return }
        let connection = try connection(for: request.identity)
        try await flushSave()
        if request.target == .device {
            var done = 0
            var failures = 0
            var locked = 0
            var lastError = ""
            for chapterID in request.chapterIDs {
                try Task.checkCancellation()
                guard let book = books.first(where: { $0.id == task.bookID }),
                      let offset = book.chapters.firstIndex(where: { $0.remoteID == chapterID }) else {
                    failures += 1
                    continue
                }
                if book.chapters[offset].isLocked == true { locked += 1; continue }
                do { try await loadNovelChapter(bookID: book.id, chapterIndex: offset, persistImmediately: false); done += 1 }
                catch { try Task.checkCancellation(); failures += 1; lastError = error.localizedDescription }
                updateNovelTask(id, progress: Double(done) / Double(max(request.chapterIDs.count, 1)), message: "本机 \(done)/\(request.chapterIDs.count) 章 · \(book.chapters[offset].title)")
                if done > 0 && done.isMultiple(of: 10) { try await flushSave() }
                if failures >= 5 { break }
            }
            try Task.checkCancellation()
            try await flushSave()
            let complete = done == request.chapterIDs.count
            updateNovelTask(id, state: complete ? .finished : .failed,
                            progress: Double(done) / Double(max(request.chapterIDs.count, 1)),
                            message: complete ? "本机已缓存 \(done) 章" : "已缓存 \(done)/\(request.chapterIDs.count) 章，锁定 \(locked) 章。\(lastError)")
            try await flushSave()
            return
        }

        var remote: NovelRemoteTask
        if let serverID = request.serverTaskID { remote = try await novelClient.downloadTask(serverID, connection: connection) }
        else {
            remote = try await novelClient.createDownload(identity: request.identity, title: task.title, target: request.target, connection: connection)
            request.serverTaskID = remote.id
            guard let index = downloads.firstIndex(where: { $0.id == id }) else { return }
            downloads[index].novelRequest = request
            try await flushSave()
        }
        while true {
            try Task.checkCancellation()
            guard remote.site == request.identity.site, remote.bookId == request.identity.bookID else { throw NovelAPIError.message("下载任务的书籍标识不一致") }
            if remote.status == "failed" {
                if let index = downloads.firstIndex(where: { $0.id == id }) { downloads[index].novelRequest?.serverTaskID = nil }
                throw NovelAPIError.message(remote.error ?? "服务器下载失败")
            }
            if remote.status == "completed" { break }
            guard ["queued", "running"].contains(remote.status) else { throw NovelAPIError.message("未知任务状态：\(remote.status)") }
            updateNovelTask(id, progress: min(remote.progress, 0.99), message: "服务器 \(remote.completedChapters)/\(remote.totalChapters) 章")
            try await Task.sleep(for: .seconds(2))
            remote = try await novelClient.downloadTask(remote.id, connection: connection)
        }
        // The server marks task counters complete even for partial exports. Check the stored text.
        let cached = try await novelClient.book(identity: request.identity, connection: connection, local: true)
        let cachedIDs = Set((cached.chapters ?? []).filter {
            $0.locked != true && !($0.content ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }.map(\.id))
        let expectedIDs = Set(request.chapterIDs)
        let verifiedCount = cachedIDs.intersection(expectedIDs).count
        let complete = !expectedIDs.isEmpty && expectedIDs.isSubset(of: cachedIDs)
        let verifiedProgress = Double(verifiedCount) / Double(max(expectedIDs.count, 1))
        if request.target == .server {
            updateNovelTask(id, state: complete ? .finished : .failed, progress: verifiedProgress,
                            message: complete ? "服务器已缓存；本机未下载" : "服务器任务结束，但章节不完整（\(verifiedCount)/\(expectedIDs.count)）")
            if !complete, let index = downloads.firstIndex(where: { $0.id == id }) { downloads[index].novelRequest?.serverTaskID = nil; saveMetadata() }
            return
        }
        guard let path = remote.exported?.first(where: { $0.lowercased().hasSuffix(".\(request.target.rawValue)") }) else {
            throw NovelAPIError.message("服务器没有返回导出文件路径")
        }
        let url = try await novelClient.exportFile(path: path, taskID: id, connection: connection)
        guard let index = downloads.firstIndex(where: { $0.id == id }) else { return }
        downloads[index].localURL = url
        downloads[index].novelRequest?.exportedPaths = remote.exported
        updateNovelTask(id, state: complete ? .finished : .failed, progress: verifiedProgress,
                        message: complete ? "文件已保存到本机" : "已保存部分文件，章节完整性未通过校验")
        if !complete { downloads[index].novelRequest?.serverTaskID = nil }
        try await flushSave()
    }
}
