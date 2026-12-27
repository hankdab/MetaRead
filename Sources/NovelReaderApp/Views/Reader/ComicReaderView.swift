import SwiftUI
import ImageIO

/// Pages are zero-based. In strip mode the fractional part is the position within a page.
struct ComicPosition: Equatable, Sendable {
    let index: Int
    let inside: Double
    var offset: Double { Double(index) + inside }

    init(offset: Double, count: Int) {
        let value = offset.isFinite ? max(0, offset) : 0
        index = Int(min(value, Double(max(0, count - 1))))
        inside = value >= Double(count) ? 0 : min(0.999999, value - Double(index))
    }

    static func pages(at index: Int, count: Int, spread: Bool, rightToLeft: Bool) -> [Int] {
        guard (0..<count).contains(index) else { return [] }
        guard spread, index > 0 else { return [index] }
        let left = index - (index - 1) % 2
        guard left + 1 < count else { return [left] }
        return rightToLeft ? [left + 1, left] : [left, left + 1]
    }

    static func initialMode(_ size: CGSize) -> ReaderReadingMode {
        size.width > 0 && size.height > size.width * 2.6 ? .scroll : .paged
    }
}

extension ReaderViewportLayout {
    var comicCanSpread: Bool { isSpread && (division != nil || size.width > size.height) }

    /// A cover, an unpaired last page and a continuous strip each need one unobstructed pane.
    var comicSinglePane: CGRect {
        guard let division else { return CGRect(origin: .zero, size: size) }
        return ReaderViewportLayout(size: size, divisions: [division], dualPage: false).left
    }
}

/// One decoder per open volume. Never inflate the whole archive or keep every page in memory.
private actor ComicImages {
    private let archive: ComicArchive
    nonisolated let count: Int
    nonisolated let initialMode: ReaderReadingMode
    private let cache = NSCache<NSString, CGImage>()

    init(url: URL) throws {
        let source = try ComicArchive(url: url)
        archive = source
        count = source.pageCount
        initialMode = ComicPosition.initialMode(try source.pageSize(at: 0))
        cache.countLimit = 8
        cache.totalCostLimit = 56 * 1024 * 1024
    }

    func load(_ index: Int, pixels: Int) throws -> CGImage {
        try Task.checkCancellation()
        let key = "\(index)-\(pixels)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let image = try archive.image(at: index, maxPixelSize: pixels)
        try Task.checkCancellation()
        cache.setObject(image, forKey: key, cost: image.height * image.bytesPerRow)
        return image
    }
}

