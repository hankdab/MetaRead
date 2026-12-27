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
    @State private var bilingual = false
    @State private var assistantSettings = false
    @State private var formula: PDFFormulaNote?
    @StateObject private var translation = PDFBilingualSession()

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

    private var originalReader: some View {
        GeometryReader { geo in
            let theme = store.readerTheme
            let canvasHex = Self.canvasHex(for: theme.backgroundHex)
            let overlay = ReaderOverlayLayout(size: geo.size, trailingSafeArea: geo.safeAreaInsets.trailing,
                                              topSafeArea: geo.safeAreaInsets.top, bottomSafeArea: geo.safeAreaInsets.bottom)
            // Float the tools over the page. Opening a menu must not refit or shift the document.
            let size = geo.size
            let layout = ReaderViewportLayout(size: size, divisions: geo.readerDivisions, mode: .paged,
                                              dualPage: theme.effectiveDualPageWhenUnfolded, viewportWidth: geo.size.width)
            let spread = layout.isSpread && geo.size.width > geo.size.height
            let fullVerticalHeight = size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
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
                                                bottom: max(6, geo.safeAreaInsets.bottom * 0.45)),
                              request: jump, currentPage: page, changed: { index in if !bilingual { record(index) } },
                              turnSpread: { turn($0, spread: true) },
                              explain: { selection, point in
                                  let origin = geo.frame(in: .global).origin
                                  presentFormula(selection, CGPoint(x: point.x + region.minX + origin.x,
                                                                    y: point.y + region.minY + origin.y))
                              })
                        #if os(iOS)
                        // Replacing a live PDFKit page controller can re-enter SwiftUI's focus update.
                        .id(theme.readingMode == .paged && !spread)
                        #endif
                        .frame(width: region.width, height: region.height)
                        .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                            if abs(tap.location.x - region.width / 2) < region.width * 0.25 {
                                setHUDVisible(!showsHUD)
                            } else if theme.readingMode == .paged {
                                let direction = tap.location.x < region.width / 2 ? -1 : 1
                                turn(direction, spread: spread)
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
                                           hasCatalog: !book.chapters.isEmpty, bilingualPDF: openBilingual)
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
    }

    var body: some View {
        Group {
            if bilingual, let document {
                PDFBilingualView(session: translation, theme: store.readerTheme,
                                 pageCount: document.pageCount, move: moveBilingual,
                                 settings: { assistantSettings = true }, done: closeBilingual, explain: presentFormula)
                .sheet(isPresented: $assistantSettings, onDismiss: prepareBilingual) {
                    NavigationStack {
                        ReadingAssistantSettings()
                            .toolbar { Button("完成") { assistantSettings = false } }
                    }
                    #if os(macOS)
                    .frame(minWidth: 420, idealWidth: 510, minHeight: 440, idealHeight: 540)
                    #endif
                }
            } else {
                originalReader
            }
        }
        .modifier(PDFFormulaPresentation(note: $formula))
        .readerHUDAutoHide(interaction: hudInteractionToken,
                           enabled: showsHUD && document != nil && !catalog && !style && !isScrubbing) {
            showsHUD = false
            showsScrubber = false
        }
        .preferredColorScheme(["#161719", "#1B1D1F"].contains(store.readerTheme.backgroundHex.uppercased()) ? .dark : nil)
        .task(id: book.resolvedLocalURL) {
            formula?.cancel()
            formula = nil
            translation.reset()
            document = book.resolvedLocalURL.flatMap(PDFDocument.init(url:))
            if let document, document.pageCount > 0, !document.isLocked {
                page = Self.startPage(in: book, requestedChapter: initialChapterIndex, pageCount: document.pageCount)
                jump = PDFPageRequest(index: page)
                record(page)
                if bilingual { prepareBilingual() }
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
        .onDisappear { translation.cancel(); checkpoint() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { checkpoint() }
            if phase == .background { translation.cancel() }
        }
    }

    private func presentFormula(_ selection: PDFFormulaSelection, _ point: CGPoint) {
        setHUDVisible(false)
        formula?.cancel()
        formula = PDFFormulaNote(selection, point: point)
    }

    private func openBilingual() {
        setHUDVisible(false)
        jump = PDFPageRequest(index: page)
        prepareBilingual()
        bilingual = true
    }

    private func prepareBilingual() {
        guard let source = document?.page(at: page) else { return }
        translation.prepare(source, index: page)
    }

    private func moveBilingual(_ index: Int) {
        guard let document, (0..<document.pageCount).contains(index), page != index else { return }
        record(index)
        jump = PDFPageRequest(index: index)
        prepareBilingual()
    }

    private func closeBilingual() {
        translation.cancel()
        jump = PDFPageRequest(index: page)
        bilingual = false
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

    private func turn(_ step: Int, spread: Bool) {
        guard !bilingual, formula == nil, !isScrubbing, store.readerTheme.readingMode == .paged,
              let document, let target = PDFPageTurn.destination(from: page, step: step,
                  count: document.pageCount, spread: spread) else { return }
        go(to: target)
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
    var explain: ((PDFFormulaSelection, CGPoint) -> Void)?
    var turnSpread: ((Int) -> Void)?

    private var canTurnSpread: Bool {
        guard displayMode == .twoUp, currentSelection?.string?.isEmpty != false else { return false }
        return PDFPageTurn.isFitted(scale: scaleFactor, estimated: scaleFactorForSizeToFit,
                                    applied: lastAutoScale)
    }

    func addReaderGestures() {
        #if os(iOS)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(formulaPress(_:)))
        hold.cancelsTouchesInView = false
        hold.delegate = gestureDelegate
        let swipe = UIPanGestureRecognizer(target: self, action: #selector(panSpread(_:)))
        swipe.maximumNumberOfTouches = 1
        swipe.cancelsTouchesInView = false
        swipe.delegate = gestureDelegate
        swipe.require(toFail: hold)
        addGestureRecognizer(swipe)
        #else
        let hold = NSPressGestureRecognizer(target: self, action: #selector(formulaPress(_:)))
        let trackpad = PDFTrackpadArea.Surface(frame: bounds)
        trackpad.autoresizingMask = [.width, .height]
        trackpad.turn = { [weak self] step in
            guard let self, canTurnSpread else { return }
            turnSpread?(step)
        }
        addSubview(trackpad)
        #endif
        hold.minimumPressDuration = 0.47
        addGestureRecognizer(hold)
    }

    #if os(iOS)
    private var trackingSpread = false

    @objc private func panSpread(_ sender: UIPanGestureRecognizer) {
        switch sender.state {
        case .began:
            trackingSpread = canTurnSpread && sender.numberOfTouches == 1
        case .changed:
            if sender.numberOfTouches != 1 || !canTurnSpread { trackingSpread = false }
        case .ended:
            defer { trackingSpread = false }
            guard trackingSpread, canTurnSpread else { return }
            let delta = sender.translation(in: self), speed = sender.velocity(in: self)
            if let step = PDFPageTurn.direction(translation: CGSize(width: delta.x, height: delta.y),
                                                velocity: CGSize(width: speed.x, height: speed.y)) {
                turnSpread?(step)
            }
        default:
            trackingSpread = false
        }
    }

    @objc private func formulaPress(_ sender: UILongPressGestureRecognizer) {
        if sender.state == .began { showFormula(at: sender.location(in: self)) }
    }
    #else
    @objc private func formulaPress(_ sender: NSPressGestureRecognizer) {
        if sender.state == .began { showFormula(at: sender.location(in: self)) }
    }
    #endif

    private func formula(at point: CGPoint) -> PDFFormulaSelection? {
        guard let page = page(for: point, nearest: false), PDFFormulaSelection.permitted(page) else { return nil }
        let location = convert(point, to: page)
        let rows = PDFBilingualText.analyze(page)
        // A long press on ordinary selectable prose must still select text.
        let onText = rows.prose.contains { $0.bounds.insetBy(dx: -1, dy: -2).contains(location) }
        return PDFFormulaSelection.locate(on: page, at: location, formulas: rows.formulas,
                                          prose: rows.prose, allowManual: !onText)
    }

    private func showFormula(at point: CGPoint) {
        guard let selection = formula(at: point) else { return }
        var position = point
        #if os(macOS)
        if !isFlipped { position.y = bounds.maxY - point.y }
        #endif
        explain?(selection, position)
    }

    #if os(iOS)
    private let gestureDelegate = PDFGestureDelegate()
    // SwiftUI already provides the reading bounds. Do not let PDFKit reserve Duo's
    // hidden status column a second time when fitting the current page.
    override var safeAreaInsets: UIEdgeInsets {
        var insets = super.safeAreaInsets
        if ReaderViewportLayout.hasSideStatusArea(size: bounds.size,
              insets: EdgeInsets(top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)) {
            insets.right = 0
        }
        return insets
    }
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
        var base = super.menu(for: event)
        let location = convert(event.locationInWindow, from: nil)
        if formula(at: location) != nil {
            if base == nil { base = NSMenu() }
            let item = NSMenuItem(title: "解释公式…", action: #selector(explainMenu(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = NSValue(point: location)
            base?.insertItem(item, at: 0)
        }
        guard let selection = currentSelection, let text = selection.string,
              let page = selection.pages.first else { return base }
        return presenter.extend(base, text: text, source: self, rect: convert(selection.bounds(for: page), from: page))
    }
    @objc private func explainMenu(_ item: NSMenuItem) {
        if let value = item.representedObject as? NSValue { showFormula(at: value.pointValue) }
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

#if os(iOS)
private final class PDFGestureDelegate: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        let velocity = pan.velocity(in: pan.view)
        return (pan.view as? PDFView)?.displayMode == .twoUp && abs(velocity.x) > abs(velocity.y)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool { true }
}
#endif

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
    let currentPage: Int
    var changed: (Int) -> Void
    var turnSpread: (Int) -> Void
    var explain: (PDFFormulaSelection, CGPoint) -> Void

    @MainActor
    final class Coordinator: NSObject {
        weak var view: FittedPDFView?
        var requestID: UUID?
        weak var requestedPage: PDFPage?
        var restoring = false
        var configuring = false
        var paper: String?
        var changed: ((Int) -> Void)?

        @objc func pageDidChange() {
            guard !configuring, !restoring, let view, let page = view.currentPage,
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
        #if os(iOS)
        if mode == .paged && !spread { view.usePageViewController(true) }
        #endif
        view.addReaderGestures()
        view.displaysPageBreaks = true
        view.pageShadowsEnabled = true
        coordinator.view = view
        NotificationCenter.default.addObserver(coordinator, selector: #selector(Coordinator.pageDidChange),
                                               name: .PDFViewPageChanged, object: view)
        return view
    }

    @MainActor private func update(_ view: FittedPDFView, _ coordinator: Coordinator) {
        coordinator.changed = changed
        view.explain = explain
        view.turnSpread = turnSpread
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
        // A swipe can move past the last explicit jump. Restore what is actually on screen.
        if let request, request.id != coordinator.requestID,
           let page = document.page(at: newDocument ? currentPage : request.index) {
            coordinator.requestID = request.id
            coordinator.requestedPage = page
            #if os(iOS)
            // A new scrolling view first lays out at page one. Wait for its content
            // size before seeking, and ignore that transient page notification.
            coordinator.restoring = newDocument && currentPage > 0
            if coordinator.restoring {
                Task { @MainActor [weak view, weak coordinator] in
                    guard let view, let coordinator, coordinator.requestID == request.id else { return }
                    view.layoutIfNeeded()
                    view.go(to: page)
                    if view.displayMode == .singlePageContinuous {
                        view.layoutIfNeeded()
                        // PDFKit can align the bottom of a fitted page, clipping its
                        // heading. Correct only the shortfall measured in view points.
                        let top = view.convert(page.bounds(for: view.displayBox), from: page).minY
                        var ancestor = view.documentView?.superview
                        while let parent = ancestor, parent !== view, top < -1 {
                            if let scroll = parent as? UIScrollView {
                                var offset = scroll.contentOffset
                                offset.y = max(-scroll.adjustedContentInset.top, offset.y + top)
                                scroll.setContentOffset(offset, animated: false)
                                break
                            }
                            ancestor = parent.superview
                        }
                    }
                    coordinator.restoring = false
                    coordinator.pageDidChange()
                }
                return
            }
            #endif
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
    static func dismantleUIView(_ view: FittedPDFView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
        coordinator.changed = nil
        coordinator.requestID = nil
    }
}
#else
extension NativePDF: NSViewRepresentable {
    func makeNSView(context: Context) -> FittedPDFView { make(context.coordinator) }
    func updateNSView(_ view: FittedPDFView, context: Context) { update(view, context.coordinator) }
}

/// Two-finger trackpad swipes arrive as phased scroll events, not mouse drags.
struct PDFTrackpadArea: NSViewRepresentable {
    let turn: (Int) -> Void

    func makeNSView(context: Context) -> Surface { Surface() }
    func updateNSView(_ view: Surface, context: Context) { view.turn = turn }

    final class Surface: NSView {
        var turn: ((Int) -> Void)?
        private var monitor: Any?
        private var distance: CGSize?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            distance = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.observe(event)
                return event
            }
        }

        private func observe(_ event: NSEvent) {
            guard event.momentumPhase.isEmpty, !event.phase.isEmpty,
                  event.window === window, window?.isKeyWindow == true, !isHiddenOrHasHiddenAncestor,
                  event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
                  !event.phase.contains(.cancelled) else { distance = nil; return }
            if event.phase.contains(.began) {
                distance = bounds.contains(convert(event.locationInWindow, from: nil)) ? .zero : nil
            }
            guard var delta = distance else { return }
            delta.width += event.scrollingDeltaX
            delta.height += event.scrollingDeltaY
            distance = delta
            if event.phase.contains(.ended) {
                distance = nil
                if let step = PDFPageTurn.direction(translation: delta) { turn?(step) }
            }
        }
    }
}
#endif
