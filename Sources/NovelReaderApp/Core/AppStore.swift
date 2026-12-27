import Foundation
import SwiftUI
@MainActor
final class AppStore: ObservableObject {
    @Published var books: [Book] = []
    @Published var sources: [BookSource] = []
    @Published var nasConnections: [NASConnection] = []
    @Published var downloads: [DownloadTaskItem] = []
    @Published var readerTheme: ReaderTheme = .classic
    @Published var selectedBook: Book?
    @Published var searchResults: [SearchResult] = []
    @Published var librarySearchHits: [LibrarySearchHit] = []
    @Published var nasItems: [NASItem] = []
    @Published var nasBrowseState: NASBrowseState = .idle
    @Published var discoveredNASServices: [NASDiscoveryResult] = []
    @Published var activityMessage = ""
    @Published var isLibraryLoading = true
    private(set) var didLoadLibrarySuccessfully = false
    @Published var isSourceSearching = false
    @Published var sourceSearchProgress = 0.0
    @Published var pendingReaderSyncBookIDs: Set<UUID> = []
    @Published var isReaderServerReachable = false
    @Published var isReaderServerSyncing = false
    @Published var lastReaderServerSyncAt: Date?
    @Published var showServerSetup = false
    @Published var readerServerRecoveryNotes: [UUID: String] = [:]
    @Published var novelResults: [NovelSearchGroup] = []
    @Published var novelSites: [NovelSite] = []
    @Published var novelSearchError: String?
    @Published var novelSearchWarnings: [String] = []
    @Published var isNovelSearching = false
    @Published var hasNovelSearched = false
    @Published var novelHasNextPage = false
    @Published var novelSelectedSite = ""
    @Published var novelSelectedConnectionID: UUID?
    @Published var novelOpeningIDs = Set<String>()
    var novelClient = GoNovelClient()
    var novelSearchTask: Task<Void, Never>?
    var novelSearchID = UUID()
    var novelSearchPage = 0
    var novelSearchKeyword = ""
    var novelWorkers: [UUID: Task<Void, Never>] = [:]
    var novelBookRequests: [NovelIdentity: Task<Book, Error>] = [:]
    var novelChapterRequests: [String: (id: UUID, task: Task<String, Error>)] = [:]
    var novelCacheVersions: [UUID: UUID] = [:]

    /// True when no reader server has been configured yet.
    var needsServerSetup: Bool {
        !nasConnections.contains(where: { $0.kind == .readerServer || $0.kind == .goNovel })
    }

    private let storageURL: URL?
    private let snapshotWriter: LibrarySnapshotWriter
    private var saveRevision = 0
    private var needsFullSave = true
    private var pendingChapters: [UUID: ChapterContentChange] = [:]
    var pendingHydration = Set<UUID>()
    var pendingFileImports: [Book] = []
    private var activeWrite: Task<Void, Error>?
    private lazy var storage: LibraryStorage = SQLiteLibraryStorage(fileURL: storageURL)
    let sourceEngine = BookSourceEngine()
    let webDAVClient = WebDAVClient()
    let cache = LibraryCache()
    let bonjourBrowser = BonjourNASBrowser()
    let backgroundDownloadService = BackgroundDownloadService()
    private let cloudSyncService = CloudSyncService.makeIfAvailable()
    private let credentialStore: NASCredentialStore = KeychainNASCredentialStore()
    var downloadWorkers: [UUID: Task<Void, Never>] = [:]
    private var saveTask: Task<Void, Never>?
    private let saveDebounceDuration: Duration = .milliseconds(300)
    var pendingCacheContinuation: (bookID: UUID, originalLimit: Int?)? = nil
    private var sourceSearchTask: Task<Void, Never>?
    private var activeSearchID: UUID?
    let pendingReaderSyncKey = "NovelReaderApp.pendingReaderSyncBookIDs"
    let lastReaderSyncKey = "NovelReaderApp.lastReaderServerSyncAt"
    let maxConcurrentDownloads = 3
    var readerServerRoutes: [String: ReaderServerRoute] = [:]
    var readerServerRouteRequests: [String: Task<ReaderServerRoute, Error>] = [:]
    let readerSession: URLSession

