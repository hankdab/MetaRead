import SwiftUI

/// Orthographic projection of two adjacent faces. Pack by projected width so
/// neighboring volumes stay in contact throughout the turn, including at 45°.
struct SpineLayout {
    struct Slot: Identifiable {
        let id: Int
        let turn: Double
        let binding: CGFloat
        let front: CGFloat
        var x: CGFloat
        var width: CGFloat { binding + front }
    }

    let height: CGFloat
    let width: CGFloat
    var spine: CGFloat { height * 0.155 }
    var cover: CGFloat { height * 2 / 3 }
    var stride: CGFloat { max(54, height * 0.30) }

    init(size: CGSize) {
        width = size.width
        height = max(1, min(size.height * 0.84, size.width * 0.67, 360))
    }

    /// Warm one spine beyond each edge without fetching the entire carousel.
    func needsCover(_ slot: Slot) -> Bool {
        abs(slot.x) <= (width + slot.width) / 2 + spine
    }

    func slots(count: Int, position: Double) -> [Slot] {
        guard count > 0 else { return [] }
        let focus = count < 3 ? max(0, min(Double(count - 1), position)) : position
        let base = count < 3 ? 0 : Int(focus.rounded(.down))
        let fraction = focus - Double(base)
        let limit = min(count, 19)
        let start = limit.isMultiple(of: 2) ? base : Int(focus.rounded())
        let indices = ShelfIndex.slots(count: count, selected: start, limit: limit)
        var row = [Slot]()
        var cursor: CGFloat = 0
        var anchor: CGFloat = 0
        for entry in indices {
            let relative = Double(start + entry.offset) - focus
            let t = max(0, 1 - abs(relative))
            let turn = t * t * (3 - 2 * t)
            let binding = turn == 1 ? 0 : spine * cos(turn * .pi / 2)
            let front = cover * sin(turn * .pi / 2)
            let gap = 1.5 + turn * height * 0.041
            let center = cursor + gap + (binding + front) / 2
            if start + entry.offset == base { anchor += center * (1 - fraction) }
            if start + entry.offset == base + 1 { anchor += center * fraction }
            row.append(Slot(id: entry.index, turn: turn, binding: binding, front: front, x: center))
            cursor = center + (binding + front) / 2 + gap
        }
        for i in row.indices { row[i].x -= anchor }
        return row
    }

    func displacement(_ translation: CGSize, count: Int) -> Double {
        guard count > 1, abs(translation.width) > abs(translation.height) else { return 0 }
        let limit = Double(min(4, count - 1))
        return max(-limit, min(limit, -translation.width / stride))
    }

    func steps(_ translation: CGSize, predicted: CGSize, count: Int) -> Int {
        let travel = displacement(translation, count: count)
        guard travel != 0 else { return 0 }
        let momentum = (predicted.width - translation.width) / stride
        let end = travel - min(0.6, max(-0.6, momentum * 0.21))
        let limit = min(4, count - 1)
        return min(limit, max(-limit, Int(end.rounded())))
    }
}

struct SpineShelf: View {
    static let paper = Color(hex: "#EDEBE6")
    static let cobalt = Color(hex: "#1F3FB0")
    private static let muted = Color(hex: "#635F58")

