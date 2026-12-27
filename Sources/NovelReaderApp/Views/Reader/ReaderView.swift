import SwiftUI
import CoreText

struct ReaderView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var book: Book
    @State private var chapterIndex: Int
    @State private var showCatalog = false
    @State private var showStylePanel = false
    @State private var showDownload = false
    @State private var loadingChapterIDs: Set<UUID> = []
    @State private var contentLoadError: String?
    #if os(iOS)
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsHUD = false
    @State private var showsScrubber = false
    @State private var isScrubbing = false
    @State private var showCacheMenu = false
    @State private var hudInteractionToken = UUID()
    @State private var showsSidebar = true
    @State private var location: ReaderLocation
    #endif
    private let requestedChapter: Int?
    private var onClose: (() -> Void)?
    private var embedded: Bool
    #if os(macOS)
    @State private var catalogVisibility: NavigationSplitViewVisibility = .detailOnly
    #endif

    init(book: Book, initialChapterIndex: Int? = nil, onClose: (() -> Void)? = nil, embedded: Bool = false) {
        requestedChapter = initialChapterIndex
        self.onClose = onClose
        self.embedded = embedded
        _book = State(initialValue: book)
        let requestedIndex = initialChapterIndex ?? book.progress.chapterIndex
        let maxChapterIndex = max(book.chapters.count - 1, 0)
        _chapterIndex = State(initialValue: min(max(requestedIndex, 0), maxChapterIndex))
        #if os(iOS)
        let saved = book.progress.scrollOffset
        let anchor = requestedIndex == book.progress.chapterIndex && saved.isFinite ? Int(min(max(0, saved), Double(Int32.max))) : 0
        let initialLocation = ReaderLocation(anchor: anchor)
        if requestedIndex == book.progress.chapterIndex {
            initialLocation.fraction = min(1, max(0, book.progress.percentage * Double(book.chapters.count) - Double(requestedIndex)))
        }
        _location = State(initialValue: initialLocation)
        #endif
    }

    private var displayedBook: Book {
        store.books.first(where: { $0.id == book.id }) ?? book
    }

    private var chapter: Chapter? {
        let book = displayedBook
        guard book.chapters.indices.contains(chapterIndex) else { return nil }
        return book.chapters[chapterIndex]
    }

    var body: some View {
        #if os(iOS)
        Group {
            if displayedBook.format.requiresOriginalFile {
                // Measure before laying out either renderer. Extending the background alone
                // leaves the page fitted to the narrower space beside Duo's status column.
                GeometryReader { viewport in
                    let extend = ReaderViewportLayout.hasSideStatusArea(
                        size: viewport.size, insets: viewport.safeAreaInsets
                    )
                    readerBody
                        .ignoresSafeArea(.container, edges: extend ? .trailing : [])
                }
                .statusBarHidden(true)
                .persistentSystemOverlays(.hidden)
            } else {
                readerBody
            }
        }
        .modifier(LookupPresenter(dark: ["#161719", "#1B1D1F"].contains(store.readerTheme.backgroundHex.uppercased())))
        #else
        readerBody
        #endif
    }

    @ViewBuilder private var readerBody: some View {
        if displayedBook.format == .cbz {
            ComicReaderView(book: displayedBook, initialChapterIndex: requestedChapter) {
                if let onClose { onClose() } else { dismiss() }
            }
            .id(displayedBook.id)
        } else if displayedBook.format == .pdf {
            PDFReaderView(book: displayedBook, initialChapterIndex: requestedChapter) {
                if let onClose { onClose() } else { dismiss() }
            }
            .id(displayedBook.id)
        } else {
            textReader
        }
    }

    private var textReader: some View {
        #if os(iOS)
        NavigationStack {
            immersiveReader.toolbar(.hidden, for: .navigationBar)
        }
        .sheet(isPresented: $showCatalog) {
            NavigationStack { catalogList.toolbar { Button("完成") { showCatalog = false } } }
        }
        .sheet(isPresented: $showStylePanel, onDismiss: store.saveMetadata) { ReaderStylePanel() }
        .sheet(isPresented: $showDownload) { NovelDownloadSheet(book: displayedBook) }
        .readerHUDAutoHide(interaction: hudInteractionToken,
                           enabled: showsHUD && chapterHasContent && !isScrubbing && !showCatalog
                               && !showStylePanel && !showDownload && !showCacheMenu) {
            showsHUD = false
            showsScrubber = false
        }
        .onChange(of: chapterHasContent, initial: true) { _, hasContent in
            if !hasContent { showsHUD = true }
        }
        .task(id: chapter?.id) {
            let index = chapterIndex
            if displayedBook.progress.chapterIndex != index || displayedBook.status == .unread {
                store.updateProgress(bookID: book.id, chapterIndex: index,
                                     percentage: Double(index) / Double(max(1, displayedBook.chapters.count)))
            }
            await loadVisibleChapterIfNeeded()
            if !Task.isCancelled { await store.prefetchAdjacentChaptersIfNeeded(bookID: book.id, chapterIndex: index) }
        }
        .onDisappear { checkpoint() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { checkpoint() } }
        #else
        Group {
            if embedded {
                NavigationStack { readerDetail }
            } else {
                NavigationSplitView(columnVisibility: $catalogVisibility) {
                    catalogList
                        .navigationSplitViewColumnWidth(min: 200, ideal: 240, max: 320)
                } detail: {
                    readerDetail
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
        .sheet(isPresented: $showCatalog) {
            NavigationStack {
                catalogList
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { showCatalog = false } } }
            }
            .frame(width: 420, height: 540)
        }
        .onChange(of: chapterIndex) { _, newValue in
            updateReadingProgress(newValue)
        }
        .sheet(isPresented: $showStylePanel, onDismiss: store.saveMetadata) {
            ReaderStylePanel()
                .environmentObject(store)
        }
        #endif
    }

    private var catalogList: some View {
        let book = displayedBook
        return ScrollViewReader { proxy in
            List(book.chapters) { chapter in
                Button {
                    #if os(iOS)
                    jump(to: chapter.index)
                    #else
                    chapterIndex = chapter.index
                    #endif
                    showCatalog = false
                } label: {
                    HStack {
                        Text(chapter.title)
                            .foregroundStyle(.primary)
                            .fontWeight(chapterIndex == chapter.index ? .semibold : .regular)
                        Spacer(minLength: 8)
                        if chapterIndex == chapter.index {
                            Image(systemName: "checkmark")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .id(chapter.id)
                .accessibilityAddTraits(chapterIndex == chapter.index ? .isSelected : [])
                .listRowBackground(Color.clear)
            }
            .onAppear {
                if book.chapters.indices.contains(chapterIndex) {
                    proxy.scrollTo(book.chapters[chapterIndex].id, anchor: .center)
                }
            }
        }
        .navigationTitle("目录")
    }

    #if os(macOS)
    private var readerDetail: some View {
        let book = displayedBook
        return ZStack {
            Color(hex: store.readerTheme.backgroundHex)
                .ignoresSafeArea()

            if let chapter {
                ReaderChapterPage(
                    book: book,
                    chapter: chapter,
                    chapterIndex: chapterIndex,
                    readingPercentage: readingPercentage,
                    isLoadingContent: loadingChapterIDs.contains(chapter.id),
                    contentLoadError: contentLoadError,
                    retryAction: { Task { await loadVisibleChapterIfNeeded() } }
                )
                .environmentObject(store)
            } else {
                ReaderChapterEmptyState(format: book.format, missingCatalog: true, error: contentLoadError,
                                        retryAction: { Task { await loadVisibleChapterIfNeeded() } })
                    .padding(32)
            }
        }
        .safeAreaInset(edge: .bottom) {
            ReaderBottomBar(
                readingPercentage: readingPercentage,
                canMoveBack: chapterIndex > 0,
                canMoveForward: chapterIndex < book.chapters.count - 1,
                hasCatalog: !book.chapters.isEmpty,
                catalogAction: {
                    #if os(macOS)
                    if embedded { showCatalog = true } else { withAnimation {
                        catalogVisibility = catalogVisibility == .detailOnly ? .all : .detailOnly
                    } }
                    #else
                    showCatalog = true
                    #endif
                },
                previousAction: { moveChapter(-1) },
                nextAction: { moveChapter(1) },
                scrubAction: { value in
                    let maxIndex = max(book.chapters.count - 1, 0)
                    guard maxIndex > 0 else { return }
                    let targetIndex = min(max(Int((value * Double(maxIndex)).rounded()), 0), maxIndex)
                    guard targetIndex != chapterIndex else { return }
                    chapterIndex = targetIndex
                },
                styleAction: { showStylePanel = true },
                downloadAction: {
                    if book.novelIdentity != nil { showDownload = true }
                    else { store.cacheFollowingChapters(for: book, limit: 50) }
                },
                canDownload: book.novelIdentity != nil || canCacheFollowingChapters
            )
            .environmentObject(store)
        }
        .navigationTitle(book.title)
        .platformInlineNavigationTitle()
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button {
                    if let onClose { onClose() } else { dismiss() }
                } label: {
                    Label("关闭", systemImage: "xmark")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                HStack {
                    Menu {
                        Button { store.cacheFollowingChapters(for: book, limit: 50) } label: {
                            Label("缓存后续 50 章", systemImage: "arrow.down.to.line.compact")
                        }.disabled(!canCacheFollowingChapters)
                        if book.novelIdentity != nil {
                            Button { showDownload = true } label: { Label("下载整本 / 导出", systemImage: "square.and.arrow.down") }
                        }
                    } label: {
                        Label("下载与缓存", systemImage: "arrow.down.to.line")
                    }
                    .disabled(book.novelIdentity == nil && !canCacheFollowingChapters)

                    Button {
                        showStylePanel = true
                    } label: {
                        Label("样式", systemImage: "textformat.size")
                    }
                }
            }
        }
        .sheet(isPresented: $showDownload) { NovelDownloadSheet(book: displayedBook) }
        .task(id: chapter?.id) {
            updateReadingProgress(chapterIndex)
            await loadVisibleChapterIfNeeded()
        }
    }

    private func moveChapter(_ offset: Int) {
        let book = displayedBook
        let next = chapterIndex + offset
        guard book.chapters.indices.contains(next) else { return }
        chapterIndex = next
    }

    private func updateReadingProgress(_ newValue: Int) {
        let book = displayedBook
        let denominator = max(book.chapters.count - 1, 1)
        let percentage = Double(newValue) / Double(denominator)
        if book.progress.chapterIndex != newValue || book.status == .unread {
            store.updateProgress(bookID: book.id, chapterIndex: newValue, percentage: percentage)
        }
    }

    #endif

    @MainActor
    private func loadVisibleChapterIfNeeded() async {
        do { try store.hydrateIfNeeded(book.id) } catch { contentLoadError = error.localizedDescription; return }
        let book = displayedBook
        guard book.chapters.indices.contains(chapterIndex) else { return }
        let chapter = book.chapters[chapterIndex]
        guard !chapter.hasReaderText,
              store.canLoadReaderServerContent(for: book) else {
            contentLoadError = nil
            return
        }

        loadingChapterIDs.insert(chapter.id)
        contentLoadError = nil
        let didLoad = await store.loadChapterContentIfNeeded(bookID: book.id, chapterIndex: chapterIndex)
        loadingChapterIDs.remove(chapter.id)
        if !didLoad, self.chapter?.id == chapter.id {
            contentLoadError = store.activityMessage
        }
    }

    #if os(macOS)
    private var readingPercentage: Double {
        let book = displayedBook
        guard book.chapters.count > 1 else { return book.progress.percentage }
        return Double(chapterIndex) / Double(max(book.chapters.count - 1, 1))
    }

    #endif

    private var canCacheFollowingChapters: Bool {
        let book = displayedBook
        guard book.format == .web,
              book.novelIdentity != nil || book.isReaderServerBacked == true || book.chapters.contains(where: { $0.url != nil }) else {
            return false
        }
        let startIndex = min(chapterIndex + 1, book.chapters.count)
        return book.chapters.dropFirst(startIndex).contains { !$0.isDownloaded }
    }
}

#if os(macOS)
private struct ReaderChapterPage: View {
    @EnvironmentObject private var store: AppStore
    var book: Book
    var chapter: Chapter
    var chapterIndex: Int
    var readingPercentage: Double
    var isLoadingContent: Bool
    var contentLoadError: String?
    var retryAction: () -> Void

    var body: some View {
        GeometryReader { viewport in
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ReaderChapterHeader(book: book, chapterIndex: chapterIndex)
                    if isLoadingContent && !chapter.hasReaderText {
                        ReaderChapterLoadingView(title: "正在读取正文…")
                    } else if !chapter.hasReaderText {
                        ReaderChapterEmptyState(format: book.format, error: contentLoadError, retryAction: retryAction)
                    } else {
                        if let note = store.readerServerRecoveryNotes[chapter.id] {
                            Label(note, systemImage: "arrow.triangle.2.circlepath").font(.caption)
                        }
                        MacChapterText(document: ReaderTypographyEngine.shared.document(chapter: chapter, theme: store.readerTheme,
                            maxImageWidth: min(820, max(1, viewport.size.width - 112)), pageHeight: viewport.size.height))
                    }
                    ReaderChapterFooter(book: book, readingPercentage: readingPercentage)
                }
                .foregroundStyle(Color(hex: store.readerTheme.foregroundHex))
                .frame(maxWidth: 820, alignment: .leading).frame(maxWidth: .infinity)
                .padding(.horizontal, 56).padding(.vertical, 34)
            }.id(chapter.id)
        }
    }
}

