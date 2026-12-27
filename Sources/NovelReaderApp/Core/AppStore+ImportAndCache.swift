import Foundation
import SwiftUI

enum NASBrowseState: Equatable {
    case idle
    case loading(UUID)
    case loaded
    case failed(String)
}

extension AppStore {
    func importPlainText(title: String, author: String, text: String, sourceName: String) {
        let parsed = PlainTextBookParser().parse(title: title, author: author, text: text)
        books.insert(parsed, at: 0)
        selectedBook = parsed
        save()
    }

    nonisolated func buildImportedBook(from url: URL, defaultAuthor: String, sourceName: String) throws -> Book {
        let title = url.deletingPathExtension().lastPathComponent
        switch BookFormat.localFileFormat(for: url) {
        case .txt:
            guard let text = TextDecoder().decode(try Data(contentsOf: url)) else { throw AppServiceError.invalidResponse }
            var book = PlainTextBookParser().parse(title: title, author: defaultAuthor, text: text)
            book.localURL = url
            book.sourceName = sourceName
            return book
        case .epub:
            let parser = EPUBBookParser()
            return (try? parser.parse(url: url, author: defaultAuthor, sourceName: sourceName))
                ?? parser.parsePlaceholder(title: title, author: defaultAuthor, sourceName: sourceName, localURL: url)
        case .pdf:
            return try PDFBookParser().parse(url: url, author: defaultAuthor, sourceName: sourceName)
        case .cbz:
            return try ComicBookParser().parse(url: url, author: defaultAuthor, sourceName: sourceName)
        case .web, nil:
            throw AppServiceError.unsupportedFileType(url.pathExtension)
        }
    }

    private nonisolated func parseImportCopy(_ copy: URL, author: String, sourceName: String) throws -> Book {
        do {
            return try buildImportedBook(from: copy, defaultAuthor: author, sourceName: sourceName)
        } catch {
            cache.discardFailedImport(copy)
            throw error
        }
    }

    private nonisolated func readLocalFile(_ url: URL) throws -> Book {
        try parseImportCopy(cache.copyLocalFile(url), author: "本地文件", sourceName: "本地")
    }