    let books: [Book]
    @Binding var selectedID: String
    @Binding var status: ReadingStatus?
    let read: (Book) -> Void
    let details: (Book) -> Void
    let delete: (Book) -> Void
    @State private var showSynopsis = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .body) private var preferredDetailsHeight: CGFloat = 256
    @Namespace private var tabSelection

    var body: some View {
        let matches = status.map { filter in books.filter { $0.status == filter } } ?? books
        let selection = matches.firstIndex { $0.id.uuidString == selectedID } ?? 0
        GeometryReader { proxy in
            let layout = ShelfViewport(size: proxy.size, divisions: proxy.readerDivisions,
                                       preferredDetailsHeight: preferredDetailsHeight)
            let shelf = layout.gallery
            let panel = layout.details
            ZStack(alignment: .topLeading) {
                VStack(spacing: 0) {
                    tabs.padding(.bottom, layout.filterGap)
                    if matches.isEmpty {
                        Text("暂无\(status?.title ?? "")书籍")
                            .font(.shelfSong(17, relativeTo: .body)).foregroundStyle(Self.muted)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        SpineRow(books: matches, selection: selection, select: { selectedID = $0.id.uuidString },
                                 read: read, menu: menu)
                            .frame(maxHeight: layout.stackedPanes ? .infinity : min(shelf.width * 0.8, 422))
                    }
                }
                .frame(width: shelf.width, height: shelf.height)
                .clipped()
                .position(x: shelf.midX, y: shelf.midY)

                if matches.isEmpty {
                    Button("查看全部书籍") { status = nil }
                        .font(.shelfSong(16, relativeTo: .body))
                        .position(x: panel.midX, y: panel.midY)
                } else {
                    let book = matches[selection]
                    ScrollView {
                        VStack(spacing: panel.height > 355 ? 16 : 10) {
                            heading(book, index: selection, books: matches, width: panel.width)
                            information(book, spacious: panel.height > 355)
                        }
                        .frame(maxWidth: 480)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: panel.height,
                               alignment: layout.stackedPanes ? .top : .center)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .id(book.id)
                    .frame(width: panel.width, height: panel.height)
                    .position(x: panel.midX, y: panel.midY)
                    .sheet(isPresented: $showSynopsis) {
                        NavigationStack {
                            ScrollView {
                                Text(ShelfSynopsis(book.summary).body)
                                    .font(.shelfSong(17, relativeTo: .body)).lineSpacing(6)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding()
                            }
                            .navigationTitle(book.title).platformInlineNavigationTitle()
                            .toolbar { Button("完成") { showSynopsis = false } }
                        }
                    }
                }
            }
            .foregroundStyle(AppTheme.ink)
            .tint(Self.cobalt)
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach([nil, .reading, .unread, .finished] as [ReadingStatus?], id: \.self) { item in
                let active = status == item
                Button {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { status = item }
                } label: {
                    Text(item?.title ?? "全部")
                        .font(.shelfSong(14, relativeTo: .subheadline)).tracking(1)
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .frame(maxWidth: .infinity, minHeight: 31)
                        .foregroundStyle(active ? .white : AppTheme.ink)
                        .background {
                            if active {
                                Capsule().fill(Self.cobalt)
                                    .matchedGeometryEffect(id: "selection", in: tabSelection)
                            }
                        }
                        .frame(height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(active ? .isSelected : [])
            }
        }
        .padding(.horizontal, 3)
        .background { Capsule().fill(.black.opacity(0.045)).frame(height: 37) }
        .overlay { Capsule().strokeBorder(.black.opacity(0.18), lineWidth: 0.7).frame(height: 37).allowsHitTesting(false) }
        .frame(maxWidth: 292).padding(.horizontal, 12)
    }

    private func heading(_ book: Book, index: Int, books: [Book], width: CGFloat) -> some View {
        HStack(spacing: 2) {
            arrow(-1, index: index, books: books)
            VStack(spacing: 7) {
                Text(book.title)
                    .font(.shelfSong(width < 360 ? 25 : 30, relativeTo: .title))
                    .tracking(0.8)
                    .lineLimit(2).minimumScaleFactor(0.66)
                    .multilineTextAlignment(.center)
                    .accessibilityValue("第 \(index + 1) 本，共 \(books.count) 本")
                Text([book.author, book.fileFormatTitle].filter { !$0.isEmpty }.joined(separator: "   ·   "))
                    .font(.shelfSong(15, relativeTo: .subheadline)).lineLimit(1).foregroundStyle(Self.cobalt)
            }.frame(maxWidth: .infinity)
            arrow(1, index: index, books: books)
        }
    }

    private func arrow(_ step: Int, index: Int, books: [Book]) -> some View {
        Button {
            selectedID = books[ShelfIndex.wrapped(index + step, count: books.count)].id.uuidString
        } label: {
            Image(systemName: step < 0 ? "arrow.left" : "arrow.right")
                .font(.system(size: 21, weight: .light))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(books.count < 2).opacity(books.count < 2 ? 0 : 1)
        .accessibilityLabel(step < 0 ? "上一本" : "下一本")
        #if os(macOS)
        .keyboardShortcut(step < 0 ? .leftArrow : .rightArrow, modifiers: [])
        #endif
    }

    private func information(_ book: Book, spacious: Bool) -> some View {
        let synopsis = ShelfSynopsis(book.summary)
        let progress = ShelfProgressIcon.fraction(book.progress.percentage, status: book.status)
        let percent = progress.formatted(.percent.precision(.fractionLength(0)))
        let chapter = book.pagePositionTitle ?? (book.chapters.indices.contains(book.progress.chapterIndex)
            ? book.chapters[book.progress.chapterIndex].title : book.status.title)
        return VStack(spacing: spacious ? 18 : 12) {
            HStack(spacing: 8) {
                if !chapter.isEmpty {
                    Text(chapter).font(.shelfSong(13, relativeTo: .caption)).lineLimit(1)
                    Text("·").accessibilityHidden(true)
                }
                Text(percent).monospacedDigit().fixedSize()
                if book.isFullyAvailableOffline {
                    Image(systemName: "checkmark.circle").accessibilityLabel("已离线")
                }
            }
            .font(.caption).foregroundStyle(Self.muted)
            .frame(maxWidth: 340)
            HStack(spacing: 18) {
                let action = book.status == .unread ? "开始阅读" : "继续阅读"
                Button { read(book) } label: {
                    ShelfProgressIcon(progress: progress)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(action))
                .accessibilityValue(Text(percent))
                .help(action)
                Menu { menu(book) } label: {
                    Image(systemName: "ellipsis").font(.system(size: 20, weight: .medium))
                        .foregroundStyle(AppTheme.ink).frame(width: 46, height: 46)
                        .contentShape(Rectangle())
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().accessibilityLabel("书籍操作").help("书籍操作")
            }
            if !synopsis.body.isEmpty {
                Button { showSynopsis = true } label: {
                    Text(synopsis.body).font(.shelfSong(16, relativeTo: .subheadline)).lineSpacing(5)
                        .multilineTextAlignment(.leading).lineLimit(spacious ? 5 : 3)
                        .foregroundStyle(Self.muted)
                }
                .buttonStyle(.plain).accessibilityHint("显示完整简介")
            }
            if !synopsis.tags.isEmpty {
                Text(synopsis.tags.joined(separator: "   /   ")).font(.shelfSong(13, relativeTo: .caption))
                    .foregroundStyle(Self.cobalt).lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
    }

    @ViewBuilder private func menu(_ book: Book) -> some View {
        Button { read(book) } label: { Label("阅读", systemImage: "book") }
        Button { details(book) } label: { Label("详情与下载", systemImage: "info.circle") }
        Button(role: .destructive) { delete(book) } label: { Label("删除", systemImage: "trash") }
    }
}

/// A single silhouette keeps both sides aligned, including at the centre fold.
struct ShelfProgressIcon: View {
    let progress: Double

    static func fraction(_ value: Double, status: ReadingStatus) -> Double {
        switch status {
        case .unread: 0
        case .finished: 1
        case .reading: value.isFinite ? min(1, max(0, value)) : 0
        }
    }

    var body: some View {
        Color.black
            .overlay(alignment: .leading) {
                Color.white.frame(width: 30 * progress)
            }
            .frame(width: 30, height: 24)
            .mask {
                Image(systemName: "book.fill").resizable().symbolRenderingMode(.monochrome)
                    .scaledToFit().foregroundStyle(.white)
            }
            .shadow(color: .black.opacity(0.42 * progress), radius: 0.65, y: 0.35)
            .shadow(color: .black.opacity(0.24 * progress), radius: 1.6, y: 0.8)
            .frame(width: 54, height: 54)
            .contentShape(Rectangle())
    }
}

private struct SpineRow<Actions: View>: View {
    let books: [Book]
    let selection: Int
    let select: (Book) -> Void
    let read: (Book) -> Void
    @ViewBuilder let menu: (Book) -> Actions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var position: Double?
    @GestureState private var drag: Double = 0

    var body: some View {
        GeometryReader { proxy in
            let layout = SpineLayout(size: proxy.size)
            let settled = position ?? Double(selection)
            SpineScene(books: books, position: settled + (reduceMotion ? 0 : drag), layout: layout,
                       selection: selection, reduceMotion: reduceMotion, select: select, read: read, menu: menu)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .contentShape(Rectangle())
                .highPriorityGesture(DragGesture(minimumDistance: 10)
                    .updating($drag) { value, state, transaction in
                        transaction.disablesAnimations = true
                        state = layout.displacement(value.translation, count: books.count)
                    }
                    .onEnded { value in
                        let steps = layout.steps(value.translation, predicted: value.predictedEndTranslation,
                                                 count: books.count)
                        let target = books.count == 2 ? min(1, max(0, selection + steps))
                            : ShelfIndex.wrapped(selection + steps, count: books.count)
                        select(books[target])
                    })
                .animation(reduceMotion || drag != 0 ? nil : .spring(response: 0.42, dampingFraction: 0.9), value: drag)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("书脊书架")
                .accessibilityAdjustableAction { direction in
                    select(books[ShelfIndex.wrapped(selection + (direction == .increment ? 1 : -1), count: books.count)])
                }
        }
        .sensoryFeedback(.selection, trigger: selection)
        .onChange(of: selection) { old, new in
            let current = position ?? Double(old)
            let delta = ShelfIndex.distance(Double(new), from: current, count: books.count)
            withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.9)) {
                position = books.count == 2 ? Double(new) : current + delta
            }
        }
        .onChange(of: books.map(\.id)) { _, _ in
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { position = Double(selection) }
        }
        .onAppear { position = Double(selection) }
    }
}

private struct SpineScene<Actions: View>: View, @MainActor Animatable {
    let books: [Book]
    var position: Double
    let layout: SpineLayout
    let selection: Int
    let reduceMotion: Bool
    let select: (Book) -> Void
    let read: (Book) -> Void
    @ViewBuilder let menu: (Book) -> Actions

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        ZStack {
            ForEach(layout.slots(count: books.count, position: position)) { slot in
                let book = books[slot.id]
                let active = slot.id == selection
                Button {
                    if active { read(book) } else { select(book) }
                } label: {
                    WithBookCover(book: book, shouldLoad: layout.needsCover(slot)) { cover in
                        HStack(spacing: 0) {
                            if slot.binding > 0 {
                                ShelfBookSpine(book: book, artwork: cover?.artwork)
                                    .frame(width: layout.spine, height: layout.height)
                                    .overlay(Color.black.opacity(0.32 * slot.turn))
                                    .rotation3DEffect(.degrees(-90 * slot.turn), axis: (0, 1, 0), perspective: 0)
                                    .frame(width: slot.binding)
                            }
                            if slot.front > 0 {
                                BookCoverFace(book: book, cover: cover, spineEdition: true)
                                    .frame(width: layout.cover, height: layout.height)
                                    .overlay(Color.black.opacity(0.32 * (1 - slot.turn)))
                                    .rotation3DEffect(.degrees(90 * (1 - slot.turn)), axis: (0, 1, 0), perspective: 0)
                                    .frame(width: slot.front)
                            }
                        }
                    }
                    .frame(width: slot.width, height: layout.height)
                    .contentShape(Rectangle())
                    .shadow(color: .black.opacity(0.18), radius: 1 + 10 * slot.turn, x: 1, y: 2 + 9 * slot.turn)
                }
                .buttonStyle(.plain)
                .rotationEffect(.degrees(reduceMotion ? 0 : -4 * slot.turn))
                .offset(x: slot.x, y: -layout.height * 0.025 * slot.turn)
                .zIndex(slot.turn)
                .accessibilityLabel(book.title + "，" + book.author)
                .accessibilityHint(active ? "阅读" : "选中此书")
                .accessibilityAddTraits(active ? .isSelected : [])
                .contextMenu { menu(book) }
            }
        }
    }
}