private struct MacChapterText: NSViewRepresentable {
    @EnvironmentObject private var store: AppStore
    let document: ReaderDocument
    final class Coordinator { var documentID: UUID? }
    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSTextView {
        let text = LookupTextView()
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.selectedTextAttributes = [
            .backgroundColor: NSColor(srgbRed: 0.94, green: 0.82, blue: 0.61, alpha: 1),
            .foregroundColor: NSColor(srgbRed: 0.15, green: 0.12, blue: 0.10, alpha: 1)
        ]
        text.textContainer?.lineFragmentPadding = 0
        text.textContainer?.widthTracksTextView = true
        return text
    }
    func updateNSView(_ text: NSTextView, context: Context) {
        (text as? LookupTextView)?.presenter.dark = ["#161719", "#1B1D1F"].contains(store.readerTheme.backgroundHex.uppercased())
        guard context.coordinator.documentID != document.id else { return }
        context.coordinator.documentID = document.id
        text.textStorage?.setAttributedString(document.text)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSTextView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0, let container = nsView.textContainer,
              let manager = nsView.layoutManager else { return nil }
        container.containerSize = CGSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        manager.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(manager.usedRect(for: container).height))
    }
}
#endif

private struct ReaderChapterLoadingView: View {
    var title: String

    var body: some View {
        HStack(spacing: 12) {
            ProgressView()
            Text(title)
                .font(.body.weight(.medium))
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 24)
    }
}

