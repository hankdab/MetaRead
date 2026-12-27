import PDFKit
import SwiftUI

struct PDFReaderView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let book: Book
    let initialChapterIndex: Int?
    let close: () -> Void
    @State private var document: PDFDocument?
    @State private var attemptedOpen = false
    @State private var page = 0
    @State private var jump: PDFPageRequest?
    @State private var showsHUD = false
    @State private var showsScrubber = false
    @State private var isScrubbing = false
    @State private var hudInteractionToken = UUID()
    @State private var catalog = false
    @State private var style = false

    static func chapterIndex(for page: Int, chapters: [Chapter]) -> Int {
        chapters.indices.filter { (chapters[$0].remoteIndex ?? 0) <= page }
            .max { (chapters[$0].remoteIndex ?? 0) < (chapters[$1].remoteIndex ?? 0) } ?? 0
    }

    static func startPage(in book: Book, requestedChapter: Int?, pageCount: Int) -> Int {
        let last = max(0, pageCount - 1)
        if let index = requestedChapter, book.chapters.indices.contains(index) {
            return min(last, max(0, book.chapters[index].remoteIndex ?? 0))
        }
        let offset = book.progress.scrollOffset
        return offset.isFinite ? Int(min(Double(last), max(0, offset))) : 0
    }

    private var currentChapter: Int { Self.chapterIndex(for: page, chapters: book.chapters) }

    static func canvasHex(for themeBackgroundHex: String) -> String {
        switch themeBackgroundHex.uppercased() {
        case "#161719", "#1B1D1F":
            return "#161719"
        default:
            return "#F3F4F6"
        }
    }

    var body: some View {
        GeometryReader { geo in
            let theme = store.readerTheme
            let canvasHex = Self.canvasHex(for: theme.backgroundHex)
            let overlay = ReaderOverlayLayout(size: geo.size, trailingSafeArea: geo.safeAreaInsets.trailing,
                                              topSafeArea: geo.safeAreaInsets.top, bottomSafeArea: geo.safeAreaInsets.bottom)
            let size = overlay.readingSize(showsHUD: showsHUD, showsScrubber: showsScrubber)
            let layout = ReaderViewportLayout(size: size, divisions: geo.readerDivisions, mode: .paged,
                                              dualPage: theme.effectiveDualPageWhenUnfolded, viewportWidth: geo.size.width)
            let spread = layout.isSpread && geo.size.width > geo.size.height
            let fullVerticalHeight = size.height + geo.safeAreaInsets.top + (showsScrubber ? 0 : geo.safeAreaInsets.bottom)
            ZStack(alignment: .topLeading) {
                Color(hex: canvasHex).ignoresSafeArea()
                if let document {
                    let baseRegion = spread || geo.readerDivisions.isEmpty ? CGRect(origin: .zero, size: size) : layout.left
                    let region = CGRect(
                        x: baseRegion.minX,
                        y: baseRegion.minY - geo.safeAreaInsets.top,
                        width: baseRegion.width,
                        height: max(baseRegion.height, fullVerticalHeight)
                    )
                    NativePDF(document: document, mode: theme.readingMode, spread: spread,
                              paper: canvasHex,
                              verticalPadding: (top: max(6, geo.safeAreaInsets.top * 0.45),
                                                bottom: max(6, (showsScrubber ? 6 : geo.safeAreaInsets.bottom * 0.45))),
                              request: jump, changed: record)
                        .frame(width: region.width, height: region.height)
                        .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                            if abs(tap.location.x - region.width / 2) < region.width * 0.25 {
                                setHUDVisible(!showsHUD)
                            } else if theme.readingMode == .paged {
                                let direction = tap.location.x < region.width / 2 ? -1 : 1
                                let step = spread && page != 0 ? 2 : 1
                                go(to: page + step * direction)
                            }
                        })
                        .position(x: region.midX, y: region.midY)
                        .accessibilityAction(named: "显示阅读工具") { setHUDVisible(true) }
                    if showsHUD {
                        ReaderOverlayViews(layout: overlay, title: book.title, index: page, count: document.pageCount,
                                           isPDF: true, itemTitle: { target in
                                               let chapter = Self.chapterIndex(for: target, chapters: book.chapters)
                                               return book.chapters.indices.contains(chapter) ? book.chapters[chapter].title : ""
                                           }, mode: theme.readingMode, showsScrubber: $showsScrubber, isScrubbing: $isScrubbing,
                                           interact: resetHUDTimer, close: close, catalog: { catalog = true },
                                           toggleMode: toggleMode, style: { style = true }, jump: go,
                                           hasCatalog: !book.chapters.isEmpty)
                    }
                } else if attemptedOpen {
                    VStack(spacing: 16) {
                        EmptyStateView(systemImage: "doc.questionmark", title: "无法打开 PDF",
                                       subtitle: "本地原文件缺失或无法读取，请重新导入。")
                        Button(action: close) {
                            Label("返回书架", systemImage: "chevron.backward")
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }
            .ignoresSafeArea(.container, edges: overlay.usesSystemRail ? [.top, .bottom, .trailing] : [.top, .bottom])
        }
        .readerHUDAutoHide(interaction: hudInteractionToken,
                           enabled: showsHUD && document != nil && !catalog && !style && !isScrubbing) {
            showsHUD = false
            showsScrubber = false
        }
        .preferredColorScheme(["#161719", "#1B1D1F"].contains(store.readerTheme.backgroundHex.uppercased()) ? .dark : nil)
        .task(id: book.resolvedLocalURL) {
            document = book.resolvedLocalURL.flatMap(PDFDocument.init(url:))
            if let document, document.pageCount > 0, !document.isLocked {
                page = Self.startPage(in: book, requestedChapter: initialChapterIndex, pageCount: document.pageCount)
                jump = PDFPageRequest(index: page)
                record(page)
            } else { document = nil }
            attemptedOpen = true
        }
        .sheet(isPresented: $catalog) {
            NavigationStack {
                List(Array(book.chapters.enumerated()), id: \.element.id) { index, chapter in
                    Button {
                        go(to: chapter.remoteIndex ?? 0)
                        catalog = false
                    } label: {
                        HStack {
                            Text(chapter.title)
                            Spacer()
                            if index == currentChapter { Image(systemName: "checkmark") }
                        }
                    }
                }.navigationTitle("目录").toolbar { Button("完成") { catalog = false } }
            }.frame(minWidth: 280, minHeight: 300)
        }
        .sheet(isPresented: $style, onDismiss: store.saveMetadata) { ReaderStylePanel(pdf: true) }
        .onDisappear { checkpoint() }
        .onChange(of: scenePhase) { _, phase in if phase != .active { checkpoint() } }
    }

    private func resetHUDTimer() {
        hudInteractionToken = UUID()
    }

    private func setHUDVisible(_ visible: Bool) {
        resetHUDTimer()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
            showsHUD = visible
            if !visible { showsScrubber = false }
        }
    }

    private func toggleMode() {
        store.readerTheme.readingMode = store.readerTheme.readingMode == .paged ? .scroll : .paged
        store.saveMetadata()
    }

    private func go(to target: Int) {
        guard let document, document.pageCount > 0 else { return }
        resetHUDTimer()
        jump = PDFPageRequest(index: min(max(0, target), document.pageCount - 1))
    }

    private func fraction(_ index: Int, _ count: Int) -> Double {
        ReaderProgressDisplay.fraction(index: index, count: count, chapterFraction: nil)
    }

    private func record(_ index: Int) {
        guard let document, (0..<document.pageCount).contains(index) else { return }
        if showsHUD && page != index { resetHUDTimer() }
        page = index
        store.updateProgress(bookID: book.id, chapterIndex: currentChapter,
                             percentage: fraction(index, document.pageCount), scrollOffset: Double(index))
    }

    private func checkpoint() {
        store.commitReadingProgress(bookID: book.id)
        Task {
            do { try await store.flushScheduledSave() }
            catch { store.activityMessage = "保存失败：\(error.localizedDescription)" }
        }
    }
}

