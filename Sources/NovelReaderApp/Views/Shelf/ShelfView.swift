import SwiftUI
import UniformTypeIdentifiers

struct ShelfView: View {
    @EnvironmentObject private var store: AppStore
    @AppStorage("YuanYue.shelf.selectedBook") private var selectedBookID = ""
    @State private var searchText = ""
    @State private var statusFilter: ReadingStatus?
    @State private var showSearch = false
    @State private var isImporterPresented = false
    @State private var detailBook: Book?
    @State private var readerBook: Book?
    @State private var deleteCandidate: Book?
    @State private var importError: String?
    @State private var isImportingComic = false

    private static let importTypes: [UTType] = [
        .pdf, .plainText, UTType(filenameExtension: "epub") ?? .data, .zip,
        UTType(filenameExtension: "cbz") ?? UTType(importedAs: "com.cyberzen.reader.cbz", conformingTo: .zip)
    ]

    private var filteredBooks: [Book] {
        guard !searchText.isEmpty else { return store.books }
        return store.books.filter { book in
            book.title.localizedCaseInsensitiveContains(searchText) || book.author.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        GeometryReader { geometry in
            #if os(macOS)
            let inlineReader = geometry.size.width >= 900
            #else
            let inlineReader = false
            #endif
            HStack(spacing: 0) {
                library
                    .frame(maxWidth: inlineReader && readerBook != nil ? 420 : .infinity)
                if inlineReader, let readerBook {
                    Divider()
                    ReaderView(book: readerBook, onClose: { self.readerBook = nil }, embedded: true)
                        .id(readerBook.id)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            #if os(macOS)
            .sheet(item: readerBinding(inline: inlineReader)) { book in
                ReaderView(book: book).frame(minWidth: 620, minHeight: 650)
            }
            #else
            .fullScreenCover(item: readerBinding(inline: inlineReader)) { book in ReaderView(book: book) }
            #endif
        }
        .sheet(item: $detailBook) { BookDetailView(book: $0) }
        .confirmationDialog("从书架删除这本书？", isPresented: Binding(get: { deleteCandidate != nil }, set: { if !$0 { deleteCandidate = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let book = deleteCandidate { store.deleteBook(book); if readerBook?.id == book.id { readerBook = nil } }
                deleteCandidate = nil
            }
        }
        .alert("导入失败", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
            Button("重新选择") { importError = nil; isImporterPresented = true }
            Button("取消", role: .cancel) { importError = nil }
        } message: { Text(importError ?? "") }
        .disabled(isImportingComic)
        .overlay {
            if isImportingComic {
                ProgressView("正在导入漫画…")
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
        }
        .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: Self.importTypes) { result in
            do {
                let url = try result.get()
                isImportingComic = BookFormat.localFileFormat(for: url) == .cbz
                Task { @MainActor in
                    defer { isImportingComic = false }
                    importError = await store.importSelectedFile(url)
                }
            } catch CocoaError.userCancelled { return }
            catch { importError = error.localizedDescription }
        }
        .onAppear { restoreSelection() }
        .onChange(of: store.isLibraryLoading) { _, _ in restoreSelection() }
        .onChange(of: store.books.map(\.id)) { _, _ in restoreSelection() }
        .onChange(of: store.selectedBook?.id) { _, _ in
            guard let book = store.selectedBook else { return }
            searchText = ""
            statusFilter = ShelfIndex.filterAfterImport(statusFilter, book: book)
            selectedBookID = book.id.uuidString
        }
    }

    private func readerBinding(inline: Bool) -> Binding<Book?> {
        Binding(get: { inline ? nil : readerBook }, set: { readerBook = $0 })
    }

    private var library: some View {
        NavigationStack {
            shelfContent
            .background(SpineShelf.paper.ignoresSafeArea())
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("")
            #else
            .navigationTitle("书架")
            #endif
            .platformInlineNavigationTitle()
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    if !store.books.isEmpty || showSearch {
                        Button { showSearch.toggle(); if !showSearch { searchText = "" } } label: { Image(systemName: "magnifyingglass") }
                            .accessibilityLabel(showSearch ? "收起搜索" : "搜索书架").help("搜索书架")
                    }
                    Button { isImporterPresented = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("导入书籍").help("导入书籍")
                }
            }
        }
    }

    private var shelfContent: some View {
        VStack(spacing: 0) {
            if showSearch {
                PremiumSearchField(placeholder: "书名或作者", text: $searchText)
                    .font(.shelfSong(16, relativeTo: .body))
                    .padding(.horizontal, 16).padding(.vertical, 8)
            }
            if store.isLibraryLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.books.isEmpty {
                EmptyShelf { isImporterPresented = true }
            } else if filteredBooks.isEmpty {
                ContentUnavailableView {
                    Label("没有匹配的书", systemImage: "magnifyingglass")
                        .font(.shelfSong(21, relativeTo: .title2))
                } description: {
                    Text("试试更短的书名，或改用作者名搜索。")
                } actions: {
                    Button("清除搜索") { searchText = "" }.frame(minHeight: 44)
                }.frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                SpineShelf(books: filteredBooks, selectedID: $selectedBookID, status: $statusFilter,
                           read: openReader, details: { detailBook = $0 }, delete: { deleteCandidate = $0 })
            }
        }
    }

    private func openReader(_ book: Book) {
        selectedBookID = book.id.uuidString
        readerBook = book
    }

    private func restoreSelection() {
        guard !store.isLibraryLoading else { return }
        guard !store.books.contains(where: { $0.id.uuidString == selectedBookID }) else { return }
        selectedBookID = store.books.max(by: { $0.updatedAt < $1.updatedAt })?.id.uuidString ?? ""
    }
}

struct ShelfSynopsis {
    let tags: [String]
    let body: String

    init(_ raw: String) {
        let margins = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{200b}\u{200e}\u{feff}"))
        var text = raw.trimmingCharacters(in: margins)
        func strip(_ words: [String]) -> Bool {
            guard let prefix = words.first(where: { text.hasPrefix($0) }) else { return false }
            text = String(text.dropFirst(prefix.count)).trimmingCharacters(in: margins)
            return true
        }
        let tagIcon = strip(["🏷️", "🏷"])
        let tagLabel = strip(["标签：", "标签:"])
        let introMarkers = ["🔖", "🧨", "简介：", "简介:"]
        var keywords: [String] = []
        if tagIcon || tagLabel {
            let lineEnd = text.firstIndex(where: \.isNewline) ?? text.endIndex
            let end = introMarkers.compactMap { text[..<lineEnd].range(of: $0)?.lowerBound }.min() ?? lineEnd
            let tokens = text[..<end].split { $0.isWhitespace || "，,、|/；;".contains($0) }
            for tag in tokens.map(String.init) where !keywords.contains(tag) {
                keywords.append(tag)
                if keywords.count == 3 { break }
            }
            text = String(text[end...]).trimmingCharacters(in: margins)
        }
        _ = strip(["🔖", "🧨"])
        _ = strip(["简介：", "简介:"])
        tags = keywords
        body = text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

struct ShelfViewport: Equatable {
    let gallery: CGRect
    let details: CGRect
    let stackedPanes: Bool
    let filterGap: CGFloat

    init(size: CGSize, divisions: [CGRect] = [], preferredDetailsHeight: CGFloat = 256) {
        let bounds = CGRect(origin: .zero, size: size)
        let division = divisions.map { $0.intersection(bounds) }.first {
            !$0.isNull && !$0.isEmpty &&
            (($0.height >= size.height * 0.7 && $0.minX > 100 && size.width - $0.maxX > 100) ||
             ($0.width >= size.width * 0.7 && $0.minY > 100 && size.height - $0.maxY > 100))
        }
        if let division, division.height > division.width {
            gallery = CGRect(x: 0, y: 0, width: division.minX - 12, height: size.height)
            details = CGRect(x: division.maxX + 16, y: 0,
                             width: max(1, size.width - division.maxX - 32), height: size.height)
            stackedPanes = false
            filterGap = 14
        } else if let division {
            gallery = CGRect(x: 0, y: 0, width: size.width, height: division.minY - 12)
            details = CGRect(x: 24, y: division.maxY + 12,
                             width: max(1, size.width - 48), height: max(1, size.height - division.maxY - 12))
            stackedPanes = true
            filterGap = 0
        } else if size.width >= 760 || (size.width >= 520 && size.height < 430) {
            let split = (size.width * (size.width < 760 ? 0.5 : 0.46)).rounded()
            gallery = CGRect(x: 0, y: 0, width: split, height: size.height)
            details = CGRect(x: split + 8, y: 0, width: size.width - split - 24, height: size.height)
            stackedPanes = false
            filterGap = 14
        } else {
            // Keep the row stable across book changes. Only spend spare height on
            // spacing, so a keyboard or larger type can reclaim the whole panel.
            let galleryHeight = min(size.height * 0.50, 440)
            let spare = max(0, size.height - galleryHeight - preferredDetailsHeight)
            let extra = size.width < 520 && size.height > size.width ? min(spare, size.height * 0.10) : 0
            filterGap = min(16, extra * 0.3)
            gallery = CGRect(x: 0, y: extra - filterGap, width: size.width, height: galleryHeight + filterGap)
            details = CGRect(x: 20, y: gallery.maxY,
                             width: max(1, size.width - 40), height: max(1, size.height - gallery.maxY))
            stackedPanes = true
        }
    }
}

enum ShelfIndex {
    static func filterAfterImport(_ status: ReadingStatus?, book: Book) -> ReadingStatus? {
        status == book.status ? status : nil
    }

    static func wrapped(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return (index % count + count) % count
    }

    static func slots(count: Int, selected: Int, limit: Int = 7) -> [(index: Int, offset: Int)] {
        guard count > 0 else { return [] }
        let visible = min(count, max(1, limit))
        let first = -(visible - 1) / 2
        return (first..<(first + visible)).map { (wrapped(selected + $0, count: count), $0) }
    }

    static func distance(_ index: Double, from position: Double, count: Int) -> Double {
        guard count > 0 else { return 0 }
        let period = Double(count)
        var delta = (index - position).truncatingRemainder(dividingBy: period)
        if delta > period / 2 { delta -= period }
        if delta < -period / 2 { delta += period }
        return delta
    }
}

extension Book {
    var pagePositionTitle: String? {
        guard format.requiresOriginalFile, progress.scrollOffset.isFinite,
              let page = Int(exactly: max(0, progress.scrollOffset.rounded(.down))),
              page < Int.max else { return nil }
        return "第 \(page + 1) 页"
    }

    var isFullyAvailableOffline: Bool {
        if format.requiresOriginalFile {
            guard let url = resolvedLocalURL else { return false }
            return FileManager.default.fileExists(atPath: url.path)
        }
        return !chapters.isEmpty && chapters.allSatisfy { $0.isDownloaded && !$0.localText.isEmpty }
    }
}