enum ReaderEmptyCopy {
    static func guidance(format: BookFormat, missingCatalog: Bool) -> String {
        if format != .web {
            return "请检查原文件是否完整，再从书架重新导入这本书。"
        }
        return missingCatalog
            ? "请检查书源或阅读服务器的连接，再重新获取目录。"
            : "请检查书源或阅读服务器的连接，或从目录选择已缓存的章节。"
    }
}

private struct ReaderChapterEmptyState: View {
    let format: BookFormat
    var missingCatalog = false
    var error: String?
    var retryAction: () -> Void
    var catalogAction: (() -> Void)?
    var closeAction: (() -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(missingCatalog ? "暂无章节" : (error == nil ? "本章暂无正文" : "正文读取失败"),
                  systemImage: error == nil ? "book.closed" : "exclamationmark.triangle")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Text(error ?? ReaderEmptyCopy.guidance(format: format, missingCatalog: missingCatalog))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if error != nil {
                actionButton("重新读取", icon: "arrow.clockwise", action: retryAction)
            } else if let catalogAction {
                actionButton("选择其他章节", icon: "list.bullet", action: catalogAction)
            } else if let closeAction {
                actionButton("返回", icon: "chevron.backward", action: closeAction)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 12)
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .frame(minHeight: 44)
                .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 13))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#if os(macOS)