struct ComicReaderView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let book: Book
    let initialChapterIndex: Int?
    let close: () -> Void
    @State private var images: ComicImages?
    @State private var error: String?
    @State private var page: Int = 0
    @State private var inside: Double = 0
    @State private var progress: Double = 0
    @State private var options = ComicReading()
    @State private var showsTools = false
    @State private var showsScrubber = false
    @State private var isScrubbing = false
    @State private var catalog = false
    @State private var interaction = UUID()
    @State private var jumpID = UUID()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color(hex: store.readerTheme.backgroundHex).ignoresSafeArea()
                if let images {
                    reader(geo, images)
                } else if let error {
                    VStack(spacing: 20) {
                        EmptyStateView(systemImage: "photo.badge.exclamationmark", title: "无法打开漫画", subtitle: error)
                        Button("返回书架", action: close).buttonStyle(.bordered)
                    }
                    .padding()
                } else {
                    ProgressView("正在打开漫画…")
                }
            }
        }
        .preferredColorScheme(["#161719", "#1B1D1F"].contains(store.readerTheme.backgroundHex.uppercased()) ? .dark : .light)
        .readerHUDAutoHide(interaction: interaction, enabled: showsTools && !isScrubbing && !catalog) {
            showsTools = false
            showsScrubber = false
        }
        .task(id: book.resolvedLocalURL) { await open() }
        .sheet(isPresented: $catalog) {
            if let images {
                ComicCatalog(book: book, images: images, page: page) { target in
                    jump(to: target)
                    catalog = false
                }
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase != .active { checkpoint() } }
        .onDisappear { checkpoint() }
    }

    @ViewBuilder
    private func reader(_ geo: GeometryProxy, _ images: ComicImages) -> some View {
        let size = geo.size
        let layout = ReaderViewportLayout(size: size, divisions: geo.readerDivisions, mode: .paged)
        let wide = layout.comicCanSpread
        let spread = wide && options.doublePage
        let pane = layout.comicSinglePane
        let toolsFrame = pane.height < size.height ? pane : CGRect(origin: .zero, size: size)
        let overlay = ReaderOverlayLayout(size: toolsFrame.size, trailingSafeArea: geo.safeAreaInsets.trailing,
                                          topSafeArea: geo.safeAreaInsets.top, bottomSafeArea: geo.safeAreaInsets.bottom)
        let rail = overlay.usesSystemRail ? overlay.trailingSafeArea : 0
        if options.mode == .scroll {
            ComicStrip(images: images, viewport: pane.size, start: ComicPosition(offset: Double(page) + inside, count: images.count),
                       toggle: toggleTools, record: record)
                .id(jumpID)
                .id([pane.width, pane.height])
                .frame(width: pane.width, height: pane.height)
                .position(x: pane.midX, y: pane.midY)
        } else {
            let visible = ComicPosition.pages(at: page, count: images.count, spread: spread, rightToLeft: options.rightToLeft)
            ComicSpread(images: images, pages: visible, layout: layout, toggle: toggleTools) { direction in
                let step = options.rightToLeft ? -direction : direction
                if let next = PDFPageTurn.destination(from: page, step: step, count: images.count, spread: spread) {
                    showsTools = false
                    showsScrubber = false
                    jump(to: next)
                }
            }
            .id(visible)
            .id([size.width, size.height])
            .onChange(of: visible, initial: true) { _, pages in
                if pages.count == 2, pages.contains(images.count - 1) {
                    record(page, 0, true)
                }
            }
        }
        if showsTools {
            if !showsScrubber {
                Text("\(page + 1) / \(images.count)  ·  \(modeLabel)")
                    .font(.footnote.monospacedDigit().weight(.medium))
                    .padding(.vertical, 7).padding(.horizontal, 14)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.bottom, 12).allowsHitTesting(false)
                    .frame(width: pane.width, height: pane.height, alignment: .bottom)
                    .position(x: pane.midX, y: pane.midY)
            }
            ReaderOverlayViews(layout: overlay, title: book.title, index: page, count: images.count,
                isPDF: true, itemTitle: { index in
                    let chapter = PDFReaderView.chapterIndex(for: index, chapters: book.chapters)
                    return book.chapters.indices.contains(chapter) ? book.chapters[chapter].title : ""
                }, mode: options.mode, showsScrubber: $showsScrubber, isScrubbing: $isScrubbing,
                interact: resetTimer, close: close, catalog: { catalog = true },
                toggleMode: {
                    options.mode = options.mode == .paged ? .scroll : .paged
                    saveOptions()
                }, style: {
                    options.rightToLeft.toggle()
                    saveOptions()
                }, jump: jump, hasCatalog: images.count > 0, comic: options, comicProgress: progress,
                toggleSpread: wide ? {
                    options.doublePage.toggle()
                    saveOptions()
                } : nil)
                .frame(width: toolsFrame.width + rail, height: toolsFrame.height)
                .position(x: toolsFrame.midX + rail / 2, y: toolsFrame.midY)
        }
    }

    private var modeLabel: String {
        if options.mode == .scroll { return "上下滚动" }
        return options.rightToLeft ? "从右向左" : "从左向右"
    }

    private func open() async {
        guard let url = book.resolvedLocalURL else {
            error = "找不到原文件，请重新导入漫画。"
            return
        }
        do {
            let source = try await Task.detached(priority: .userInitiated) { try ComicImages(url: url) }.value
            try Task.checkCancellation()
            options = book.comicReading ?? ComicReading(mode: source.initialMode)
            let requested = initialChapterIndex.flatMap { index -> Int? in
                book.chapters.indices.contains(index) ? book.chapters[index].remoteIndex : nil
            }
            let start = ComicPosition(offset: requested.map(Double.init) ?? book.progress.scrollOffset, count: source.count)
            images = source
            if options.mode == .paged { record(start.index, 0, start.index == source.count - 1) }
            else { page = start.index; inside = start.inside; progress = book.progress.percentage }
        } catch is CancellationError {} catch {
            self.error = error.localizedDescription
        }
    }

    private func resetTimer() { interaction = UUID() }

    private func toggleTools() {
        resetTimer()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            showsTools.toggle()
            if !showsTools { showsScrubber = false }
        }
    }

    private func saveOptions() {
        guard let index = store.books.firstIndex(where: { $0.id == book.id }) else { return }
        store.books[index].comicReading = options
        if store.selectedBook?.id == book.id { store.selectedBook = store.books[index] }
        store.saveMetadata()
    }

    private func jump(to index: Int) {
        guard let images, (0..<images.count).contains(index) else { return }
        resetTimer()
        jumpID = UUID()
        record(index, 0, options.mode == .paged && index == images.count - 1)
    }

    private func record(_ index: Int, _ fraction: Double, _ finished: Bool) {
        guard let images, (0..<images.count).contains(index) else { return }
        page = index
        inside = fraction
        let value = ReaderProgressDisplay.fraction(index: index, count: images.count,
                                                  chapterFraction: options.mode == .scroll ? fraction : nil)
        progress = finished ? 1 : value
        store.updateProgress(bookID: book.id, chapterIndex: PDFReaderView.chapterIndex(for: index, chapters: book.chapters),
                             percentage: progress, scrollOffset: Double(index) + fraction)
    }

    private func checkpoint() {
        store.commitReadingProgress(bookID: book.id)
        Task {
            do { try await store.flushScheduledSave() }
            catch { store.activityMessage = "保存失败：\(error.localizedDescription)" }
        }
    }
}