    init(loadOnLaunch: Bool = true, storageURL: URL? = nil, readerSession: URLSession? = nil) {
        ReaderFontLibrary.registerAtStartup()
        self.storageURL = storageURL
        self.snapshotWriter = LibrarySnapshotWriter(fileURL: storageURL)
        if let readerSession {
            self.readerSession = readerSession
        } else {
            let config = URLSessionConfiguration.ephemeral
            config.timeoutIntervalForRequest = 12
            config.waitsForConnectivity = false
            self.readerSession = URLSession(configuration: config)
        }
        novelSelectedConnectionID = UserDefaults.standard.string(forKey: "YuanYue.currentNovelConnection").flatMap(UUID.init(uuidString:))
        guard loadOnLaunch else { isLibraryLoading = false; return }
        activityMessage = "正在加载本地书库"
        Task {
            await loadLibrary()
        }
    }

    func load() {
        do {
            let snapshot = try storage.load()
            applyLoadedSnapshot(snapshot)
        } catch {
            isLibraryLoading = false
            activityMessage = "读取本地书库失败：\(error.localizedDescription)"
        }
    }

    private func loadLibrary() async {
        do {
            let storageURL = storageURL
            let selectedID = UserDefaults.standard.string(forKey: "YuanYue.shelf.selectedBook").flatMap(UUID.init(uuidString:))
            let (snapshot, firstID, legacy) = try await Task.detached(priority: .userInitiated) {
                let db = SQLiteLibraryStorage(fileURL: storageURL)
                var snapshot = try db.loadMetadata()
                let legacy = snapshot.books.contains { $0.chapters.contains { !$0.localText.isEmpty } }
                let first = snapshot.books.firstIndex { $0.id == selectedID } ?? snapshot.books.indices.filter { snapshot.books[$0].status == .reading }
                    .max { snapshot.books[$0].updatedAt < snapshot.books[$1].updatedAt } ?? snapshot.books.indices.first
                if let first {
                    let contents = try db.contents(for: snapshot.books[first].id)
                    snapshot.books[first].mergeContents(contents)
                }
                return (snapshot, first.map { snapshot.books[$0].id }, legacy)
            }.value
            needsFullSave = legacy
            pendingHydration = Set(snapshot.books.map(\.id).filter { $0 != firstID })
            applyLoadedSnapshot(snapshot)
            for id in snapshot.books.map(\.id) where pendingHydration.contains(id) {
                let contents = try await snapshotWriter.contents(for: id)
                mergePendingContents(contents, bookID: id)
            }
            // Fire-and-forget: don't block the UI for network sync
            Task { @MainActor [weak self] in
                await self?.recoverBackgroundDownloads()
            }
            Task { @MainActor [weak self] in
                await self?.syncLocalReadingStateWithReaderServerIfNeeded()
            }
        } catch {
            isLibraryLoading = false
            activityMessage = "读取本地书库失败：\(error.localizedDescription)"
        }
    }

    private func mergePendingContents(_ contents: [UUID: String], bookID: UUID) {
        guard pendingHydration.remove(bookID) != nil,
              let index = books.firstIndex(where: { $0.id == bookID }) else { return }
        var book = books[index]
        for i in book.chapters.indices where book.chapters[i].localText.isEmpty {
            if let text = contents[book.chapters[i].id] { book.chapters[i].localText = text }
        }
        books[index] = book
        if selectedBook?.id == bookID { selectedBook = book }
    }

    func hydrateIfNeeded(_ bookID: UUID) throws {
        if pendingHydration.contains(bookID) {
            let contents = try SQLiteLibraryStorage(fileURL: storageURL).contents(for: bookID)
            mergePendingContents(contents, bookID: bookID)
        }
    }

    private func finishHydration() throws {
        for id in Array(pendingHydration) { try hydrateIfNeeded(id) }
    }