private struct PDFPageRequest {
    var id = UUID()
    let index: Int
}

private final class FittedPDFView: PDFView {
    private var lastFittedSize: CGSize = .zero
    private var lastAutoScale: CGFloat = 0

    #if os(iOS)
    var lookup = LookupAction()
    override func buildMenu(with builder: any UIMenuBuilder) {
        super.buildMenu(with: builder)
        guard builder.system == UIMenuSystem.context, let selection = currentSelection,
              let text = selection.string, let page = selection.pages.first else { return }
        let rect = convert(selection.bounds(for: page), from: page)
        let items = lookup.actions(text: text, view: self, rect: rect)
        guard !items.isEmpty else { return }
        builder.insertChild(UIMenu(options: .displayInline, children: items), atStartOfMenu: .root)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        refitIfNeeded()
    }
    #else
    let presenter = MacLookupPresenter()
    override func menu(for event: NSEvent) -> NSMenu? {
        let base = super.menu(for: event)
        guard let selection = currentSelection, let text = selection.string,
              let page = selection.pages.first else { return base }
        return presenter.extend(base, text: text, source: self, rect: convert(selection.bounds(for: page), from: page))
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { presenter.close() }
        super.viewWillMove(toWindow: newWindow)
    }
    override func layout() {
        super.layout()
        refitIfNeeded()
    }
    #endif