private struct ComicSpread: View {
    let images: ComicImages
    let pages: [Int]
    let layout: ReaderViewportLayout
    let toggle: () -> Void
    let turn: (Int) -> Void
    @Environment(\.displayScale) private var scale
    @State private var zoom: CGFloat = 1
    @State private var pan = CGSize.zero
    @GestureState private var dragging = CGSize.zero
    @GestureState private var magnification: CGFloat = 1
    #if os(macOS)
    @FocusState private var pageFocused: Bool
    #endif

    private var pane: CGRect {
        pages.count == 2 ? CGRect(origin: .zero, size: layout.size) : layout.comicSinglePane
    }
    private var size: CGSize { pane.size }

    private func clamped(_ offset: CGSize, zoom: CGFloat) -> CGSize {
        let x = max(0, (zoom - 1) * size.width / 2)
        let y = max(0, (zoom - 1) * size.height / 2)
        return CGSize(width: min(x, max(-x, offset.width)), height: min(y, max(-y, offset.height)))
    }

    private func offset(_ drag: CGSize, zoom: CGFloat) -> CGSize {
        clamped(CGSize(width: pan.width + drag.width, height: pan.height + drag.height), zoom: zoom)
    }

    var body: some View {
        let current = min(5, max(1, zoom * magnification))
        let pixels = min(4096, max(1200, Int(max(size.width, size.height) * scale * 1.6)))
        ZStack {
            if pages.count == 2, let right = layout.right {
                let gap = layout.division?.width ?? 0
                HStack(spacing: gap) {
                    ComicImage(images: images, index: pages[0], pixels: pixels)
                        .frame(width: gap == 0 ? size.width / 2 : layout.left.width, height: size.height, alignment: .trailing)
                    ComicImage(images: images, index: pages[1], pixels: pixels)
                        .frame(width: gap == 0 ? size.width / 2 : right.width, height: size.height, alignment: .leading)
                }
                .environment(\.layoutDirection, .leftToRight)
            } else if let index = pages.first {
                ComicImage(images: images, index: index, pixels: pixels)
            }
        }
        .frame(width: size.width, height: size.height)
        .scaleEffect(current)
        .offset(offset(dragging, zoom: current))
        .frame(width: size.width, height: size.height)
        .clipped()
        .position(x: pane.midX, y: pane.midY)
        .contentShape(Rectangle())
        .gesture(MagnifyGesture()
            .updating($magnification) { value, state, _ in state = value.magnification }
            .onEnded { value in
                zoom = max(1, min(5, zoom * value.magnification))
                pan = clamped(pan, zoom: zoom)
            })
        .simultaneousGesture(DragGesture(minimumDistance: 10)
            .updating($dragging) { value, state, _ in state = value.translation }
            .onEnded { value in
                if zoom > 1 {
                    pan = offset(value.translation, zoom: zoom)
                } else if magnification == 1,
                          let step = PDFPageTurn.direction(translation: value.translation, velocity: value.velocity) {
                    turn(step)
                }
            })
        .simultaneousGesture(SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture()).onEnded { gesture in
            switch gesture {
            case .first(let tap):
                zoom = zoom > 1 ? 1 : 2.4
                pan = clamped(CGSize(width: (pane.midX - tap.location.x) * zoom,
                                     height: (pane.midY - tap.location.y) * zoom), zoom: zoom)
            case .second(let tap):
                if zoom == 1, abs(tap.location.x - layout.size.width / 2) > layout.size.width * 0.25 {
                    turn(tap.location.x < layout.size.width / 2 ? -1 : 1)
                } else { toggle() }
            }
        })
        #if os(macOS)
        .background { PDFTrackpadArea { step in if zoom == 1 { turn(step) } } }
        .focusable(true, interactions: .edit)
        .focusEffectDisabled()
        .focused($pageFocused)
        .onAppear { pageFocused = true }
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { event in
            guard event.modifiers.intersection([.command, .option, .control, .shift]).isEmpty else { return .ignored }
            turn(event.key == .leftArrow ? -1 : 1)
            return .handled
        }
        #endif
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: "显示阅读工具", toggle)
        .accessibilityAction(named: "向左翻页") { turn(1) }
        .accessibilityAction(named: "向右翻页") { turn(-1) }
    }
}