    private func applyLoadedSnapshot(_ snapshot: LibrarySnapshot) {
        didLoadLibrarySuccessfully = true
        var repairedPaths = false
        books = snapshot.books.map { book in
            var repaired = book
            if let local = book.localURL, let resolved = LibraryCache.resolve(local), resolved != local {
                repaired.localURL = resolved
                repairedPaths = true
            }
            if let cover = book.coverImageURL, let resolved = LibraryCache.resolve(cover), resolved != cover {
                repaired.coverImageURL = resolved
                repairedPaths = true
            }
            return repaired
        }
        sources = snapshot.sources.map { source in
            var migrated = source
            migrated.rule.searchPath = LegadoSourceAdapter.normalizeImportedSearchPath(source.rule.searchPath)
            return migrated
        }
        nasConnections = restoreNASCredentials(snapshot.nasConnections)
        downloads = snapshot.downloads.map { task in
            var repaired = task
            if let local = task.localURL, let resolved = LibraryCache.resolve(local), resolved != local {
                repaired.localURL = resolved
                repairedPaths = true
            }
            return repaired
        }
        readerTheme = snapshot.readerTheme
        if readerTheme.backgroundHex == "#F5EFE3" {
            readerTheme.backgroundHex = "#F2E8D0"
            readerTheme.foregroundHex = "#29251E"
        }
        loadReaderSyncState()
        migrateDecodedNASPasswords(snapshot.nasConnections)
        replaceLegacySampleSourceIfNeeded()
        removeLegacySampleNASIfNeeded()
        // No longer installs a hardcoded default reader server;
        // user is guided to enter their own address on first launch.
        isLibraryLoading = false
        if !pendingFileImports.isEmpty {
            books.insert(contentsOf: pendingFileImports.reversed(), at: 0)
            selectedBook = pendingFileImports.last
            pendingFileImports.removeAll()
            save()
        } else if repairedPaths {
            saveMetadata()
        }
        // Local reading is usable without a configured server; setup remains in Settings.
        if activityMessage == "正在加载本地书库" {
            activityMessage = "准备就绪"
        }
    }

    func save() {
        persistNASCredentials(nasConnections)
        needsFullSave = true
        saveMetadata()
    }

    #if os(macOS)
    /// A local migration needs a full chapter checkpoint, without rewriting Keychain entries.
    func appendMigratedBooks(_ additions: [Book]) async throws {
        books.append(contentsOf: additions)
        needsFullSave = true
        try await writeSnapshot()
    }
    #endif

    func saveChapter(_ book: Book, at index: Int) {
        let chapter = book.chapters[index]
        pendingChapters[chapter.id] = ChapterContentChange(bookID: book.id, chapterID: chapter.id,
            bookTitle: book.title, chapterTitle: chapter.title, content: chapter.localText)
        saveMetadata()
    }

    func saveMetadata() {
        scheduleSave(debounce: saveDebounceDuration)
    }

