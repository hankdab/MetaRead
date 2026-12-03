import SwiftUI
import UniformTypeIdentifiers

struct ShelfView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("YuanYue.shelf.selectedBook") private var selectedBookID = ""
    @State private var searchText = ""
    @State private var showSearch = false
    @State private var isImporterPresented = false
    @State private var detailBook: Book?
    @State private var readerBook: Book?
    @State private var deleteCandidate: Book?
    @State private var importError: String?

    private var filteredBooks: [Book] {
        store.books.filter { book in
            searchText.isEmpty || book.title.localizedCaseInsensitiveContains(searchText) || book.author.localizedCaseInsensitiveContains(searchText)
        }
    }

    private var selectedIndex: Int {
        filteredBooks.firstIndex { $0.id.uuidString == selectedBookID } ?? 0
    }

    var body: some View {
        GeometryReader { geometry in
            #if os(macOS)
            let inlineReader = geometry.size.width >= 900
            #else
            let inlineReader = false
            #endif
            HStack(spacing: 0) {
                library(width: inlineReader && readerBook != nil ? 390 : geometry.size.width)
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
            Button("好") { importError = nil }
        } message: { Text(importError ?? "") }
        .fileImporter(isPresented: $isImporterPresented, allowedContentTypes: [.pdf, .plainText, UTType(filenameExtension: "epub") ?? .data]) { result in
            do {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                store.importLocalFile(url)
            } catch { importError = error.localizedDescription }
        }
        .onAppear { restoreSelection() }
        .onChange(of: store.books.map(\.id)) { _, _ in restoreSelection() }
    }

    private func readerBinding(inline: Bool) -> Binding<Book?> {
        Binding(get: { inline ? nil : readerBook }, set: { readerBook = $0 })
    }

    private func library(width: CGFloat) -> some View {
        NavigationStack {
            Group {
            #if os(iOS)
                arcLibrary
            #else
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if showSearch { PremiumSearchField(placeholder: "书名或作者", text: $searchText) }
                    if store.isLibraryLoading {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 250)
                    } else if filteredBooks.isEmpty {
                        ContentUnavailableView(store.books.isEmpty ? "书架是空的" : "没有匹配书籍", systemImage: "books.vertical")
                            .frame(minHeight: 300)
                    } else {
                        let book = filteredBooks[selectedIndex]
                        ShelfSelectedBook(book: book, width: min(width - 40, 700), read: { readerBook = book }) {
                            bookMenu(book)
                        }
                        .id(book.id)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 10)))

                        BookRingView(books: filteredBooks, selection: selectedIndex, select: selectBook, read: { readerBook = $0 }) { book in
                            bookMenu(book)
                        }
                        .frame(height: 270)
                        HStack {
                            ringArrow("chevron.left", label: "上一本", offset: -1)
                            Spacer()
                            Text("\(selectedIndex + 1) / \(filteredBooks.count)")
                                .font(.subheadline.monospacedDigit()).foregroundStyle(AppTheme.mutedInk)
                                .accessibilityLabel("第 \(selectedIndex + 1) 本，共 \(filteredBooks.count) 本")
                            Spacer()
                            ringArrow("chevron.right", label: "下一本", offset: 1)
                        }
                        .padding(.horizontal, width < 600 ? 32 : 96)
                    }
                }
                .frame(maxWidth: 700)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }
            #endif
            }
            .background(AppTheme.background)
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("")
            #else
            .navigationTitle("书架")
            #endif
            .platformInlineNavigationTitle()
            .toolbar {
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { showSearch.toggle(); if !showSearch { searchText = "" } } label: { Image(systemName: "magnifyingglass") }
                        .accessibilityLabel("搜索书架").help("搜索书架")
                    Button { isImporterPresented = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("导入书籍").help("导入书籍")
                }
            }
        }
    }

    private var arcLibrary: some View {
        VStack(spacing: 0) {
            if showSearch {
                PremiumSearchField(placeholder: "书名或作者", text: $searchText)
                    .padding(.horizontal, 16).padding(.vertical, 8)
            }
            if store.isLibraryLoading {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredBooks.isEmpty {
                ContentUnavailableView {
                    Label(store.books.isEmpty ? "书架是空的" : "没有匹配书籍", systemImage: "books.vertical")
                } actions: {
                    if !searchText.isEmpty { Button("清除搜索") { searchText = "" } }
                }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ShelfArcContent(books: filteredBooks, selection: selectedIndex, select: selectBook,
                                read: { readerBook = $0 }, actions: bookMenu)
            }
        }
    }

    private func restoreSelection() {
        guard !store.books.contains(where: { $0.id.uuidString == selectedBookID }) else { return }
        selectedBookID = store.books.max(by: { $0.updatedAt < $1.updatedAt })?.id.uuidString ?? ""
    }

    private func selectBook(_ index: Int) {
        guard filteredBooks.indices.contains(index) else { return }
        #if os(iOS)
        selectedBookID = filteredBooks[index].id.uuidString
        #else
        withAnimation(reduceMotion ? nil : BookRingLayout.animation) {
            selectedBookID = filteredBooks[index].id.uuidString
        }
        #endif
    }

    private func ringArrow(_ icon: String, label: String, offset: Int) -> some View {
        Button { selectBook(BookRingLayout.wrapped(selectedIndex + offset, count: filteredBooks.count)) } label: {
            Image(systemName: icon).font(.system(size: 16, weight: .medium))
                .frame(width: 44, height: 44).background(AppTheme.ink.opacity(0.06), in: Circle())
        }
        .buttonStyle(.plain).foregroundStyle(AppTheme.ink)
        .disabled(filteredBooks.count < 2)
        .accessibilityLabel(label).help(label)
    }

    @ViewBuilder private func bookMenu(_ book: Book) -> some View {
        Button { readerBook = book } label: { Label("阅读", systemImage: "book") }
        Button { detailBook = book } label: { Label("详情与下载", systemImage: "info.circle") }
        Button(role: .destructive) { deleteCandidate = book } label: { Label("删除", systemImage: "trash") }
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

struct ShelfSelectedBook<Actions: View>: View {
    var book: Book
    var width: CGFloat
    var read: () -> Void
    var showsCover = true
    var centered = false
    var compactVertical = false
    @State private var showSynopsis = false
    @ViewBuilder var actions: () -> Actions

    private var synopsis: String {
        book.summary.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    @ViewBuilder var body: some View {
        if compactVertical { compactDetails } else { regularDetails }
    }

    private var compactDetails: some View {
        let info = ShelfSynopsis(book.summary)
        let chapter = book.chapters.indices.contains(book.progress.chapterIndex)
            ? book.chapters[book.progress.chapterIndex].title : "尚未读取"
        let percent = min(1, max(0, book.progress.percentage))
        let spacious = !centered && width >= 300
        return VStack(alignment: centered ? .center : .leading, spacing: spacious ? 13 : 8) {
            Text(book.title)
                .font(.system(size: width < 240 ? 19 : (spacious ? 26 : 22), weight: .semibold, design: .serif))
                .multilineTextAlignment(centered ? .center : .leading).lineLimit(2)
            Text([book.author, chapter].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(spacious ? .callout : .subheadline).foregroundStyle(AppTheme.mutedInk).lineLimit(1)
            HStack(spacing: 8) {
                ProgressView(value: percent).frame(maxWidth: width < 240 ? 132 : (spacious ? 260 : 188)).tint(AppTheme.ink)
                Text(percent.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit()).foregroundStyle(AppTheme.mutedInk)
            }
            if !info.tags.isEmpty {
                HStack(spacing: 6) {
                    ForEach(info.tags, id: \.self) { tag in
                        SmallStatusChip(title: tag, tint: AppTheme.mutedInk).lineLimit(1)
                    }
                }
            }
            Button { showSynopsis = true } label: {
                Text(info.body.isEmpty ? "暂无简介" : info.body)
                    .font(.system(size: spacious ? 15.5 : 14))
                    .lineSpacing(spacious ? 6.5 : 4.5)
                    .lineLimit(width < 240 ? 3 : (spacious ? 8 : 4))
                    .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(info.body.isEmpty ? AppTheme.mutedInk : AppTheme.ink.opacity(0.86))
            }
            .buttonStyle(.plain).disabled(info.body.isEmpty)
            .accessibilityHint("显示完整简介")
            .padding(.top, spacious ? 2 : 0)
            HStack(spacing: 10) {
                Button(action: read) {
                    Label(book.status == .unread ? "开始阅读" : "继续阅读", systemImage: "book")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .frame(minWidth: width < 240 ? 124 : (spacious ? 180 : 164), minHeight: spacious ? 46 : 44)
                        .background(AppTheme.ink, in: Capsule())
                }.buttonStyle(.plain)
                Menu(content: actions) {
                    Image(systemName: "ellipsis").frame(width: spacious ? 46 : 44, height: spacious ? 46 : 44)
                        .background(AppTheme.surface, in: Circle())
                }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel("书籍操作")
            }.padding(.top, spacious ? 8 : 4)
            if book.isFullyAvailableOffline {
                Label("已离线", systemImage: "checkmark.circle").font(.caption).foregroundStyle(AppTheme.mutedInk)
            }
        }
        .foregroundStyle(AppTheme.ink)
        .sheet(isPresented: $showSynopsis) {
            NavigationStack {
                ScrollView { Text(info.body).frame(maxWidth: .infinity, alignment: .leading).padding() }
                    .navigationTitle(book.title).platformInlineNavigationTitle()
                    .toolbar { Button("完成") { showSynopsis = false } }
            }
        }
    }

    private var regularDetails: some View {
        HStack(alignment: .top, spacing: 20) {
            if showsCover {
            Button(action: read) {
                BookCoverView(book: book)
                    .frame(width: min(160, max(100, width * 0.34)))
            }
            .buttonStyle(.plain).accessibilityLabel("阅读\(book.title)")
            }

            VStack(alignment: centered ? .center : .leading, spacing: 9) {
                Text(book.title).font(.system(size: 23, weight: .semibold, design: .serif))
                    .lineLimit(2, reservesSpace: true).fixedSize(horizontal: false, vertical: true)
                Text(book.author).font(.subheadline).foregroundStyle(AppTheme.mutedInk)
                    .lineLimit(1, reservesSpace: true)
                Text(book.chapters.indices.contains(book.progress.chapterIndex) ? book.chapters[book.progress.chapterIndex].title : "尚未读取")
                    .font(.caption).lineLimit(1, reservesSpace: true).padding(.top, 3)
                HStack(spacing: 8) {
                    ProgressView(value: min(1, max(0, book.progress.percentage))).tint(AppTheme.ink)
                    Text(book.progress.percentage.formatted(.percent.precision(.fractionLength(0))))
                        .font(.caption.monospacedDigit()).foregroundStyle(AppTheme.mutedInk)
                }
                Text(synopsis.isEmpty ? "暂无简介" : synopsis)
                    .font(.system(size: centered ? 15 : 13)).lineSpacing(3)
                    .lineLimit(centered ? 4 : 3, reservesSpace: true)
                    .frame(height: centered ? 88 : 60, alignment: centered ? .top : .topLeading).padding(.top, 4)
                HStack(spacing: 8) {
                    Button(action: read) {
                        ViewThatFits(in: .horizontal) {
                            Label(book.status == .unread ? "开始阅读" : "继续阅读", systemImage: "book")
                                .font(.subheadline.weight(.semibold)).fixedSize()
                            Image(systemName: "book").frame(width: 44)
                        }
                        .frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(book.status == .unread ? "开始阅读" : "继续阅读")
                    if !centered { Spacer(minLength: 0) }
                    Menu(content: actions) {
                        Image(systemName: "ellipsis").frame(width: 44, height: 44)
                    }
                    .menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("书籍操作").help("书籍操作")
                }
                Label("全部已缓存", systemImage: "checkmark.circle.fill")
                    .font(.caption2).foregroundStyle(AppTheme.mutedInk)
                    .opacity(book.isFullyAvailableOffline ? 1 : 0)
                    .accessibilityHidden(!book.isFullyAvailableOffline)
            }
            .multilineTextAlignment(centered ? .center : .leading)
            .frame(maxWidth: .infinity, alignment: centered ? .center : .leading)
        }
        .foregroundStyle(AppTheme.ink)
    }
}

struct BookArcLayout {
    static let tilt = -8.0
    static let settle = Animation.spring(response: 0.44, dampingFraction: 0.86)
    let size: CGSize
    var separatePane = false
    var topCentered = false
    var bookCount = 5

    var visibleCount: Int { min(topCentered ? 10 : (separatePane ? 7 : 5), max(1, bookCount)) }
    var angularStep: Double {
        guard visibleCount > 1 else { return 0 }
        let extent = topCentered
            ? (visibleCount <= 5 ? 0.42 : 0.48 + Double(visibleCount - 5) * 0.056)
            : (visibleCount <= 5 ? 0.58 : 0.64)
        return .pi * extent / Double(visibleCount - 1)
    }
    private static let radians = abs(tilt) * .pi / 180
    private static let halfW = (cos(radians) + 1.5 * sin(radians)) / 2
    private static let halfH = (sin(radians) + 1.5 * cos(radians)) / 2
    private var lastAngle: Double { Double(visibleCount / 2) * angularStep }
    private var extractionRatio: Double { bookCount < 2 ? 0 : (topCentered ? 0.28 : (separatePane ? 0.26 : 0.24)) }

    // Fit the entire rotated envelope, including the selected book's protrusion.
    private var metrics: (radius: CGFloat, cover: CGFloat) {
        let w = size.width, h = size.height
        if topCentered {
            let r = min(max(120, min(h * (visibleCount > 5 ? 0.66 : (visibleCount == 1 ? 0.52 : 0.58)), w * 0.42)), h * 0.8, w * 0.47)
            let base = visibleCount == 1
                ? min(160, max(100, r * 0.68))
                : (visibleCount > 5 ? min(114, max(76, r * 0.37)) : min(148, max(96, r * 0.50)))
            let width = min(base, (w / 2 - 8 - r * sin(lastAngle)) / Self.halfW,
                            (r * cos(lastAngle) - 4) / Self.halfH,
                            (h - r - 4) / (Self.halfH + extractionRatio))
            return (r, max(0, width))
        }
        if separatePane && visibleCount == 1 {
            let maxW = max(0, (w - 32) / (2 * Self.halfW))
            let maxH = max(0, (h - 32) / (2 * Self.halfH))
            let c = min(210, maxW, maxH, max(120, min(w * 0.52, h * 0.44)))
            let r = max(c * Self.halfW + 12, w * 0.50)
            return (r, c)
        }
        let r = separatePane ? max(120, min(h * 0.40, w * 0.68)) : max(92, min(h * 0.28, w * 0.36))
        let c = separatePane ? min(168, max(82, r * (visibleCount > 5 ? 0.48 : 0.58))) : min(90, max(58, r * 0.60))
        let right = r + c * (Self.halfW + extractionRatio)
        let shift = c * Self.halfW - r * cos(lastAngle)
        let budget = separatePane ? w - 8 : w - max(188, w * 0.55) - 32
        let scale = max(0, min(1, budget / right, (budget - 12) / max(1, right + shift),
                               (h / 2 - 4) / (r * sin(min(.pi / 2, lastAngle)) + c * Self.halfH)))
        return (r * scale, c * scale)
    }

    var radius: CGFloat { metrics.radius }
    var coverWidth: CGFloat { metrics.cover }
    var tiltedHalfWidth: CGFloat { coverWidth * Self.halfW }
    var tiltedHalfHeight: CGFloat { coverWidth * Self.halfH }
    var extraction: CGFloat { coverWidth * extractionRatio }
    var origin: CGPoint {
        topCentered ? CGPoint(x: size.width / 2, y: 0)
            : CGPoint(x: max(0, tiltedHalfWidth + 12 - radius * cos(lastAngle)), y: size.height / 2)
    }
    var detailsLeading: CGFloat { origin.x + radius + extraction + tiltedHalfWidth + 16 }

    func prominence(_ relative: Double) -> Double { pow(max(0, 1 - abs(relative) * 2), 2) }
    func depthFalloff(_ relative: Double) -> Double { pow(max(0, 1 - abs(relative) / 1.8), 1.5) }

    func center(relative: Double, extracted: Bool = true) -> CGPoint {
        let angle = relative * angularStep
        let outward = radius * cos(angle) + (extracted ? extraction * prominence(relative) : 0)
        let along = radius * sin(angle)
        return CGPoint(x: origin.x + (topCentered ? along : outward), y: origin.y + (topCentered ? outward : along))
    }

    func dragSteps(from start: CGPoint, to end: CGPoint) -> Double {
        guard angularStep > 0 else { return 0 }
        func angle(_ p: CGPoint) -> Double {
            let x = p.x - origin.x, y = p.y - origin.y
            return topCentered ? atan2(x, max(24, y)) : atan2(y, max(24, x))
        }
        return max(-2.5, min(2.5, (angle(end) - angle(start)) / angularStep))
    }
}

struct ShelfArcViewport: Equatable {
    let bookCount: Int
    let wheel: CGRect
    let details: CGRect
    let separatePane: Bool
    let stackedPanes: Bool

    init(size: CGSize, divisions: [CGRect] = [], bookCount: Int = 5) {
        self.bookCount = bookCount
        let bounds = CGRect(origin: .zero, size: size)
        let division = divisions.map { $0.intersection(bounds) }.first {
            !$0.isNull && !$0.isEmpty &&
            (($0.height >= size.height * 0.7 && $0.minX > 100 && size.width - $0.maxX > 100) ||
             ($0.width >= size.width * 0.7 && $0.minY > 100 && size.height - $0.maxY > 100))
        }
        if let division, division.height > division.width {
            wheel = CGRect(x: 0, y: 0, width: division.minX - 12, height: size.height)
            details = CGRect(x: division.maxX + 16, y: 0,
                             width: max(1, size.width - division.maxX - 32), height: size.height)
            separatePane = true
            stackedPanes = false
        } else if let division {
            wheel = CGRect(x: 0, y: 0, width: size.width, height: division.minY - 12)
            details = CGRect(x: 24, y: division.maxY + 12,
                             width: max(1, size.width - 48), height: max(1, size.height - division.maxY - 12))
            separatePane = true
            stackedPanes = true
        } else if size.width >= 760 {
            let split = (size.width * 0.42).rounded()
            wheel = CGRect(x: 0, y: 0, width: split, height: size.height)
            details = CGRect(x: split + 8, y: 0, width: size.width - split - 24, height: size.height)
            separatePane = true
            stackedPanes = false
        } else {
            // Compact/folded outer screen: stack book covers on top and synopsis below to prevent overlap.
            let wheelHeight = max(210, min(size.height * 0.45, 320))
            wheel = CGRect(x: 0, y: 0, width: size.width, height: wheelHeight)
            details = CGRect(x: 20, y: wheelHeight + 8,
                             width: max(1, size.width - 40), height: max(1, size.height - wheelHeight - 8))
            separatePane = true
            stackedPanes = true
        }
    }

    var layout: BookArcLayout { BookArcLayout(size: wheel.size, separatePane: separatePane, topCentered: stackedPanes, bookCount: bookCount) }
}

private struct ShelfArcContent<Actions: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var books: [Book]
    var selection: Int
    var select: (Int) -> Void
    var read: (Book) -> Void
    @ViewBuilder var actions: (Book) -> Actions
    @State private var position: Double
    @State private var dragSteps = 0.0

    init(books: [Book], selection: Int, select: @escaping (Int) -> Void,
         read: @escaping (Book) -> Void, @ViewBuilder actions: @escaping (Book) -> Actions) {
        self.books = books
        self.selection = selection
        self.select = select
        self.read = read
        self.actions = actions
        _position = State(initialValue: Double(selection))
    }

    var body: some View {
        GeometryReader { geometry in
            let viewport = ShelfArcViewport(size: geometry.size, divisions: geometry.readerDivisions, bookCount: books.count)
            let detailWidth = min(560, viewport.details.width - (viewport.separatePane ? 16 : 0))
            let layout = viewport.layout
            let book = books[selection]
            ZStack(alignment: .topLeading) {
                BookArcScene(books: books, position: position - dragSteps, layout: layout,
                             reduceMotion: reduceMotion, selection: selection, select: select,
                             actions: actions)
                    .frame(width: viewport.wheel.width, height: viewport.wheel.height)
                    .contentShape(Rectangle())
                    .highPriorityGesture(DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            var transaction = Transaction()
                            transaction.disablesAnimations = true
                            withTransaction(transaction) {
                                dragSteps = layout.dragSteps(from: value.startLocation, to: value.location)
                            }
                        }
                        .onEnded { value in
                            let actual = layout.dragSteps(from: value.startLocation, to: value.location)
                            let predicted = layout.dragSteps(from: value.startLocation, to: value.predictedEndLocation)
                            let momentum = max(-0.15, min(0.15, (predicted - actual) * 0.15))
                            let target = (position - actual - momentum).rounded()
                            withAnimation(reduceMotion ? nil : BookArcLayout.settle) {
                                position = target
                                dragSteps = 0
                                select(BookRingLayout.wrapped(Int(target), count: books.count))
                            }
                        })
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel(viewport.stackedPanes ? "顶部半圆书架" : "半圆书架")
                    .accessibilityAdjustableAction { direction in
                        select(BookRingLayout.wrapped(selection + (direction == .increment ? 1 : -1), count: books.count))
                    }
                    .position(x: viewport.wheel.midX, y: viewport.wheel.midY)

                ScrollView {
                    VStack(alignment: viewport.stackedPanes ? .center : .leading, spacing: 6) {
                        ZStack(alignment: .topLeading) {
                            ShelfSelectedBook(book: book, width: max(1, detailWidth),
                                              read: { read(book) }, showsCover: false, centered: viewport.stackedPanes,
                                              compactVertical: true) { actions(book) }
                                .id(book.id).transition(.opacity)
                        }
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: book.id)
                    }
                    .frame(maxWidth: max(1, detailWidth), alignment: viewport.stackedPanes ? .center : .leading)
                    .frame(maxWidth: .infinity,
                           minHeight: viewport.stackedPanes ? 0 : max(0, viewport.details.height - 24),
                           alignment: viewport.stackedPanes ? .top : .center)
                    .padding(.top, viewport.stackedPanes ? 0 : 12)
                    .padding(.bottom, 12)
                }
                .frame(width: viewport.details.width, height: viewport.details.height)
                .position(x: viewport.details.midX, y: viewport.details.midY)

            }
            .clipped()
            .onChange(of: viewport) { _, _ in
                var transaction = Transaction()
                transaction.disablesAnimations = true
                withTransaction(transaction) { dragSteps = 0; position = Double(selection) }
            }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .onChange(of: selection) { _, new in
            withAnimation(reduceMotion ? nil : BookArcLayout.settle) {
                position += BookRingLayout.distance(Double(new), from: position, count: books.count)
                dragSteps = 0
            }
        }
        .onChange(of: books.map(\.id)) { _, _ in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { position = Double(selection); dragSteps = 0 }
        }
    }
}

private struct BookArcScene<Actions: View>: View, @MainActor Animatable {
    var books: [Book]
    var position: Double
    var layout: BookArcLayout
    var reduceMotion: Bool
    var selection: Int
    var select: (Int) -> Void
    @ViewBuilder var actions: (Book) -> Actions

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        ZStack {
            ForEach(BookRingLayout.slots(count: books.count, selected: Int(position.rounded()),
                                        limit: layout.visibleCount), id: \.index) { slot in
                let relative = BookRingLayout.arcOffset(slot.offset, position: position, count: books.count)
                let prominence = layout.prominence(relative)
                let depth = layout.depthFalloff(relative)
                let visibility = BookRingLayout.edgeOpacity(slot.offset, relative: relative, visible: layout.visibleCount)
                let book = books[slot.index]
                Button { select(slot.index) } label: {
                    BookCoverView(book: book)
                        .frame(width: layout.coverWidth, height: layout.coverWidth * 1.5)
                        .shadow(color: .black.opacity(0.08 + prominence * 0.10), radius: 4 + prominence * 10, y: 3 + prominence * 7)
                }
                .buttonStyle(.plain)
                .scaleEffect(0.80 + 0.20 * depth)
                .rotationEffect(.degrees(reduceMotion ? 0 : BookArcLayout.tilt))
                .position(layout.center(relative: relative))
                .opacity(visibility * (0.76 + 0.24 * depth))
                .zIndex(prominence * 100 - abs(relative))
                .allowsHitTesting(visibility > 0.5)
                .accessibilityHidden(visibility <= 0.5)
                .accessibilityLabel(book.title + "，" + book.author)
                .accessibilityAddTraits(slot.index == selection ? .isSelected : [])
                .contextMenu { actions(book) }
            }
        }
    }
}

enum BookRingLayout {
    static let animation = Animation.spring(response: 0.5, dampingFraction: 0.88)

    static func arcOffset(_ slot: Int, position: Double, count: Int) -> Double {
        Double(slot) + distance(position.rounded(), from: position, count: count)
    }

    static func edgeOpacity(_ slot: Int, relative: Double, visible: Int) -> Double {
        guard visible > 1 else { return 1 }
        let first = -(visible - 1) / 2, fraction = relative - Double(slot)
        if slot == first && fraction < 0 { return max(0, 1 + 2 * fraction) }
        if slot == first + visible - 1 && fraction > 0 { return max(0, 1 - 2 * fraction) }
        return 1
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

private struct BookRingView<Actions: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var books: [Book]
    var selection: Int
    var select: (Int) -> Void
    var read: (Book) -> Void
    @ViewBuilder var actions: (Book) -> Actions
    @State private var drag = CGSize.zero
    @State private var position: Double

    init(books: [Book], selection: Int, select: @escaping (Int) -> Void, read: @escaping (Book) -> Void, @ViewBuilder actions: @escaping (Book) -> Actions) {
        self.books = books
        self.selection = selection
        self.select = select
        self.read = read
        self.actions = actions
        _position = State(initialValue: Double(selection))
    }

    var body: some View {
        GeometryReader { geometry in
            let cardWidth = min(140, max(96, geometry.size.width * 0.31))
            let stride = max(72, cardWidth * 0.8)
            let dragSteps = books.count > 1 && abs(drag.width) > abs(drag.height) ? max(-3, min(3, Double(drag.width / stride))) : 0
            BookRingScene(books: books, position: position - dragSteps, pull: max(0, -drag.height),
                          size: geometry.size, cardWidth: cardWidth, reduceMotion: reduceMotion,
                          selection: selection, select: select, actions: actions)
            .frame(width: geometry.size.width, height: geometry.size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 12)
                .onChanged { value in
                    var transaction = Transaction()
                    transaction.disablesAnimations = true
                    withTransaction(transaction) { drag = value.translation }
                }
                .onEnded { value in
                    if value.translation.height < -60 && abs(value.translation.height) > abs(value.translation.width) {
                        withAnimation(reduceMotion ? nil : BookRingLayout.animation) { drag = .zero }
                        if books.indices.contains(selection) { read(books[selection]) }
                    } else if abs(value.translation.width) > 24, books.count > 1 {
                        let momentum = max(-0.15, min(0.15, Double((value.predictedEndTranslation.width - value.translation.width) / stride) * 0.05))
                        let projected = Double(value.translation.width / stride) + momentum
                        let distance = max(-3, min(3, Int(projected.rounded())))
                        let delta = distance == 0 ? (value.translation.width > 0 ? 1 : -1) : distance
                        withAnimation(reduceMotion ? nil : BookRingLayout.animation) {
                            position = position.rounded() - Double(delta)
                            drag = .zero
                            select(BookRingLayout.wrapped(Int(position), count: books.count))
                        }
                    } else {
                        withAnimation(reduceMotion ? nil : BookRingLayout.animation) { drag = .zero }
                    }
                })
            .accessibilityElement(children: .contain)
            .accessibilityLabel("环形书架")
            .accessibilityAdjustableAction { direction in
                select(BookRingLayout.wrapped(selection + (direction == .increment ? 1 : -1), count: books.count))
            }
        }
        .onChange(of: selection) { _, new in
            withAnimation(reduceMotion ? nil : BookRingLayout.animation) {
                position += BookRingLayout.distance(Double(new), from: position, count: books.count)
                drag = .zero
            }
        }
        .onChange(of: books.map(\.id)) { _, _ in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { position = Double(selection); drag = .zero }
        }
    }
}

// Interpolate the ring angle itself, so every control follows the same arc instead of a straight chord.
private struct BookRingScene<Actions: View>: View, @MainActor Animatable {
    var books: [Book]
    var position: Double
    var pull: CGFloat
    var size: CGSize
    var cardWidth: CGFloat
    var reduceMotion: Bool
    var selection: Int
    var select: (Int) -> Void
    @ViewBuilder var actions: (Book) -> Actions

    var animatableData: AnimatablePair<Double, CGFloat> {
        get { AnimatablePair(position, pull) }
        set { position = newValue.first; pull = newValue.second }
    }

    var body: some View {
        let step = 2 * Double.pi / Double(max(1, min(books.count, 7)))
        ZStack {
            ForEach(BookRingLayout.slots(count: books.count, selected: Int(position.rounded())), id: \.index) { slot in
                let relative = BookRingLayout.distance(Double(slot.index), from: position, count: books.count)
                let angle = relative * step
                let depth = cos(angle)
                let prominence = max(0, 1 - abs(relative))
                let lift = reduceMotion ? 0 : CGFloat(prominence) * (40 + min(45, pull))
                let x = size.width / 2 + CGFloat(sin(angle)) * max(0, (size.width - cardWidth) / 2 - 6)
                let y = size.height * 0.5 + CGFloat(depth) * 56 - lift
                cover(books[slot.index], index: slot.index, width: cardWidth)
                    .scaleEffect(0.76 + (depth + 1) * 0.12)
                    .rotation3DEffect(.degrees(reduceMotion ? 0 : -sin(angle) * 28), axis: (x: 0, y: 1, z: 0), perspective: 0.35)
                    .rotationEffect(.degrees(reduceMotion ? 0 : -sin(angle) * 4))
                    .position(x: x, y: y)
                    .zIndex(depth + prominence * 5)
            }
        }
    }

    private func cover(_ book: Book, index: Int, width: CGFloat) -> some View {
        Button { select(index) } label: {
            BookCoverView(book: book)
                .background(alignment: .trailing) {
                    RoundedRectangle(cornerRadius: 3).fill(Color(white: 0.86))
                        .padding(.vertical, 2).offset(x: 4, y: 1)
                }
                .frame(width: width, height: width * 1.5)
                .shadow(color: .black.opacity(0.16), radius: 10, y: 14)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(book.title + "，" + book.author)
        .accessibilityAddTraits(index == selection ? .isSelected : [])
        .contextMenu { actions(book) }
    }
}

extension Book {
    var isFullyAvailableOffline: Bool {
        if format == .pdf {
            guard let url = resolvedLocalURL else { return false }
            return FileManager.default.fileExists(atPath: url.path)
        }
        return !chapters.isEmpty && chapters.allSatisfy { $0.isDownloaded && !$0.localText.isEmpty }
    }
}