    func refitIfNeeded(force: Bool = false) {
        guard bounds.width > 0, bounds.height > 0, document != nil else { return }
        guard force || bounds.size != lastFittedSize else { return }
        let wasAutoFitted = lastAutoScale == 0 || abs(scaleFactor - lastAutoScale) <= 0.02
        lastFittedSize = bounds.size
        guard autoScales, wasAutoFitted else { return }
        let fit = scaleFactorForSizeToFit
        if fit > 0 {
            minScaleFactor = fit * 0.85
            maxScaleFactor = max(fit * 4, 4)
            scaleFactor = fit
            lastAutoScale = fit
        }
    }
}

private struct NativePDF {
    #if os(iOS)
    @Environment(\.readerLookup) var lookup
    #endif
    let document: PDFDocument
    let mode: ReaderReadingMode
    let spread: Bool
    let paper: String
    let verticalPadding: (top: CGFloat, bottom: CGFloat)
    let request: PDFPageRequest?
    var changed: (Int) -> Void

    @MainActor
    final class Coordinator: NSObject {
        weak var view: FittedPDFView?
        var requestID: UUID?
        weak var requestedPage: PDFPage?
        var configuring = false
        var pageController = false
        var paper: String?
        var changed: ((Int) -> Void)?

        @objc func pageDidChange() {
            guard !configuring, let view, let page = view.currentPage,
                  let document = view.document else { return }
            if let requestedPage, view.displayMode == .twoUp, view.visiblePages.contains(requestedPage) {
                changed?(document.index(for: requestedPage))
            } else {
                requestedPage = nil
                changed?(document.index(for: page))
            }
        }
    }

    @MainActor func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor private func make(_ coordinator: Coordinator) -> FittedPDFView {
        let view = FittedPDFView()
        view.displaysPageBreaks = true
        view.pageShadowsEnabled = true
        coordinator.view = view
        NotificationCenter.default.addObserver(coordinator, selector: #selector(Coordinator.pageDidChange),
                                               name: .PDFViewPageChanged, object: view)
        return view
    }

    @MainActor private func update(_ view: FittedPDFView, _ coordinator: Coordinator) {
        coordinator.changed = changed
        coordinator.configuring = true
        defer { coordinator.configuring = false }
        #if os(iOS)
        view.lookup = lookup
        #else
        view.presenter.dark = ["#161719", "#1B1D1F"].contains(paper.uppercased())
        #endif
        let display: PDFDisplayMode = spread ? (mode == .paged ? .twoUp : .twoUpContinuous)
                                             : (mode == .paged ? .singlePage : .singlePageContinuous)
        let newDocument = view.document !== document
        let layoutChanged = newDocument || view.displayMode != display || view.displaysAsBook != spread
        let previous = view.currentPage
        #if os(iOS)
        view.pageBreakMargins = UIEdgeInsets(top: verticalPadding.top, left: 8, bottom: verticalPadding.bottom, right: 8)
        #else
        view.pageBreakMargins = NSEdgeInsets(top: verticalPadding.top, left: 8, bottom: verticalPadding.bottom, right: 8)
        #endif
        if layoutChanged {
            #if os(iOS)
            let controller = mode == .paged && !spread
            if coordinator.pageController != controller {
                view.usePageViewController(controller)
                coordinator.pageController = controller
            }
            #endif
            view.displayMode = display
            view.displaysAsBook = spread
            view.displayDirection = mode == .paged ? .horizontal : .vertical
            if newDocument { view.document = document }
            view.autoScales = true
            view.refitIfNeeded(force: true)
        }
        if coordinator.paper != paper {
            #if os(macOS)
            view.backgroundColor = NSColor(Color(hex: paper))
            #else
            view.backgroundColor = UIColor(Color(hex: paper))
            #endif
            coordinator.paper = paper
        }
        if let request, request.id != coordinator.requestID, let page = document.page(at: request.index) {
            coordinator.requestID = request.id
            coordinator.requestedPage = page
            view.go(to: page)
            // PDFKit may keep the same leading page when jumping within a spread.
            Task { @MainActor in coordinator.pageDidChange() }
        } else if layoutChanged, !newDocument, let previous { view.go(to: previous) }
    }
}

#if os(iOS)
extension NativePDF: UIViewRepresentable {
    func makeUIView(context: Context) -> FittedPDFView { make(context.coordinator) }
    func updateUIView(_ view: FittedPDFView, context: Context) { update(view, context.coordinator) }
}
#else
extension NativePDF: NSViewRepresentable {
    func makeNSView(context: Context) -> FittedPDFView { make(context.coordinator) }
    func updateNSView(_ view: FittedPDFView, context: Context) { update(view, context.coordinator) }
}
#endif
