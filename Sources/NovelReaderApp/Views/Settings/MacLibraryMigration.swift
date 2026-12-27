#if os(macOS)
import SwiftUI
import UniformTypeIdentifiers

struct MacLibraryMigrationView: View {
    @EnvironmentObject private var store: AppStore
    @State private var choosing = false
    @State private var working = false
    @State private var worker: Task<MacLibraryMigration, Error>?
    @State private var message = ""

    var body: some View {
        AppScreen {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    PageHeader(title: "从旧版 Mac 迁入图书", subtitle: "保留旧版文件和当前书架")
                    Text("先退出旧版元阅。点下方按钮，在选择窗口按 ⇧⌘G，粘贴这个路径并按回车，再选择文件夹。")
                    Text("~/Library/Application Support/NovelReaderApp")
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                    Text("只追加未迁入的本地 TXT、EPUB、PDF 和 CBZ / ZIP 漫画，保留阅读进度。尽可能复制原书、封面和插图，缺少原件的 PDF 和漫画会跳过。网络书、书源、连接、密钥和自定义字体需另行添加。")
                        .foregroundStyle(AppTheme.mutedInk)
                    HStack {
                        Button("选择旧版书库并迁入…") { choosing = true }
                            .disabled(working || !store.didLoadLibrarySuccessfully)
                            .buttonStyle(.borderedProminent)
                            .tint(AppTheme.accent)
                        if working { ProgressView().controlSize(.small) }
                        if let worker { Button("取消", role: .cancel) { worker.cancel() } }
                    }
                    if !store.isLibraryLoading && !store.didLoadLibrarySuccessfully {
                        Text("当前书库没有成功载入。为保护已有图书，请先解决书库读取问题，再重试迁入。")
                    } else if !message.isEmpty { Text(message).textSelection(.enabled) }
                }
                .frame(maxWidth: 640, alignment: .leading)
                .padding(24)
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first { migrate(from: url) }
            case .failure(let error):
                message = (error as? CocoaError)?.code == .userCancelled
                    ? "已取消，书架未变。" : "无法打开文件夹，请重新选择旧版书库。"
            }
        } onCancellation: {
            message = "已取消，书架未变。"
        }
        .onDisappear { worker?.cancel() }
    }

    private func migrate(from url: URL) {
        guard !working, store.didLoadLibrarySuccessfully else { return }
        working = true
        message = "正在读取旧版书库…"
        let ids = Set(store.books.map(\.id))
        let job = Task.detached(priority: .userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return try MacLibraryMigration.read(from: url, into: LibraryCache.appSupportRootURL, excluding: ids)
        }
        worker = job
        Task { @MainActor in
            defer { working = false; worker = nil }
            do {
                let batch = try await job.value
                worker = nil
                let current = Set(store.books.map(\.id))
                guard !job.isCancelled, batch.books.allSatisfy({ !current.contains($0.id) }) else {
                    batch.discardCopies()
                    message = job.isCancelled ? "已取消，书架未变。" : "书架有变化，请重新选择旧版书库。"
                    return
                }
                guard !batch.books.isEmpty else {
                    message = batch.skipped > 0 ? "没有可读的本地图书，请检查旧版原书和缓存。" : "没有需要迁入的新本地图书。"
                    return
                }
                message = "正在保存图书和阅读进度…"
                do {
                    try await store.appendMigratedBooks(batch.books)
                    message = "已迁入 \(batch.books.count) 本。" +
                        (batch.skipped > 0 ? "有 \(batch.skipped) 本缺少正文或原件，已跳过。" : "") +
                        (batch.incomplete > 0 ? "有 \(batch.incomplete) 本缺少部分原件或图片。" : "")
                } catch {
                    message = "图书已加入当前书架，写入磁盘失败。请检查空间后在设置中点「保存当前配置」。"
                }
            } catch is CancellationError {
                message = "已取消，书架未变。"
            } catch {
                message = (error as? StorageError)?.localizedDescription ?? "无法读取旧版书库，请选择包含 library.sqlite 的元阅文件夹，并检查可用空间。"
            }
        }
    }
}

struct MacLibraryMigration: Sendable {
    private(set) var books: [Book] = []
    private(set) var skipped = 0
    private(set) var incomplete = 0
    private var copies: [URL] = []
    private let source: URL
    private let destination: URL