private struct ReaderChapterHeader: View {
    var book: Book
    var chapterIndex: Int

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                Text(book.title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(book.author)
                    .font(.caption2)
                    .foregroundStyle(.secondary.opacity(0.8))
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            StatusBadge(title: "\(chapterIndex + 1)/\(max(book.chapters.count, 1))", color: .secondary)
        }
        .padding(.bottom, 16)
    }
}

private struct ReaderBottomBar: View {
    @EnvironmentObject private var store: AppStore
    var readingPercentage: Double
    var canMoveBack: Bool
    var canMoveForward: Bool
    var hasCatalog: Bool
    var catalogAction: () -> Void
    var previousAction: () -> Void
    var nextAction: () -> Void
    var scrubAction: (Double) -> Void
    var styleAction: () -> Void
    var downloadAction: () -> Void
    var canDownload: Bool
    @State private var scrubPercentage = 0.0
    @State private var isScrubbing = false

    private var displayedPercentage: Double {
        isScrubbing ? scrubPercentage : readingPercentage
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button(action: previousAction) {
                    Image(systemName: "chevron.left")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("上一章")
                .disabled(!canMoveBack)

                Slider(
                    value: Binding(
                        get: { displayedPercentage },
                        set: { scrubPercentage = $0 }
                    ),
                    in: 0...1,
                    onEditingChanged: { editing in
                        if editing {
                            scrubPercentage = readingPercentage
                            isScrubbing = true
                        } else {
                            isScrubbing = false
                            scrubAction(scrubPercentage)
                        }
                    }
                )
                    .accessibilityLabel("章节进度")
                    .disabled(!canMoveBack && !canMoveForward)
                    .tint(Color(hex: store.readerTheme.foregroundHex).opacity(0.72))

                Button(action: nextAction) {
                    Image(systemName: "chevron.right")
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("下一章")
                .disabled(!canMoveForward)

                Text(displayedPercentage.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 42, alignment: .trailing)
            }

            HStack(spacing: 8) {
                readerToolButton(title: "目录", icon: "list.bullet", action: catalogAction)
                    .disabled(!hasCatalog)
                readerToolButton(title: "排版", icon: "textformat.size", action: styleAction)
                readerToolButton(title: "下载", icon: "arrow.down.to.line", action: downloadAction)
                    .disabled(!canDownload)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(.ultraThinMaterial)
        .onAppear {
            scrubPercentage = readingPercentage
        }
        .onChange(of: readingPercentage) { _, newValue in
            if !isScrubbing {
                scrubPercentage = newValue
            }
        }
    }

    private func readerToolButton(title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.medium))
            }
            .frame(maxWidth: .infinity)
            .frame(height: 46)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color(hex: store.readerTheme.foregroundHex).opacity(0.82))
        .background(Color.black.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

private struct ReaderChapterFooter: View {
    @EnvironmentObject private var store: AppStore
    var book: Book
    var readingPercentage: Double

    var body: some View {
        Divider()
            .padding(.top, 22)
        HStack {
            Text(book.title)
                .lineLimit(1)
            Spacer()
            Text(readingPercentage.formatted(.percent.precision(.fractionLength(0))))
                .monospacedDigit()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        ProgressView(value: readingPercentage)
            .tint(Color(hex: store.readerTheme.foregroundHex).opacity(0.75))
    }
}
#endif

#if os(iOS)
private extension ReaderView {
    var chapterHasContent: Bool { chapter?.hasReaderText == true }

    func chapterNotice(_ chapter: Chapter?, in layout: ReaderViewportLayout) -> some View {
        let currentBook = displayedBook
        let canChooseChapter = chapter != nil && currentBook.chapters.count > 1
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(chapter?.title ?? currentBook.title)
                    .font(.system(.title2, design: .serif, weight: .semibold))
                    .lineLimit(3)
                    .accessibilityAddTraits(.isHeader)
                if let chapter, loadingChapterIDs.contains(chapter.id) {
                    ReaderChapterLoadingView(title: "正在读取正文…")
                } else {
                    ReaderChapterEmptyState(format: currentBook.format, missingCatalog: chapter == nil,
                                            error: contentLoadError,
                                            retryAction: { Task { await loadVisibleChapterIfNeeded() } },
                                            catalogAction: canChooseChapter ? { showCatalog = true } : nil,
                                            closeAction: { if let onClose { onClose() } else { dismiss() } })
                }
            }
            .frame(maxWidth: 400, alignment: .leading)
            .padding(.horizontal, layout.horizontalMargin)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity, minHeight: layout.left.height)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: layout.left.width, height: layout.left.height)
        .background {
            if layout.wide && store.readerTheme.readingMode == .scroll {
                TwoFingerSidebarSurface { setSidebar($0) }
            }
        }
        .position(x: layout.left.midX, y: layout.left.midY)
    }

    var immersiveReader: some View {
        let currentBook = displayedBook
        let theme = store.readerTheme
        return GeometryReader { geo in
            let overlay = ReaderOverlayLayout(size: geo.size, trailingSafeArea: geo.safeAreaInsets.trailing,
                                              topSafeArea: geo.safeAreaInsets.top, bottomSafeArea: geo.safeAreaInsets.bottom)
            let readingSize = overlay.readingSize(showsHUD: showsHUD, showsScrubber: showsScrubber)
            let layout = ReaderViewportLayout(size: readingSize, divisions: geo.readerDivisions, mode: theme.readingMode,
                                              dualPage: theme.effectiveDualPageWhenUnfolded, showSidebar: showsSidebar,
                                              viewportWidth: geo.size.width)
            ZStack(alignment: .topLeading) {
                Color(hex: theme.backgroundHex).ignoresSafeArea()
                ZStack {
                    if let chapter {
                        if let sidebar = layout.sidebar {
                            HStack(spacing: 0) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text("章节速览").font(.headline).padding(.horizontal, 16)
                                    catalogList.listStyle(.plain).scrollContentBackground(.hidden)
                                }.padding(.vertical, 18)
                                Rectangle()
                                    .fill(.primary.opacity(0.08))
                                    .frame(width: 0.5)
                            }
                            .frame(width: sidebar.width, height: sidebar.height)
                            .position(x: sidebar.midX, y: sidebar.midY)
                            .transition(.move(edge: .leading).combined(with: .opacity))
                        }
                        if !chapter.hasReaderText {
                            chapterNotice(chapter, in: layout)
                        } else {
                            let session = location
                            let native = ReaderNativeContext(chapter: chapter, chapterCount: currentBook.chapters.count,
                                                             ink: UIColor(Color(hex: theme.foregroundHex)), location: session,
                                                             record: { anchor, fraction in
                                guard location === session, self.chapterIndex == chapter.index else { return }
                                session.anchor = anchor
                                session.fraction = fraction
                                store.updateProgress(bookID: currentBook.id, chapterIndex: chapter.index,
                                                     percentage: (Double(chapter.index) + fraction) / Double(max(1, currentBook.chapters.count)),
                                                     scrollOffset: Double(anchor))
                            }, turnChapter: { direction in
                                guard location === session else { return }
                                jump(to: chapter.index + direction, atEnd: direction < 0)
                            },
                                                             toggleHUD: { toggleHUD() },
                                                             setSidebar: layout.wide && theme.readingMode == .scroll ? { setSidebar($0) } : nil)
                            let neighbors = [chapterIndex + 1, chapterIndex - 1].compactMap { index -> Chapter? in
                                guard currentBook.chapters.indices.contains(index) else { return nil }
                                let adjacent = currentBook.chapters[index]
                                return adjacent.hasReaderText ? adjacent : nil
                            }
                            PreparedChapterView(theme: theme, layout: layout, native: native, neighbors: neighbors)
                                .id(chapter.id)
                        }
                    } else {
                        chapterNotice(nil, in: layout)
                    }
                }
                .frame(width: readingSize.width, height: readingSize.height)
                .clipped()
                if showsHUD {
                    ReaderOverlayViews(layout: overlay, title: currentBook.title, index: chapterIndex,
                                       count: currentBook.chapters.count, isPDF: false,
                                       itemTitle: { currentBook.chapters.indices.contains($0) ? currentBook.chapters[$0].title : "" },
                                       mode: theme.readingMode, showsScrubber: $showsScrubber, isScrubbing: $isScrubbing,
                                       interact: resetHUDTimer, close: { if let onClose { onClose() } else { dismiss() } },
                                       catalog: { showCatalog = true }, toggleMode: toggleMode, style: { showStylePanel = true },
                                       jump: { jump(to: $0) }, toggleSidebar: layout.wide && theme.readingMode == .scroll ? {
                                           setSidebar(!showsSidebar)
                                       } : nil, sidebarIsOpen: showsSidebar,
                                       showsCacheMenu: $showCacheMenu,
                                       cache: canCacheFollowingChapters ? { store.cacheFollowingChapters(for: currentBook, limit: 50) } : nil,
                                       download: currentBook.novelIdentity != nil ? { showDownload = true } : nil,
                                       hasCatalog: !currentBook.chapters.isEmpty,
                                       chapterFraction: { location.fraction })
                }
            }
            .ignoresSafeArea(.container, edges: overlay.usesSystemRail ? .trailing : [])
            .foregroundStyle(Color(hex: theme.foregroundHex))
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if showsHUD, let id = chapter?.id, let note = store.readerServerRecoveryNotes[id] {
                Text(note).font(.caption).padding(8).background(.thinMaterial, in: Capsule())
            }
        }
        .preferredColorScheme(theme.backgroundHex.uppercased() == "#161719" || theme.backgroundHex.uppercased() == "#1B1D1F" ? .dark : .light)
    }

    func jump(to index: Int, atEnd: Bool = false) {
        guard displayedBook.chapters.indices.contains(index), chapterIndex != index else { return }
        resetHUDTimer()
        location.capture?()
        store.commitReadingProgress(bookID: book.id)
        location = ReaderLocation(anchor: atEnd ? Int.max : 0)
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { chapterIndex = index }
        showCatalog = false
    }

    func resetHUDTimer() {
        hudInteractionToken = UUID()
    }

    func toggleHUD() {
        location.capture?()
        resetHUDTimer()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            showsHUD.toggle()
            if !showsHUD { showsScrubber = false }
        }
    }

    func toggleMode() {
        location.capture?()
        store.readerTheme.readingMode = store.readerTheme.readingMode == .paged ? .scroll : .paged
        store.saveMetadata()
    }

    func setSidebar(_ visible: Bool) {
        guard showsSidebar != visible else { return }
        location.capture?()
        if showsHUD { resetHUDTimer() }
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.22)) {
            showsSidebar = visible
        }
    }

    func checkpoint() {
        location.capture?()
        store.commitReadingProgress(bookID: book.id)
        Task {
            do { try await store.flushScheduledSave() }
            catch { store.activityMessage = "保存失败：\(error.localizedDescription)" }
        }
    }
}

