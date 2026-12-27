import SwiftUI

struct BookDetailView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var readerRoute: ReaderRoute?
    @State private var showDeleteConfirmation = false
    @State private var showDownload = false
    @State private var refreshing = false
    @State private var refreshError: String?
    var book: Book

    private var displayedBook: Book {
        store.books.first(where: { $0.id == book.id }) ?? book
    }

    private var currentChapterTitle: String {
        let book = displayedBook
        if let page = book.pagePositionTitle { return page }
        guard book.chapters.indices.contains(book.progress.chapterIndex) else {
            return "未开始"
        }
        return book.chapters[book.progress.chapterIndex].title
    }

    var body: some View {
        let book = displayedBook
        let contentsCount = book.format.requiresOriginalFile ? "\(book.chapters.count) 个目录项" : "\(book.chapters.count) 章"
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    BookDetailHeader(book: book)

                    HStack(spacing: 12) {
                        Text(book.format == .cbz ? book.fileFormatTitle : contentsCount)
                        Text(book.progress.percentage.formatted(.percent.precision(.fractionLength(0))))
                        Text(book.sourceName)
                    }
                    .font(.subheadline).foregroundStyle(AppTheme.mutedInk)

                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(title: "当前阅读", subtitle: currentChapterTitle)
                        ProgressView(value: book.progress.percentage)
                        HStack {
                            Button {
                                readerRoute = ReaderRoute(chapterIndex: nil)
                            } label: {
                                Label(book.status == .unread ? "开始阅读" : "继续阅读", systemImage: "book.fill")
                            }
                            .buttonStyle(.borderedProminent)

                            if book.novelIdentity != nil {
                                Button { showDownload = true } label: { Label("下载", systemImage: "arrow.down.to.line") }
                                    .buttonStyle(.bordered)
                            }

                            if let localURL = book.resolvedLocalURL {
                                Text(localURL.lastPathComponent)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                    }
                    Divider()

                    CacheManagementPanel(book: book)
                        .environmentObject(store)

                    LazyVStack(alignment: .leading, spacing: 10) {
                        HStack {
                            SectionTitle(title: "目录", subtitle: contentsCount)
                            if book.novelIdentity != nil {
                                Button {
                                    refreshing = true
                                    Task {
                                        defer { refreshing = false }
                                        do { try await store.refreshNovelBook(book) }
                                        catch { refreshError = error.localizedDescription }
                                    }
                                } label: {
                                    if refreshing { ProgressView().controlSize(.small) }
                                    else { Image(systemName: "arrow.clockwise") }
                                }.disabled(refreshing).accessibilityLabel("刷新目录").help("刷新目录")
                            }
                        }
                        ForEach(book.chapters) { chapter in
                            Button {
                                readerRoute = ReaderRoute(chapterIndex: chapter.index)
                            } label: {
                                HStack {
                                    Text(chapter.title)
                                        .font(.shelfSong(16, relativeTo: .callout))
                                        .lineLimit(1)
                                    Spacer()
                                    if chapter.isDownloaded {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(AppTheme.mutedInk)
                                    } else if chapter.isLocked == true {
                                        Image(systemName: "lock").foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .buttonStyle(.plain)
                            .font(.callout)
                            .padding(.vertical, 6)
                            Divider()
                        }
                    }
                }
                .padding(24)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("书籍详情")
            .sheet(isPresented: $showDownload) { NovelDownloadSheet(book: displayedBook) }
            .alert("刷新失败", isPresented: Binding(get: { refreshError != nil }, set: { if !$0 { refreshError = nil } })) {
                Button("好") { refreshError = nil }
            } message: { Text(refreshError ?? "") }
            .toolbar {
                ToolbarItemGroup {
                    Button(role: .destructive) {
                        showDeleteConfirmation = true
                    } label: {
                        Label("删除", systemImage: "trash")
                    }

                    Button {
                        dismiss()
                    } label: {
                        Label("关闭", systemImage: "xmark")
                    }
                }
            }
            .confirmationDialog("删除这本书？", isPresented: $showDeleteConfirmation, titleVisibility: .visible) {
                Button("删除", role: .destructive) {
                    store.deleteBook(book)
                    dismiss()
                }
                Button("取消", role: .cancel) {}
            } message: {
                Text("这会从书架移除该书和相关下载任务。")
            }
            #if os(macOS)
            .sheet(item: $readerRoute) { route in
                ReaderView(book: displayedBook, initialChapterIndex: route.chapterIndex)
                    .environmentObject(store)
                    .id(route.id)
                    .frame(minWidth: 800, idealWidth: 1100, minHeight: 650, idealHeight: 850)
            }
            #else
            .fullScreenCover(item: $readerRoute) { route in
                ReaderView(book: displayedBook, initialChapterIndex: route.chapterIndex)
                    .environmentObject(store)
                    .id(route.id)
            }
            #endif
        }
    }

    private struct ReaderRoute: Identifiable {
        let id = UUID()
        let chapterIndex: Int?
    }
}

struct CacheManagementPanel: View {
    @EnvironmentObject private var store: AppStore
    @State private var showClearCacheConfirmation = false
    var book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionTitle(title: "缓存", subtitle: cacheSubtitle)
            HStack(spacing: 10) {
                Text(downloadedChapterText).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                if book.localURL != nil || (book.novelIdentity != nil && book.chapters.contains(where: \.isDownloaded)) {
                    Button(role: .destructive) {
                        showClearCacheConfirmation = true
                    } label: {
                        Label("清除", systemImage: "trash")
                    }
                }
            }

            if shouldShowChapterCacheActions {
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        chapterCacheButtons
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        chapterCacheButtons
                    }
                }
            }
        }
        .confirmationDialog("清除缓存？", isPresented: $showClearCacheConfirmation, titleVisibility: .visible) {
            Button("清除缓存", role: .destructive) {
                store.clearLocalCache(for: book)
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text(book.format.requiresOriginalFile
                 ? "清除后将无法阅读这本书，需要重新导入原文件。书架记录会保留。"
                 : "这会移除本地缓存文件，书架记录会保留。")
        }
    }

    private var cacheSubtitle: String {
        if let size = store.cacheSize(for: book) {
            return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
        }
        if book.format == .web, !book.chapters.isEmpty {
            return followingCacheableCount == 0 ? "后续章节已缓存" : "可缓存到本机离线阅读"
        }
        return "未找到本地文件"
    }

    private var downloadedChapterText: String {
        if book.format.requiresOriginalFile { return book.isFullyAvailableOffline ? "已离线" : "缺少原文件" }
        return "\(book.chapters.filter(\.isDownloaded).count)/\(book.chapters.count) 章"
    }

    private var followingCacheableCount: Int {
        let startIndex = min(book.progress.chapterIndex + 1, book.chapters.count)
        return book.chapters.dropFirst(startIndex).filter { !$0.isDownloaded }.count
    }

    private var shouldShowChapterCacheActions: Bool {
        guard book.format == .web, !book.chapters.isEmpty else { return false }
        return book.novelIdentity != nil || book.isReaderServerBacked == true || book.chapters.contains { $0.url != nil }
    }

    @ViewBuilder
    private var chapterCacheButtons: some View {
        Button {
            store.cacheFollowingChapters(for: book, limit: 50)
        } label: {
            Label("缓存后续 50 章", systemImage: "arrow.down.to.line.compact")
        }
        .buttonStyle(.borderedProminent)
        .disabled(followingCacheableCount == 0)

        Button {
            store.cacheFollowingChapters(for: book, limit: nil)
        } label: {
            Label("缓存后续全部", systemImage: "tray.and.arrow.down.fill")
        }
        .buttonStyle(.bordered)
        .disabled(followingCacheableCount == 0)
    }
}

struct BookDetailHeader: View {
    var book: Book
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        #if os(iOS)
        if horizontalSizeClass == .compact {
            VStack(alignment: .leading, spacing: 16) {
                BookCoverView(book: book)
                    .frame(width: 150)
                    .frame(maxWidth: .infinity)
                metadata
            }
        } else {
            horizontalHeader
        }
        #else
        horizontalHeader
        #endif
    }

    private var horizontalHeader: some View {
        HStack(alignment: .top, spacing: 18) {
            BookCoverView(book: book)
                .frame(width: 142)
            metadata
        }
    }

    private var metadata: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                FormatBadge(format: book.format)
                StatusBadge(title: book.status.title, color: book.status.tint)
            }
            Text(book.title)
                .font(.shelfSong(22, relativeTo: .title2))
                .lineLimit(3)
                .minimumScaleFactor(0.72)
            Text(book.author)
                .font(.shelfSong(19, relativeTo: .title3))
                .foregroundStyle(.secondary)
            Text(book.summary)
                .font(.shelfSong(16, relativeTo: .callout))
                .foregroundStyle(.secondary)
                .lineLimit(4)
        }
    }
}