private struct ComicImage: View {
    let images: ComicImages
    let index: Int
    let pixels: Int
    var measured: ((CGFloat) -> Void)?
    @State private var bitmap: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let bitmap {
                Image(decorative: bitmap, scale: 1)
                    .resizable().scaledToFit()
                    .accessibilityLabel("第 \(index + 1) 页")
            } else if failed {
                VStack(spacing: 8) {
                    Image(systemName: "photo.badge.exclamationmark")
                    Text("第 \(index + 1) 页无法显示").font(.caption)
                }
                .foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: index) {
            do {
                let picture = try await images.load(index, pixels: pixels)
                try Task.checkCancellation()
                bitmap = picture
                measured?(CGFloat(picture.height) / CGFloat(picture.width))
            } catch is CancellationError {} catch {
                failed = true
                measured?(0.55)
            }
        }
        .onDisappear { bitmap = nil }
    }
}

private struct ComicPageFrame: Equatable {
    let rect: CGRect
    let measured: Bool
}

private struct ComicPageFrames: PreferenceKey {
    static let defaultValue: [Int: ComicPageFrame] = [:]
    static func reduce(value: inout [Int: ComicPageFrame], nextValue: () -> [Int: ComicPageFrame]) {
        value.merge(nextValue(), uniquingKeysWith: { _, last in last })
    }
}

private struct ComicStrip: View {
    let images: ComicImages
    let viewport: CGSize
    let start: ComicPosition
    let toggle: () -> Void
    let record: (Int, Double, Bool) -> Void
    @State private var ratios: [Int: CGFloat] = [:]
    @State private var restored = false
    @State private var anchor: ComicPosition?
    @Namespace private var space