    static func read(from folder: URL, into root: URL, excluding ids: Set<UUID>) throws -> Self {
        let source = folder.standardizedFileURL.resolvingSymlinksInPath()
        let destination = root.standardizedFileURL.resolvingSymlinksInPath()
        guard source.path != destination.path, !destination.path.hasPrefix(source.path + "/"),
              !source.path.hasPrefix(destination.path + "/") else {
            throw StorageError.sqlite("请选择旧版元阅的独立书库文件夹。")
        }
        var batch = Self(source: source, destination: destination)
        guard let db = batch.asset("library.sqlite") else {
            throw StorageError.sqlite("这里没有 library.sqlite，请选择旧版元阅的 NovelReaderApp 文件夹。")
        }
        for suffix in ["-wal", "-journal"] where FileManager.default.fileExists(atPath: db.path + suffix) {
            throw StorageError.sqlite("旧版书库仍有写入记录，请正常退出旧版元阅后重试。")
        }
        do {
            let library = try SQLiteLibraryStorage(readOnlyLibrary: db)
            let books = try library.localBooksForMigration(excluding: ids)
            for book in books {
                try Task.checkCancellation()
                try batch.append(book)
            }
            try Task.checkCancellation()
            return batch
        } catch {
            batch.discardCopies()
            if error is CancellationError { throw error }
            if error is StorageError || error is DecodingError {
                throw StorageError.sqlite("无法识别这份旧版书库，请确认选择的是元阅的书库文件夹。")
            }
            throw error
        }
    }

    func discardCopies() {
        for file in copies.reversed() { try? FileManager.default.removeItem(at: file) }
    }

    // Never follow the absolute paths stored by another app or leave the selected folder.
    private func asset(_ relative: String) -> URL? {
        var url = source
        let parts = relative.split(separator: "/", omittingEmptySubsequences: false)
        for (index, part) in parts.enumerated() {
            guard !part.isEmpty, part != ".", part != "..", !part.contains("\0") else { return nil }
            url.append(component: String(part))
            let expected: FileAttributeType = index == parts.count - 1 ? .typeRegular : .typeDirectory
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                  attributes[.type] as? FileAttributeType == expected else { return nil }
        }
        return url
    }

    private mutating func copy(_ file: URL, to path: String) throws -> URL {
        let target = destination.appending(path: path)
        let fm = FileManager.default
        try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.copyItem(at: file, to: target)
        copies.append(target)
        return target
    }

    private mutating func append(_ original: Book) throws {
        var book = original
        let path = book.localURL.flatMap(LibraryCache.relativeAppSupportPath)
        let file = path.flatMap { $0.hasPrefix("Cache/") ? asset($0) : nil }
        let hasOriginal = file.flatMap(BookFormat.localFileFormat) == book.format
        guard !book.chapters.isEmpty, book.format.requiresOriginalFile ? hasOriginal : book.chapters.contains(where: \.hasReaderText) else {
            skipped += 1
            return
        }
        var missing = book.localURL != nil && !hasOriginal
        book.localURL = nil
        if let file, hasOriginal {
            book.localURL = try copy(file, to: "Cache/\(UUID().uuidString)/\(file.lastPathComponent)")
        }
        if let old = book.coverImageURL {
            book.coverImageURL = nil
            if let relative = LibraryCache.relativeAppSupportPath(for: old),
               relative.hasPrefix("Covers/"), let cover = asset(relative) {
                book.coverImageURL = try copy(cover, to: "Covers/\(UUID().uuidString).\(cover.pathExtension)")
            } else { missing = true }
        }
        book.remoteBookURL = nil
        book.remoteBookURLString = nil
        for index in book.chapters.indices {
            book.chapters[index].url = nil
            guard book.format == .epub, book.chapters[index].localText.contains("[[yuanyue-img:") else { continue }
            for match in book.chapters[index].localText.matches(of: /\[\[yuanyue-img:([a-f0-9]{64}\/[a-f0-9]{64}(?:\.[a-zA-Z0-9]+)?)\]\]/) {
                try Task.checkCancellation()
                let relative = "EPUBMedia/" + match.1
                guard !FileManager.default.fileExists(atPath: destination.appending(path: relative).path) else { continue }
                guard let image = asset(relative) else { missing = true; continue }
                _ = try copy(image, to: relative)
            }
        }
        if missing { incomplete += 1 }
        books.append(book)
    }
}
#endif