    /// The file provider must stay accessible until the copy and cover generation finish.
    func importSelectedFile(_ url: URL) async -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard BookFormat.localFileFormat(for: url) == .cbz else { return importLocalFile(url) }
        let result = await Task.detached(priority: .userInitiated) { try self.readLocalFile(url) }.result
        return finishImport(result)
    }

    @discardableResult
    func importLocalFile(_ url: URL) -> String? {
        finishImport(Result { try readLocalFile(url) })
    }

    private func finishImport(_ result: Result<Book, Error>) -> String? {
        switch result {
        case .success(let book):
            if isLibraryLoading {
                pendingFileImports.append(book)
                return nil
            }
            books.insert(book, at: 0)
            selectedBook = book
            activityMessage = "已导入 \(book.fileFormatTitle)：\(book.title)"
            save()
            Task { try? await flushScheduledSave() }
            return nil
        case .failure(let error):
            activityMessage = "导入失败：\(error.localizedDescription)"
            return error.localizedDescription
        }
    }

    func prefetchAdjacentChaptersIfNeeded(bookID: UUID, chapterIndex: Int) async {
        for index in [chapterIndex + 1, chapterIndex - 1] {
            guard !Task.isCancelled, let book = books.first(where: { $0.id == bookID }),
                  canLoadReaderServerContent(for: book) else { return }
            guard book.chapters.indices.contains(index) else { continue }
            let chapter = book.chapters[index]
            guard !chapter.hasReaderText, chapter.isLocked != true, prefetchTasks[chapter.id] == nil else { continue }
            let task = Task(priority: .utility) {
                await readChapter(bookID: bookID, chapterIndex: index, silent: true)
            }
            prefetchTasks[chapter.id] = task
            _ = await task.value
            prefetchTasks[chapter.id] = nil
        }
    }

    func downloadSearchResult(_ result: SearchResult) async {
        guard let source = sources.first(where: { $0.name == result.sourceName }) else {
            activityMessage = "未找到书源：\(result.sourceName)"
            return
        }

        let taskID = UUID()
        let pendingBookID = UUID()
        downloads.insert(
            DownloadTaskItem(
                id: taskID,
                bookID: pendingBookID,
                title: result.title,
                sourceName: result.sourceName,
                progress: 0.08,
                state: .running,
                message: "正在读取目录",
                createdAt: .now
            ),
            at: 0
        )
        save()

        let progressTask = animateDownloadProgress(id: taskID, upperBound: 0.72, message: "正在下载正文")
        defer { progressTask.cancel() }

        do {
            var book = try await sourceEngine.downloadBook(from: result, source: source)
            book.id = pendingBookID
            book.remoteBookURL = result.bookURL
            book.remoteBookURLString = result.bookURL.absoluteString
            markDownload(taskID, state: .running, progress: 0.78, message: "正在写入书架")
            books.insert(book, at: 0)
            markDownload(taskID, state: .finished, progress: 1, message: "已下载 \(book.chapters.count) 章")
            activityMessage = "已下载：\(book.title)"
            save()
        } catch {
            markDownload(taskID, state: .failed, progress: 0, message: error.localizedDescription)
            activityMessage = "下载失败：\(error.localizedDescription)"
        }
    }

    func downloadTask(for result: SearchResult) -> DownloadTaskItem? {
        downloads.first {
            $0.kind == .book
                && $0.title == result.title
                && $0.sourceName == result.sourceName
        }
    }

    func browseNAS(_ connection: NASConnection) async {
        await browseNAS(connection, path: connection.baseURL)
    }

    func browseNAS(_ connection: NASConnection, path: URL) async {
        await browseNAS(connection) {
            try await webDAVClient.listDirectory(connection: connection, path: path)
        }
    }

    func browseNAS(_ connection: NASConnection, listDirectory: @MainActor () async throws -> [NASItem]) async {
        let request = UUID()
        nasBrowseState = .loading(request)
        nasItems = []
        activityMessage = "正在连接 \(connection.name)"
        do {
            let items = try await listDirectory()
                .sorted { lhs, rhs in
                    if lhs.isDirectory != rhs.isDirectory {
                        return lhs.isDirectory && !rhs.isDirectory
                    }
                    return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                }
            try Task.checkCancellation()
            guard nasBrowseState == .loading(request) else { return }
            nasItems = items
            activityMessage = "\(connection.name) 返回 \(items.count) 个项目"
            nasBrowseState = .loaded
        } catch {
            guard nasBrowseState == .loading(request) else { return }
            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                nasBrowseState = .idle
                activityMessage = ""
                return
            }
            let message: String
            switch error {
            case AppServiceError.unauthorized:
                message = "登录失败，请检查用户名和密码。"
            case AppServiceError.forbidden:
                message = "没有权限读取此目录，请检查账号权限或修改目录。"
            case AppServiceError.invalidResponse:
                message = "服务没有返回有效的 WebDAV 目录，请检查地址是否指向文件目录。"
            case let error as URLError where error.code == .timedOut:
                message = "连接超时，请检查网络后重试。"
            case let error as URLError where [.serverCertificateUntrusted, .serverCertificateHasBadDate,
                                              .serverCertificateHasUnknownRoot, .secureConnectionFailed].contains(error.code):
                message = "无法建立安全连接，请检查服务证书和设备时间。"
            case is AppServiceError:
                message = error.localizedDescription
            default:
                message = "无法连接书库，请检查网络、服务地址和端口后重试。"
            }
            nasBrowseState = .failed(message)
            activityMessage = message
        }
    }

    func makeNASFolder(named name: String, in connection: NASConnection, parentURL: URL) async {
        do {
            try await webDAVClient.makeDirectory(connection: connection, parentURL: parentURL, name: name)
            activityMessage = "已新建文件夹：\(name)"
            await browseNAS(connection, path: parentURL)
        } catch {
            activityMessage = "新建文件夹失败：\(error.localizedDescription)"
        }
    }

    func deleteNASItem(_ item: NASItem, from connection: NASConnection, refreshPath: URL) async {
        do {
            try await webDAVClient.deleteItem(connection: connection, item: item)
            activityMessage = "已删除：\(item.name)"
            await browseNAS(connection, path: refreshPath)
        } catch {
            activityMessage = "删除失败：\(error.localizedDescription)"
        }
    }

    func importNASItem(_ item: NASItem, from connection: NASConnection) async {
        guard !item.isDirectory else { return }
        guard BookFormat.localFileFormat(for: item.url) != nil else {
            activityMessage = "请选择 TXT、EPUB、PDF、CBZ 或图片 ZIP 文件。"
            return
        }
        let taskID = UUID()
        downloads.insert(
            DownloadTaskItem(
                id: taskID,
                bookID: UUID(),
                title: item.name,
                sourceName: connection.name,
                progress: 0,
                state: .running,
                message: "正在缓存 NAS 文件",
                createdAt: .now
            ),
            at: 0
        )
        save()

        let progressTask = animateDownloadProgress(id: taskID, upperBound: 0.86, message: "正在缓存 NAS 文件")
        defer { progressTask.cancel() }

        do {
            let cachedURL = try await webDAVClient.downloadFile(connection: connection, item: item, cache: cache)
            let book = try await Task.detached(priority: .userInitiated) { [name = connection.name] in
                try self.parseImportCopy(cachedURL, author: "NAS", sourceName: name)
            }.value
            books.insert(book, at: 0)
            selectedBook = book
            if let index = downloads.firstIndex(where: { $0.id == taskID }) {
                downloads[index].bookID = book.id
            }
            activityMessage = "已导入 \(book.fileFormatTitle)：\(book.title)"
            markDownload(taskID, state: .finished, progress: 1, message: "已导入 \(book.fileFormatTitle)")
            save()
        } catch {
            activityMessage = "导入失败：\(error.localizedDescription)"
            markDownload(taskID, state: .failed, progress: 0, message: error.localizedDescription)
        }
    }

    func startQueuedDownloads() {
        startQueuedDownloadsIfNeeded(includePaused: true)
    }

    func pauseDownload(_ task: DownloadTaskItem) {
        if task.novelRequest != nil { pauseNovelDownload(task); return }
        guard let index = downloads.firstIndex(where: { $0.id == task.id }) else { return }
        downloads[index].state = .paused
        downloads[index].message = "已暂停"
        saveMetadata()
    }

    func resumeDownload(_ task: DownloadTaskItem) {
        if task.novelRequest != nil { resumeNovelDownload(task); return }
        guard let index = downloads.firstIndex(where: { $0.id == task.id }) else { return }
        downloads[index].state = .running
        downloads[index].progress = max(downloads[index].progress, 0.12)
        downloads[index].message = "后台任务已继续"
        scheduleDownloadWorker(for: task.id)
        saveMetadata()
    }

    func retryDownload(_ task: DownloadTaskItem) {
        if task.novelRequest != nil { resumeNovelDownload(task); return }
        guard let index = downloads.firstIndex(where: { $0.id == task.id }) else { return }
        downloads[index].state = .queued
        downloads[index].progress = 0
        downloads[index].message = "等待重试"
        startQueuedDownloadsIfNeeded()
        saveMetadata()
    }

    func clearFinishedDownloads() {
        downloads.removeAll { $0.state == .finished && $0.localURL == nil }
        saveMetadata()
    }

    func cacheFollowingChapters(for book: Book, limit: Int? = 50) {
        if book.novelIdentity != nil {
            queueNovelDownload(book: book, target: .device, followingLimit: limit, followingOnly: true)
            return
        }
        guard let currentBook = books.first(where: { $0.id == book.id }) else {
            activityMessage = "未找到书籍：\(book.title)"
            return
        }
        let useReaderServer = isReaderServerBackedBook(currentBook) && readerServerConnection != nil
        if isReaderServerBackedBook(currentBook) && !useReaderServer {
            activityMessage = "Reader 服务不可用，暂时无法缓存后续章节"
            return
        }
        let startIndex = min(currentBook.progress.chapterIndex + 1, currentBook.chapters.count)
        let chapters = currentBook.chapters
            .dropFirst(startIndex)
            .filter { chapter in
                !chapter.isDownloaded
                    && !hasActiveChapterDownload(bookID: currentBook.id, chapterIndex: chapter.index)
                    && (useReaderServer || chapter.url != nil)
            }
        // Cap the queue size to avoid creating thousands of tasks at once.
        // When a batch finishes, startQueuedDownloadsIfNeeded() will pick up more.
        let maxQueueSize = 30
        let effectiveLimit = limit.map { min($0, maxQueueSize) } ?? maxQueueSize
        let totalAvailable = chapters.count
        let selectedChapters = Array(chapters.prefix(effectiveLimit))
        guard !selectedChapters.isEmpty else {
            activityMessage = "后续章节已经缓存完成"
            return
        }
        let queued = selectedChapters.map { chapter in
            DownloadTaskItem(
                bookID: currentBook.id,
                title: "\(currentBook.title) · \(chapter.title)",
                sourceName: currentBook.sourceName,
                chapterIndex: chapter.index,
                kind: .chapter,
                remoteURL: useReaderServer ? nil : chapter.url,
                localURL: useReaderServer ? nil : chapter.url.map { cache.localURL(for: $0) },
                progress: 0,
                state: .queued,
                message: useReaderServer ? "等待缓存 Reader 章节" : "等待下载章节正文",
                createdAt: .now
            )
        }
        downloads.insert(contentsOf: queued, at: 0)
        let remaining = totalAvailable - selectedChapters.count
        if remaining > 0 {
            activityMessage = "已加入 \(queued.count) 章缓存任务（剩余 \(remaining) 章将自动继续）"
            // Store info for auto-continue when this batch completes
            pendingCacheContinuation = (bookID: currentBook.id, originalLimit: limit)
        } else {
            activityMessage = "已加入 \(queued.count) 个章节缓存任务"
        }
        saveMetadata()
        startQueuedDownloads()
    }

    func cacheAllReadingBooksForOffline() {
        let readingBooks = books.filter { $0.status == .reading && $0.format == .web }
        guard !readingBooks.isEmpty else {
            activityMessage = "暂无在读的网络小说需要缓存"
            return
        }
        var queued = 0
        for book in readingBooks {
            if book.novelIdentity != nil { queueNovelDownload(book: book, target: .device); continue }
            let useReaderServer = isReaderServerBackedBook(book) && readerServerConnection != nil
            if isReaderServerBackedBook(book) && !useReaderServer { continue }
            let pendingChapters = book.chapters.filter { chapter in
                !chapter.isDownloaded
                    && !hasActiveChapterDownload(bookID: book.id, chapterIndex: chapter.index)
                    && (useReaderServer || chapter.url != nil)
            }
            let newTasks = pendingChapters.map { chapter in
                DownloadTaskItem(
                    bookID: book.id,
                    title: "\(book.title) · \(chapter.title)",
                    sourceName: book.sourceName,
                    chapterIndex: chapter.index,
                    kind: .chapter,
                    remoteURL: useReaderServer ? nil : chapter.url,
                    localURL: useReaderServer ? nil : chapter.url.map { cache.localURL(for: $0) },
                    progress: 0,
                    state: .queued,
                    message: useReaderServer ? "等待缓存 Reader 章节" : "等待下载章节正文",
                    createdAt: .now
                )
            }
            downloads.append(contentsOf: newTasks)
            queued += newTasks.count
        }
        if queued > 0 {
            activityMessage = "已加入 \(queued) 章节到下载队列"
            saveMetadata()
            startQueuedDownloads()
        } else {
            activityMessage = "所有在读书籍章节均已缓存"
        }
    }

    func recoverBackgroundDownloads() async {
        let requests = downloads.compactMap { task -> DownloadRequest? in
            guard task.state == .running,
                  let remoteURL = task.remoteURL else {
                return nil
            }
            return DownloadRequest(id: task.id, remoteURL: remoteURL, destinationURL: task.localURL ?? cache.localURL(for: remoteURL))
        }
        guard !requests.isEmpty else {
            recoverLocalDownloadWorkers()
            return
        }
        let streams = Dictionary(uniqueKeysWithValues: requests.map { ($0.id, backgroundDownloadService.events(for: $0)) })
        let recoveredIDs = await backgroundDownloadService.recover(requests)
        let recoveredSet = Set(recoveredIDs)
        for request in requests where !recoveredSet.contains(request.id) {
            if let index = downloads.firstIndex(where: { $0.id == request.id }) {
                downloads[index].state = .queued
                downloads[index].progress = 0
                downloads[index].message = "等待重新开始"
            }
        }
        for id in recoveredIDs {
            if let index = downloads.firstIndex(where: { $0.id == id }) {
                downloads[index].message = "已恢复系统后台下载"
                downloads[index].progress = max(downloads[index].progress, 0.05)
            }
            if let stream = streams[id] {
                consumeDownloadEvents(for: id, stream: stream)
            }
        }
        recoverLocalDownloadWorkers()
        activityMessage = recoveredIDs.isEmpty ? "下载任务已准备恢复" : "已恢复 \(recoveredIDs.count) 个后台下载"
        saveMetadata()
    }

    private func recoverLocalDownloadWorkers() {
        for index in downloads.indices where downloads[index].novelRequest != nil && downloads[index].state == .running {
            downloads[index].state = .queued
        }
        var recoveredCount = 0
        for index in downloads.indices where downloads[index].novelRequest == nil && downloads[index].state == .running && downloads[index].remoteURL == nil {
            guard shouldUseReaderServerChapterWorker(for: downloads[index]) else {
                downloads[index].state = .queued
                downloads[index].progress = 0
                downloads[index].message = "等待重新开始"
                continue
            }
            scheduleDownloadWorker(for: downloads[index].id)
            recoveredCount += 1
        }
        startQueuedDownloadsIfNeeded()
        if recoveredCount > 0 {
            activityMessage = "已恢复 \(recoveredCount) 个章节缓存任务"
        }
    }

    private func scheduleDownloadWorker(for id: UUID) {
        guard downloadWorkers[id] == nil else { return }
        guard let task = downloads.first(where: { $0.id == id }) else { return }
        guard task.novelRequest == nil else { return }
        if let remoteURL = task.remoteURL {
            scheduleURLDownloadWorker(for: task, remoteURL: remoteURL)
            return
        }
        if shouldUseReaderServerChapterWorker(for: task) {
            scheduleReaderServerChapterWorker(for: task)
            return
        }
        downloadWorkers[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.downloadWorkers[id] = nil }
            guard let index = self.downloads.firstIndex(where: { $0.id == id }),
                  self.downloads[index].state == .running else {
                return
            }
            self.downloads[index].progress = 0
            self.downloads[index].state = .failed
            self.downloads[index].message = "任务缺少可用下载地址，请重新创建下载。"
            self.saveMetadata()
            self.startQueuedDownloadsIfNeeded()
        }
    }

    private func scheduleURLDownloadWorker(for task: DownloadTaskItem, remoteURL: URL) {
        let destination = task.localURL ?? cache.localURL(for: remoteURL)
        downloadWorkers[task.id] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.downloadWorkers[task.id] = nil }
            let request = DownloadRequest(id: task.id, remoteURL: remoteURL, destinationURL: destination)
            await self.handleDownloadEvents(for: task.id, stream: self.backgroundDownloadService.download(request))
        }
    }

    private func scheduleReaderServerChapterWorker(for task: DownloadTaskItem) {
        downloadWorkers[task.id] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.downloadWorkers[task.id] = nil }
            guard let taskIndex = self.downloads.firstIndex(where: { $0.id == task.id }),
                  self.downloads[taskIndex].state == .running,
                  let chapterIndex = self.downloads[taskIndex].chapterIndex,
                  let bookIndex = self.books.firstIndex(where: { $0.id == self.downloads[taskIndex].bookID }),
                  self.books[bookIndex].chapters.indices.contains(chapterIndex),
                  let remoteBookURLString = self.books[bookIndex].remoteBookURLString ?? self.books[bookIndex].remoteBookURL?.absoluteString,
                  let connection = self.readerServerConnection else {
                self.markDownload(task.id, state: .failed, progress: 0, message: "Reader 服务不可用")
                return
            }
            let requestedBook = self.books[bookIndex]
            let requestedChapter = requestedBook.chapters[chapterIndex]

            self.downloads[taskIndex].progress = max(self.downloads[taskIndex].progress, 0.18)
            self.downloads[taskIndex].message = "正在请求 Reader 服务"
            let progressTask = self.animateDownloadProgress(id: task.id, upperBound: 0.84, message: "正在缓存章节正文")
            defer { progressTask.cancel() }

            do {
                let content = try await self.readerServerContent(for: requestedBook, chapter: requestedChapter, connection: connection)
                try Task.checkCancellation()
                guard let latestTaskIndex = self.downloads.firstIndex(where: { $0.id == task.id }),
                      self.downloads[latestTaskIndex].state == .running,
                      let latestBookIndex = self.books.firstIndex(where: { $0.id == self.downloads[latestTaskIndex].bookID }),
                      self.books[latestBookIndex].chapters.indices.contains(chapterIndex),
                      self.books[latestBookIndex].chapters[chapterIndex].id == requestedChapter.id,
                      (self.books[latestBookIndex].remoteBookURLString ?? self.books[latestBookIndex].remoteBookURL?.absoluteString) == remoteBookURLString else {
                    return
                }
                self.storeReaderServerContent(content, bookID: self.books[latestBookIndex].id, chapterIndex: chapterIndex)
                self.downloads[latestTaskIndex].progress = 1
                self.downloads[latestTaskIndex].state = .finished
                self.downloads[latestTaskIndex].message = "已缓存章节正文"
                self.saveMetadata()
                self.startQueuedDownloadsIfNeeded()
            } catch {
                self.markDownload(task.id, state: .failed, progress: 0, message: error.localizedDescription)
                self.saveMetadata()
                self.startQueuedDownloadsIfNeeded()
            }
        }
    }

    private func consumeDownloadEvents(for id: UUID, stream: AsyncStream<DownloadEvent>) {
        guard downloadWorkers[id] == nil else { return }
        downloadWorkers[id] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.downloadWorkers[id] = nil }
            await self.handleDownloadEvents(for: id, stream: stream)
        }
    }

    private func handleDownloadEvents(for id: UUID, stream: AsyncStream<DownloadEvent>) async {
        for await event in stream {
            guard let index = downloads.firstIndex(where: { $0.id == id }) else { return }
            switch event {
            case .progress(_, let progress):
                guard downloads[index].state == .running else { return }
                downloads[index].progress = progress
                downloads[index].message = "后台下载中"
            case .finished(_, let url):
                downloads[index].localURL = url
                if ingestFinishedDownload(downloads[index], fileURL: url) {
                    downloads[index].progress = 1
                    downloads[index].state = .finished
                    downloads[index].message = "已保存到本地缓存"
                } else {
                    downloads[index].progress = 0
                    downloads[index].state = .failed
                    downloads[index].message = "章节正文解析失败"
                }
                saveMetadata()
                startQueuedDownloadsIfNeeded()
            case .failed(_, let message):
                downloads[index].state = .failed
                downloads[index].message = message
                saveMetadata()
                startQueuedDownloadsIfNeeded()
            }
        }
    }

    private func startQueuedDownloadsIfNeeded(includePaused: Bool = false) {
        startNovelDownloads(includePaused: includePaused)
        for task in downloads where task.novelRequest == nil && task.state == .running && task.remoteURL == nil {
            scheduleDownloadWorker(for: task.id)
        }

        let activeRunningCount = downloads.filter { task in
            task.novelRequest == nil && task.state == .running && (task.remoteURL != nil || downloadWorkers[task.id] != nil)
        }.count
        let staleRunningIDs = downloads.filter { task in
            task.novelRequest == nil && task.state == .running && task.remoteURL == nil && downloadWorkers[task.id] == nil
        }.map(\.id)
        for id in staleRunningIDs {
            if let index = downloads.firstIndex(where: { $0.id == id }) {
                downloads[index].state = .queued
                downloads[index].progress = 0
                downloads[index].message = "等待重新开始"
            }
        }

        let runningCount = activeRunningCount
        var availableSlots = max(0, maxConcurrentDownloads - runningCount)
        guard availableSlots > 0 else { return }

        var didStartTask = false
        var startedIDs: Set<UUID> = []
        for index in downloads.indices {
            guard downloads[index].novelRequest == nil else { continue }
            let canStart = downloads[index].state == .queued || (includePaused && downloads[index].state == .paused)
            guard canStart, availableSlots > 0 else { continue }
            downloads[index].state = .running
            downloads[index].progress = max(downloads[index].progress, 0.18)
            downloads[index].message = "后台任务已启动"
            availableSlots -= 1
            didStartTask = true
            startedIDs.insert(downloads[index].id)
        }
        for task in downloads where task.state == .running && (task.remoteURL == nil || startedIDs.contains(task.id)) {
            scheduleDownloadWorker(for: task.id)
        }
        if didStartTask || !staleRunningIDs.isEmpty {
            saveMetadata()
        }

        // Auto-continue: if all queued/running tasks are done and there's a pending batch, queue more
        if !didStartTask,
           !downloads.contains(where: { $0.state == .queued || $0.state == .running }),
           let continuation = pendingCacheContinuation,
           let book = books.first(where: { $0.id == continuation.bookID }) {
            pendingCacheContinuation = nil
            // Clean up finished tasks to free memory before next batch
            downloads.removeAll { $0.state == .finished }
            cacheFollowingChapters(for: book, limit: continuation.originalLimit)
        }
    }

    func fetchTOCPreview(for result: SearchResult) async -> [Chapter] {
        guard let source = sources.first(where: { $0.name == result.sourceName }),
              let chapters = try? await sourceEngine.fetchTableOfContents(from: result, source: source),
              !chapters.isEmpty else {
            return []
        }
        return chapters
    }

    func enqueueChapterDownloads(for book: Book) {
        let queued = book.chapters.compactMap { chapter -> DownloadTaskItem? in
            guard let url = chapter.url else { return nil }
            return DownloadTaskItem(
                bookID: book.id,
                title: "\(book.title) · \(chapter.title)",
                sourceName: book.sourceName,
                chapterIndex: chapter.index,
                kind: .chapter,
                remoteURL: url,
                localURL: cache.localURL(for: url),
                progress: 0,
                state: .queued,
                message: "等待下载章节正文",
                createdAt: .now
            )
        }
        downloads.insert(contentsOf: queued, at: 0)
    }

    private func hasActiveChapterDownload(bookID: UUID, chapterIndex: Int) -> Bool {
        downloads.contains {
            $0.kind == .chapter
                && $0.bookID == bookID
                && $0.chapterIndex == chapterIndex
                && $0.state != .failed
                && $0.state != .finished
        }
    }

    private func shouldUseReaderServerChapterWorker(for task: DownloadTaskItem) -> Bool {
        guard task.kind == .chapter,
              task.remoteURL == nil,
              task.chapterIndex != nil,
              let book = books.first(where: { $0.id == task.bookID }) else {
            return false
        }
        return isReaderServerBackedBook(book) && book.chapters.indices.contains(task.chapterIndex ?? -1)
    }

    private func ingestFinishedDownload(_ task: DownloadTaskItem, fileURL: URL) -> Bool {
        guard task.kind == .chapter,
              let chapterIndex = task.chapterIndex,
              let source = sources.first(where: { $0.name == task.sourceName }),
              let bookIndex = books.firstIndex(where: { $0.id == task.bookID }),
              books[bookIndex].chapters.indices.contains(chapterIndex),
              let data = try? Data(contentsOf: fileURL),
              let text = try? sourceEngine.parseChapterContent(data: data, source: source) else {
            return false
        }
        books[bookIndex].chapters[chapterIndex].localText = text
        books[bookIndex].chapters[chapterIndex].isDownloaded = true
        saveChapter(books[bookIndex], at: chapterIndex)
        books[bookIndex].updatedAt = .now
        if selectedBook?.id == books[bookIndex].id {
            selectedBook = books[bookIndex]
        }
        return true
    }

    func startNASDiscovery() {
        activityMessage = "正在扫描局域网 NAS 服务"
        bonjourBrowser.start { [weak self] results in
            self?.discoveredNASServices = results
            self?.activityMessage = results.isEmpty ? "暂未发现 NAS 服务" : "发现 \(results.count) 个服务"
        }
    }

    func stopNASDiscovery() {
        bonjourBrowser.stop()
    }

    func addDiscoveredConnection(_ result: NASDiscoveryResult) {
        guard let url = result.url else {
            activityMessage = "无法生成连接地址：\(result.name)"
            return
        }
        addConnection(
            NASConnection(
                name: result.name,
                kind: result.kind,
                baseURL: url,
                username: "",
                password: "",
                isEnabled: true
            )
        )
        activityMessage = "已添加 NAS：\(result.name)"
    }

    func deleteBooks(at offsets: IndexSet) {
        books.remove(atOffsets: offsets)
        save()
    }

    func deleteBook(_ book: Book) {
        invalidateNovelChapterRequests(bookID: book.id)
        for task in downloads where task.bookID == book.id { novelWorkers[task.id]?.cancel() }
        books.removeAll { $0.id == book.id }
        downloads.removeAll { $0.bookID == book.id }
        pendingReaderSyncBookIDs.remove(book.id)
        persistReaderSyncState()
        if selectedBook?.id == book.id {
            selectedBook = nil
        }
        save()
    }

    func clearLocalCache(for book: Book) {
        if book.novelIdentity != nil {
            invalidateNovelChapterRequests(bookID: book.id)
            for task in downloads where task.bookID == book.id && task.novelRequest?.target == .device { pauseNovelDownload(task) }
            if let index = books.firstIndex(where: { $0.id == book.id }) {
                pendingHydration.remove(book.id)
                for chapterIndex in books[index].chapters.indices {
                    books[index].chapters[chapterIndex].localText = ""
                    books[index].chapters[chapterIndex].isDownloaded = false
                }
                downloads.removeAll { $0.bookID == book.id && $0.novelRequest?.target == .device }
                save()
            }
            return
        }
        guard let url = book.resolvedLocalURL else {
            activityMessage = "这本书没有本地缓存文件"
            return
        }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
            if let index = books.firstIndex(where: { $0.id == book.id }) {
                pendingHydration.remove(book.id)
                books[index].localURL = nil
                books[index].chapters = books[index].chapters.map { chapter in
                    var updated = chapter
                    updated.isDownloaded = false
                    updated.localText = ""
                    return updated
                }
            }
            activityMessage = "已清除缓存：\(book.title)"
            save()
        } catch {
            activityMessage = "清除缓存失败：\(error.localizedDescription)"
        }
    }

    func cacheSize(for book: Book) -> Int64? {
        guard let url = book.resolvedLocalURL,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attributes[.size] as? NSNumber else {
            return nil
        }
        return size.int64Value
    }

    private func markDownload(_ id: UUID, state: DownloadState, progress: Double, message: String) {
        guard let index = downloads.firstIndex(where: { $0.id == id }) else { return }
        downloads[index].state = state
        downloads[index].progress = progress
        downloads[index].message = message
        saveMetadata()
    }

    private func animateDownloadProgress(id: UUID, upperBound: Double, message: String) -> Task<Void, Never> {
        Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(320))
                guard !Task.isCancelled,
                      let self,
                      let index = self.downloads.firstIndex(where: { $0.id == id }),
                      self.downloads[index].state == .running else {
                    return
                }
                let current = self.downloads[index].progress
                let easedStep = max(0.018, (upperBound - current) * 0.12)
                self.downloads[index].progress = min(upperBound, current + easedStep)
                self.downloads[index].message = message
            }
        }
    }
}