    var body: some View {
        let width = min(900, viewport.width)
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(0..<images.count, id: \.self) { index in
                        let height = max(1, width * (ratios[index] ?? 1.4))
                        ComicImage(images: images, index: index, pixels: 16_384) { ratio in
                            if ratios[index] != ratio { ratios[index] = ratio }
                        }
                        .frame(width: width, height: height)
                        .background {
                            GeometryReader { geo in
                                Color.clear.preference(key: ComicPageFrames.self,
                                    value: [index: ComicPageFrame(rect: geo.frame(in: .named(space)),
                                                                 measured: ratios[index] != nil)])
                            }
                        }
                        .overlay(alignment: .top) {
                            if let anchor, index == anchor.index {
                                VStack(spacing: 0) {
                                    Color.clear.frame(height: floor(height * anchor.inside))
                                    Color.clear.frame(height: 1).id("inside")
                                }.allowsHitTesting(false)
                            }
                        }
                        .id(index)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(perform: toggle)
                .accessibilityAction(named: "显示阅读工具", toggle)
            }
            .coordinateSpace(name: space)
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in
                if !restored { restored = true }
            })
            .onAppear {
                guard anchor == nil else { return }
                anchor = start
                if start.index > 0 { proxy.scrollTo(start.index, anchor: .top) }
            }
            .onPreferenceChange(ComicPageFrames.self) { frames in
                guard let anchor else { return }
                if !restored {
                    guard let frame = frames[anchor.index], frame.measured, let ratio = ratios[anchor.index],
                          abs(frame.rect.height - ratio * width) < 1 else { return }
                    // A preceding placeholder may still grow, moving the saved panel down the screen.
                    guard !frames.contains(where: { $0.key < anchor.index && !$0.value.measured }) else { return }
                    let targetY = frame.rect.minY + floor(frame.rect.height * anchor.inside)
                    let bottom = frames[images.count - 1]
                    let pinned = bottom?.measured == true && (bottom?.rect.maxY ?? .infinity) <= viewport.height + 1
                    if abs(targetY) > 1 && !(pinned && targetY > 0) {
                        if anchor.inside > 0 { proxy.scrollTo("inside", anchor: .top) }
                        else { proxy.scrollTo(anchor.index, anchor: .top) }
                        return
                    }
                    restored = true
                }
                guard let (index, frame) = frames.first(where: { $0.value.rect.minY <= 0.5 && $0.value.rect.maxY > 0.5 }),
                      frame.measured else { return }
                let rect = frame.rect
                let fraction = min(0.999999, max(0, Double(-rect.minY / rect.height)))
                let atEnd = frames[images.count - 1].map { $0.measured && $0.rect.maxY <= viewport.height + 1 } ?? false
                record(index, fraction, atEnd)
            }
        }
    }
}

private struct ComicCatalog: View {
    let book: Book
    let images: ComicImages
    let page: Int
    let jump: (Int) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 90, maximum: 150), spacing: 16)], spacing: 20) {
                        ForEach(0..<images.count, id: \.self) { index in
                            Button {
                                jump(index)
                            } label: {
                                VStack(spacing: 7) {
                                    Color.secondary.opacity(0.07)
                                        .aspectRatio(0.72, contentMode: .fit)
                                        .overlay { ComicImage(images: images, index: index, pixels: 320) }
                                        .clipShape(RoundedRectangle(cornerRadius: 5))
                                        .overlay {
                                            if page == index {
                                                RoundedRectangle(cornerRadius: 5).stroke(.primary, lineWidth: 2)
                                            }
                                        }
                                    Text("\(index + 1)").font(.caption.monospacedDigit())
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("第 \(index + 1) 页")
                            .accessibilityAddTraits(page == index ? .isSelected : [])
                            .id(index)
                        }
                    }.padding(20)
                }
                .onAppear { proxy.scrollTo(page, anchor: .center) }
            }
            .navigationTitle(book.title)
            .toolbar { Button("完成") { dismiss() } }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 620, minHeight: 450, idealHeight: 610)
        #endif
    }
}