    /// Debounced save — coalesces rapid successive calls (e.g. during batch chapter caching).
    /// Each call cancels the previous pending save; the actual write only happens after
    /// `debounce` elapses with no new calls, preventing the JSON encoder from running
    /// hundreds of times when caching many chapters.
    private func scheduleSave(debounce: Duration) {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled, let self else { return }
            self.saveTask = nil
            do {
                try await self.writeSnapshot()
            } catch {
                self.activityMessage = "保存失败：\(error.localizedDescription)"
            }
        }
    }

    func flushSave() async throws {
        saveTask?.cancel()
        saveTask = nil
        if needsFullSave { persistNASCredentials(nasConnections) }
        try await writeSnapshot()
    }

    func flushScheduledSave() async throws {
        if saveTask != nil { try await flushSave() } else { try await activeWrite?.value }
    }

    private func writeSnapshot() async throws {
        // Drain the previous checkpoint before taking a new snapshot. Full writes and chapter deltas
        // must reach SQLite in order even when several MainActor callers suspend together.
        while let write = activeWrite { try await write.value; await Task.yield() }
        if needsFullSave { try finishHydration() }

        let snapshot = LibrarySnapshot(
            books: books,
            sources: sources,
            nasConnections: nasConnections,
            downloads: downloads,
            readerTheme: readerTheme
        )
        saveRevision += 1
        let revision = saveRevision
        let full = needsFullSave
        let changes = Array(pendingChapters.values)
        needsFullSave = false
        pendingChapters.removeAll()
        let write = Task { [snapshotWriter] in
            if full { try await snapshotWriter.save(snapshot, revision: revision) }
            else if changes.isEmpty { try await snapshotWriter.saveMetadata(snapshot, revision: revision) }
            else { try await snapshotWriter.saveChanges(changes, snapshot: snapshot, revision: revision) }
        }
        activeWrite = write
        defer { activeWrite = nil }
        do { try await write.value }
        catch { needsFullSave = true; throw error }
    }

    func bootstrapSampleData() {
        let chapters = [
            Chapter(index: 0, title: "第一章 雨夜归家", url: nil, localText: SampleText.chapterOne, isDownloaded: true),
            Chapter(index: 1, title: "第二章 阁楼里的书", url: nil, localText: SampleText.chapterTwo, isDownloaded: true),
            Chapter(index: 2, title: "第三章 远处的灯", url: nil, localText: SampleText.chapterThree, isDownloaded: true)
        ]
        books = [
            Book(
                title: "雾港旧事",
                author: "本地样书",
                summary: "用于验证书架、目录、阅读器和进度同步的示例小说。",
                coverSymbol: "book.closed.fill",
                format: .txt,
                sourceName: "本地",
                localURL: nil,
                status: .reading,
                progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0.12),
                chapters: chapters,
                addedAt: .now,
                updatedAt: .now
            )
        ]
        sources = BuiltInBookSources.all
        nasConnections = []
        downloads = [
            DownloadTaskItem(bookID: books[0].id, title: "雾港旧事", sourceName: "本地", progress: 1, state: .finished, message: "已缓存 3 章", createdAt: .now)
        ]
        save()
    }

    private var pendingProgress = [UUID: ReadingProgress]()
    private var progressTimers = [UUID: Task<Void, Never>]()
    var prefetchTasks = [UUID: Task<Bool, Never>]()

    func updateProgress(bookID: UUID, chapterIndex: Int, percentage: Double, scrollOffset: Double = 0) {
        guard let book = books.first(where: { $0.id == bookID }), book.chapters.indices.contains(chapterIndex),
              percentage.isFinite, scrollOffset.isFinite else { return }
        let next = ReadingProgress(chapterIndex: chapterIndex, scrollOffset: max(0, scrollOffset),
                                   percentage: min(1, max(0, percentage)))
        guard next != (pendingProgress[bookID] ?? book.progress) || book.status == .unread else { return }
        pendingProgress[bookID] = next
        if chapterIndex != book.progress.chapterIndex || book.status == .unread {
            commitReadingProgress(bookID: bookID)
        } else if progressTimers[bookID] == nil {
            progressTimers[bookID] = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard !Task.isCancelled else { return }
                self?.commitReadingProgress(bookID: bookID)
            }
        }
    }

    func commitReadingProgress(bookID: UUID) {
        progressTimers.removeValue(forKey: bookID)?.cancel()
        guard let progress = pendingProgress.removeValue(forKey: bookID),
              let index = books.firstIndex(where: { $0.id == bookID }),
              books[index].chapters.indices.contains(progress.chapterIndex) else { return }
        var book = books[index]
        guard book.progress != progress || book.status == .unread else { return }
        let chapterChanged = book.progress.chapterIndex != progress.chapterIndex || book.status == .unread
        book.progress = progress
        book.status = progress.percentage >= 1 ? .finished : .reading
        book.updatedAt = .now
        books[index] = book
        if selectedBook?.id == bookID { selectedBook = book }
        if chapterChanged { markBookNeedsReaderSync(bookID) }
        saveMetadata()
    }

    func startSearch(keyword: String) {
        sourceSearchTask?.cancel()
        let searchID = UUID()
        activeSearchID = searchID
        sourceSearchTask = Task { [weak self] in
            await self?.runSearch(keyword: keyword, searchID: searchID)
        }
    }

    func cancelSourceSearch() {
        sourceSearchTask?.cancel()
        sourceSearchTask = nil
        activeSearchID = nil
        isSourceSearching = false
        sourceSearchProgress = 0
        activityMessage = searchResults.isEmpty ? "已停止搜索" : "已停止搜索，保留 \(searchResults.count) 条结果"
    }

    func search(keyword: String) async {
        let searchID = UUID()
        activeSearchID = searchID
        await runSearch(keyword: keyword, searchID: searchID)
    }

    private func runSearch(keyword: String, searchID: UUID) async {
        let trimmedKeyword = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKeyword.isEmpty else {
            guard isCurrentSearch(searchID) else { return }
            searchResults = []
            isSourceSearching = false
            sourceSearchProgress = 0
            return
        }
        guard isCurrentSearch(searchID) else { return }
        searchResults = []
        sourceSearchProgress = 0
        let enabledSources = sources.filter(\.isEnabled)
        guard !enabledSources.isEmpty else {
            guard isCurrentSearch(searchID) else { return }
            activityMessage = "没有启用的书源"
            isSourceSearching = false
            sourceSearchProgress = 0
            return
        }

        isSourceSearching = true
        activityMessage = "正在搜索 \(enabledSources.count) 个启用书源"

        var seenKeys = Set<String>()
        let displayResultLimit = 160
        for await batch in sourceEngine.searchBatches(keyword: trimmedKeyword, in: enabledSources) {
            guard isCurrentSearch(searchID) else {
                return
            }
            sourceSearchProgress = batch.totalSources == 0 ? 0 : Double(batch.completedSources) / Double(batch.totalSources)
            let freshResults = batch.results.filter { result in
                let key = "\(result.sourceName)|\(result.title)|\(result.author)"
                guard !seenKeys.contains(key) else { return false }
                seenKeys.insert(key)
                return true
            }
            if !freshResults.isEmpty {
                withAnimation(.snappy(duration: 0.22)) {
                    searchResults.append(contentsOf: freshResults)
                    if searchResults.count > displayResultLimit {
                        searchResults = Array(searchResults.prefix(displayResultLimit))
                    }
                }
            }
            activityMessage = "已搜索 \(batch.completedSources)/\(batch.totalSources) 个书源，找到 \(searchResults.count) 条结果"
        }

        guard isCurrentSearch(searchID) else { return }
        isSourceSearching = false
        sourceSearchProgress = 1
        activityMessage = "已搜索全部 \(enabledSources.count) 个书源，找到 \(searchResults.count) 条结果"
    }

    private func isCurrentSearch(_ searchID: UUID) -> Bool {
        activeSearchID == searchID && !Task.isCancelled
    }

    func searchLibrary(keyword: String) {
        do {
            librarySearchHits = try storage.search(keyword: keyword)
        } catch {
            librarySearchHits = []
        }
    }

    func addSearchResultToShelf(_ result: SearchResult) {
        Task { await addSearchResultToShelf(result) }
    }

    func addSearchResultToShelf(_ result: SearchResult) async {
        let book = Book(
            title: result.title,
            author: result.author,
            summary: result.summary,
            coverSymbol: "globe.asia.australia.fill",
            format: .web,
            sourceName: result.sourceName,
            localURL: nil,
            remoteBookURL: result.bookURL,
            status: .unread,
            progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
            chapters: await fetchTOCPreview(for: result),
            addedAt: .now,
            updatedAt: .now
        )
        books.insert(book, at: 0)
        enqueueChapterDownloads(for: book)
        save()
    }

    func importBookSourceJSON(_ data: Data) {
        do {
            let importedSources = try decodeBookSources(data)
            upsertBookSources(importedSources)
            activityMessage = "已导入 \(importedSources.count) 个书源"
            save()
        } catch {
            activityMessage = "书源导入失败：\(error.localizedDescription)"
        }
    }

    @discardableResult
    func importBookSourceURL(_ value: String, session: URLSession = .shared) async -> Bool {
        guard let url = normalizedBookSourceImportURL(value),
              let scheme = url.scheme?.lowercased(), ["https", "http"].contains(scheme),
              let host = url.host, !host.isEmpty else {
            activityMessage = "无法识别链接，请填写完整的 HTTP、HTTPS 或 Legado 书源地址。"
            return false
        }

        activityMessage = "正在导入远程书源"
        do {
            var request = URLRequest(url: url, timeoutInterval: 30)
            request.setValue("Mozilla/5.0 AppleWebKit YuanYue", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { throw AppServiceError.invalidResponse }
            switch http.statusCode {
            case 200..<300: break
            case 401, 403:
                activityMessage = "书源拒绝访问，请确认链接的访问权限。"
                return false
            case 404, 410:
                activityMessage = "找不到书源，请检查链接是否过期。"
                return false
            default:
                activityMessage = "书源服务返回 HTTP \(http.statusCode)，请稍后重试。"
                return false
            }
            let importedSources = try decodeBookSources(data)
            guard !importedSources.isEmpty else {
                activityMessage = "链接中没有可导入的书源，请更换链接。"
                return false
            }
            try Task.checkCancellation()
            upsertBookSources(importedSources)
            activityMessage = "已从远程导入 \(importedSources.count) 个书源"
            save()
            return true
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                if activityMessage == "正在导入远程书源" { activityMessage = "已取消导入" }
            } else if error is DecodingError {
                activityMessage = "内容格式不正确，请提供元阅或 Legado 的 JSON 书源链接。"
            } else if (error as? URLError)?.code == .timedOut {
                activityMessage = "连接超时，请检查网络后重试。"
            } else {
                activityMessage = "无法导入书源，请检查网络和链接后重试。"
            }
            return false
        }
    }

    func exportBookSource(_ source: BookSource) -> Data? {
        try? JSONEncoder.appEncoder.encode(source)
    }

    func exportLibraryBackup() -> Data? {
        do { try finishHydration() } catch { activityMessage = error.localizedDescription; return nil }
        let snapshot = LibrarySnapshot(
            books: books,
            sources: sources,
            nasConnections: nasConnections,
            downloads: downloads,
            readerTheme: readerTheme
        )
        return try? JSONEncoder.appEncoder.encode(snapshot)
    }

    func importLibraryBackup(_ data: Data) {
        do {
            let snapshot = try JSONDecoder.appDecoder.decode(LibrarySnapshot.self, from: data)
            pendingHydration.removeAll()
            books = snapshot.books
            sources = snapshot.sources
            nasConnections = restoreNASCredentials(snapshot.nasConnections)
            downloads = snapshot.downloads
            readerTheme = snapshot.readerTheme
            migrateDecodedNASPasswords(snapshot.nasConnections)
            save()
            activityMessage = "已恢复备份"
        } catch {
            activityMessage = "恢复备份失败：\(error.localizedDescription)"
        }
    }

    func pushCloudSync() async {
        guard let cloudSyncService else {
            activityMessage = CloudSyncError.unavailable.localizedDescription
            return
        }
        do {
            try await cloudSyncService.push(payload: cloudPayload())
            activityMessage = "已同步到 iCloud"
        } catch {
            activityMessage = "iCloud 同步失败：\(error.localizedDescription)"
        }
    }

    func pullCloudSync() async {
        guard let cloudSyncService else {
            activityMessage = CloudSyncError.unavailable.localizedDescription
            return
        }
        do {
            let payload = try await cloudSyncService.pull()
            applyCloudPayload(payload)
            save()
            activityMessage = "已从 iCloud 恢复阅读状态"
        } catch {
            activityMessage = "iCloud 恢复失败：\(error.localizedDescription)"
        }
    }

    func addConnection(_ connection: NASConnection) {
        nasConnections.append(connection)
        if !connection.password.isEmpty {
            do {
                try credentialStore.savePassword(connection.password, for: connection)
            } catch {
                activityMessage = "NAS 密码保存到 Keychain 失败：\(error.localizedDescription)"
            }
        }
        save()
    }

    func updateConnection(_ connection: NASConnection) {
        guard let index = nasConnections.firstIndex(where: { $0.id == connection.id }) else {
            addConnection(connection)
            return
        }
        nasConnections[index] = connection
        do {
            try credentialStore.savePassword(connection.password, for: connection)
        } catch {
            activityMessage = "NAS 密码保存到 Keychain 失败：\(error.localizedDescription)"
        }
        save()
    }

    func deleteConnection(_ connection: NASConnection) {
        nasConnections.removeAll { $0.id == connection.id }
        credentialStore.deletePassword(for: connection)
        nasItems = []
        activityMessage = "已删除 NAS：\(connection.name)"
        save()
    }

    func installBuiltInBookSources() {
        upsertBookSources(BuiltInBookSources.all)
        activityMessage = "已添加 \(BuiltInBookSources.all.count) 个推荐书源"
        save()
    }

    func saveBookSource(_ source: BookSource) {
        if let index = sources.firstIndex(where: { $0.id == source.id }) {
            sources[index] = source
            activityMessage = "已更新书源：\(source.name)"
        } else if let index = sources.firstIndex(where: { $0.name == source.name }) {
            sources[index] = source
            activityMessage = "已更新书源：\(source.name)"
        } else {
            sources.append(source)
            activityMessage = "已新增书源：\(source.name)"
        }
        save()
    }

    func enableOnlyBuiltInBookSources() {
        upsertBookSources(BuiltInBookSources.all)
        let builtInNames = Set(BuiltInBookSources.all.map(\.name))
        for index in sources.indices {
            sources[index].isEnabled = builtInNames.contains(sources[index].name)
        }
        activityMessage = "已仅启用推荐书源"
        save()
    }

    func setAllSourcesEnabled(_ isEnabled: Bool) {
        for index in sources.indices {
            sources[index].isEnabled = isEnabled
        }
        activityMessage = isEnabled ? "已启用全部书源" : "已停用全部书源"
        save()
    }

    func deleteBookSource(_ source: BookSource) {
        sources.removeAll { $0.id == source.id }
        searchResults.removeAll { $0.sourceName == source.name }
        activityMessage = "已删除书源：\(source.name)"
        save()
    }

    func deleteAllBookSources() {
        sourceSearchTask?.cancel()
        activeSearchID = nil
        sources.removeAll()
        searchResults.removeAll()
        isSourceSearching = false
        sourceSearchProgress = 0
        activityMessage = "已删除全部书源"
        save()
    }

    private func decodeBookSources(_ data: Data) throws -> [BookSource] {
        let decoder = JSONDecoder.appDecoder
        if let source = try? decoder.decode(BookSource.self, from: data) {
            return [source]
        }
        if let sources = try? decoder.decode([BookSource].self, from: data) {
            return sources
        }
        return try LegadoSourceAdapter.decodeSources(from: data)
    }

    private func normalizedBookSourceImportURL(_ value: String) -> URL? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.hasPrefix("legado://"),
           let components = URLComponents(string: trimmed),
           let src = components.queryItems?.first(where: { $0.name == "src" })?.value {
            return URL(string: src)
        }

        return URL(string: trimmed)
    }

    private func upsertBookSources(_ importedSources: [BookSource]) {
        for imported in importedSources {
            if let index = sources.firstIndex(where: { $0.name == imported.name }) {
                sources[index] = imported
            } else {
                sources.append(imported)
            }
        }
    }

    private func replaceLegacySampleSourceIfNeeded() {
        guard sources.contains(where: { $0.name == "示例书源" || $0.baseURL.absoluteString == "https://example.com" }) else { return }
        sources.removeAll { $0.name == "示例书源" || $0.baseURL.absoluteString == "https://example.com" }
        upsertBookSources(BuiltInBookSources.all)
        save()
    }

    private func removeLegacySampleNASIfNeeded() {
        let count = nasConnections.count
        nasConnections.removeAll { connection in
            connection.name == "家里 NAS"
                && connection.baseURL.absoluteString == "https://nas.local:5006/books/"
                && connection.username == "reader"
                && connection.password.isEmpty
        }
        if nasConnections.count != count {
            save()
        }
    }

    private func restoreNASCredentials(_ connections: [NASConnection]) -> [NASConnection] {
        connections.map { connection in
            guard connection.password.isEmpty,
                  let password = credentialStore.password(for: connection) else {
                return connection
            }
            var restored = connection
            restored.password = password
            return restored
        }
    }

    private func migrateDecodedNASPasswords(_ connections: [NASConnection]) {
        for connection in connections where !connection.password.isEmpty {
            try? credentialStore.savePassword(connection.password, for: connection)
        }
    }

    private func persistNASCredentials(_ connections: [NASConnection]) {
        for connection in connections {
            if connection.password.isEmpty {
                credentialStore.deletePassword(for: connection)
            } else {
                try? credentialStore.savePassword(connection.password, for: connection)
            }
        }
    }

    private func cloudPayload() -> CloudSyncPayload {
        CloudSyncPayload(
            books: books.map {
                CloudBookMetadata(
                    id: $0.id,
                    title: $0.title,
                    author: $0.author,
                    sourceName: $0.sourceName,
                    format: $0.format,
                    status: $0.status,
                    progress: $0.progress,
                    updatedAt: $0.updatedAt
                )
            },
            readerTheme: readerTheme,
            updatedAt: .now
        )
    }

    private func applyCloudPayload(_ payload: CloudSyncPayload) {
        readerTheme = payload.readerTheme
        for metadata in payload.books {
            if let index = books.firstIndex(where: { $0.id == metadata.id }) {
                books[index].status = metadata.status
                books[index].progress = metadata.progress
                books[index].updatedAt = metadata.updatedAt
            }
        }
    }
}