private struct PreparedChapterView: View {
    let theme: ReaderTheme
    let layout: ReaderViewportLayout
    let native: ReaderNativeContext
    let neighbors: [Chapter]
    private struct Request: Equatable {
        var chapter: Chapter
        var typography: ReaderTypographyKey
        var mode: ReaderReadingMode
        var layout: ReaderViewportLayout
    }
    private struct Output: Sendable {
        var layout: ReaderViewportLayout
        var document: ReaderDocument
        var pagination: ReaderPagination?
    }
    @State private var output: Output?
    var body: some View {
        let request = request(for: native.chapter)
        let adjacentRequests = neighbors.map(self.request(for:))
        Group {
            if let output, let pagination = output.pagination, !pagination.pages.isEmpty {
                NativeReaderPagedView(layout: output.layout, pagination: pagination, context: native, document: output.document)
            } else if let output {
                NativeReaderScrollView(document: output.document, layout: output.layout, context: native)
                    .frame(width: output.layout.left.width, height: output.layout.left.height)
                    .position(x: output.layout.left.midX, y: output.layout.left.midY)
            } else {
                ProgressView().accessibilityLabel("正在排版")
            }
        }
        .task(id: request) {
            let prepared = await Self.prepare(request, theme: theme, priority: .userInitiated)
            guard !Task.isCancelled else { return }
            // Sample the outgoing native viewport while it is still mounted. In particular,
            // a scroll in progress may not have delivered a deceleration checkpoint yet.
            if output != nil { native.location.capture?() }
            output = prepared
        }
        .task(id: adjacentRequests) {
            // Wait until a drag or a series of font changes settles before warming neighbors.
            guard !adjacentRequests.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(350))
            for next in adjacentRequests {
                guard !Task.isCancelled else { return }
                _ = await Self.prepare(next, theme: theme, priority: .utility)
            }
        }
    }

    private func request(for chapter: Chapter) -> Request {
        Request(chapter: chapter, typography: ReaderTypographyKey(theme), mode: theme.readingMode, layout: layout)
    }

    private static func prepare(_ request: Request, theme: ReaderTheme, priority: TaskPriority) async -> Output {
        let worker = Task.detached(priority: priority) {
            let document = ReaderTypographyEngine.shared.document(chapter: request.chapter, theme: theme,
                                                                  maxImageWidth: request.layout.contentSize.width,
                                                                  pageHeight: request.layout.contentSize.height)
            let pages = request.mode == .paged ? ReaderPaginator.shared.paginate(document, pageSize: request.layout.contentSize) : nil
            return Output(layout: request.layout, document: document, pagination: pages)
        }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }
}
#endif
