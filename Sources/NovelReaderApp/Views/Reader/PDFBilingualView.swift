import SwiftUI
import PDFKit

/// Keep the controls with the text so a hinge cannot bisect them.
struct PDFBilingualLayout: Equatable {
    let original: CGRect?
    let text: CGRect

    init(size: CGSize, divisions: [CGRect]) {
        let bounds = CGRect(origin: .zero, size: size)
        let fold = divisions.map { $0.intersection(bounds) }.first {
            !$0.isNull && !$0.isEmpty &&
            (($0.height > size.height * 0.7 && $0.minX > 100 && bounds.maxX - $0.maxX > 100) ||
             ($0.width > size.width * 0.7 && $0.minY > 90 && bounds.maxY - $0.maxY > 90))
        }
        if let fold {
            let vertical = fold.height >= fold.width
            let parts = bounds.divided(atDistance: vertical ? fold.minX : fold.minY,
                                       from: vertical ? .minXEdge : .minYEdge)
            let first = parts.slice
            let second = parts.remainder.divided(atDistance: vertical ? fold.width : fold.height,
                                                 from: vertical ? .minXEdge : .minYEdge).remainder
            if first.width >= 236, second.width >= 270, first.height >= 176, second.height >= 212 {
                original = first
                text = second
            } else {
                original = nil
                text = first.width * first.height > second.width * second.height ? first : second
            }
        } else if size.width >= 680 {
            let middle = floor(size.width * 0.5)
            original = CGRect(x: 0, y: 0, width: middle, height: size.height)
            text = CGRect(x: middle, y: 0, width: size.width - middle, height: size.height)
        } else {
            original = nil
            text = bounds
        }
    }
}

struct PDFBilingualView: View {
    typealias Mode = PDFTranslationOverlay.Mode
    @ObservedObject var session: PDFBilingualSession
    let theme: ReaderTheme
    let pageCount: Int
    let move: (Int) -> Void
    let settings: () -> Void
    let done: () -> Void
    let explain: (PDFFormulaSelection, CGPoint) -> Void

    @State private var mode: Mode = .translated
    @State private var zoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1
    @GestureState private var drag: CGSize = .zero
    @State private var detail: LineDetail?
    @State private var origins: [Mode: CGPoint] = [:]
    @Environment(\.dynamicTypeSize) private var typeSize

    private struct LineDetail: Identifiable {
        let id: Int
        let translation: String
    }

    private var ink: Color { Color(hex: theme.foregroundHex) }
    private var paper: Color { Color(hex: theme.backgroundHex) }
    private var page: Int { session.index }
    private var ready: Bool { session.phase == .translated }
    private var hasGaps: Bool {
        mode != .original && (session.overlay?.placements(mode).count ?? 0) < session.regions.count
    }

    var body: some View {
        GeometryReader { geo in
            let layout = PDFBilingualLayout(size: geo.size, divisions: geo.readerDivisions)
            let left = layout.original
            let right = layout.text
            let viewport = CGSize(width: min(left?.width ?? right.width, right.width),
                                  height: max(1, min(left?.height ?? right.height, right.height) - 104))
            ZStack(alignment: .topLeading) {
                paper.ignoresSafeArea()
                if let left {
                    VStack(spacing: 0) {
                        Text("原版").font(.headline).frame(height: 52)
                        Divider()
                        canvas(mode: .original, viewport: viewport)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                        Divider()
                        Text(zoom > 1 ? "拖动平移 · 双击还原" : "左右滑动翻页 · 双击放大")
                            .font(.caption).foregroundStyle(ink.opacity(0.75)).frame(height: 48)
                    }
                    .frame(width: left.width, height: left.height)
                    .position(x: left.midX, y: left.midY)
                }
                VStack(spacing: 0) {
                    toolbar(split: left != nil)
                    Divider()
                    if ready {
                        canvas(mode: mode == .original && left != nil ? .translated : mode, viewport: viewport)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        if left == nil && viewport.height > 410 && !typeSize.isAccessibilitySize {
                            canvas(mode: .original, viewport: CGSize(width: viewport.width,
                                height: viewport.height * 0.49))
                        }
                        ScrollView {
                            requestPanel.padding(.horizontal, 20).padding(.vertical, 20)
                                .frame(maxWidth: 440).frame(maxWidth: .infinity)
                        }
                        .frame(maxHeight: 270)
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                        .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded(swipe))
                    }
                    Divider()
                    pagination.frame(height: 48)
                }
                .frame(width: right.width, height: right.height)
                .position(x: right.midX, y: right.midY)
            }
            .foregroundStyle(ink)
            .tint(ink)
            #if os(macOS)
            .background { PDFTrackpadArea(turn: turn) }
            #endif
            .onChange(of: geo.size) { _, _ in resetZoom() }
            .onChange(of: left != nil) { _, split in
                if split && mode == .original { mode = .translated }
            }
            .onChange(of: page) { _, _ in
                resetZoom()
                detail = nil
                if mode == .original { mode = .translated }
            }
        }
        .popover(item: $detail) { item in
            ScrollView {
                Text(verbatim: item.translation)
                    .font(.system(.body, design: .serif))
                    .lineSpacing(5)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            }
            .frame(minWidth: 245, idealWidth: 330, minHeight: 110, idealHeight: 180)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }

    private func resetZoom() { zoom = 1; pan = .zero }

    private func turn(_ step: Int) {
        guard zoom == 1, magnification == 1, detail == nil,
              let target = PDFPageTurn.destination(from: page, step: step, count: pageCount,
                                                    spread: false) else { return }
        move(target)
    }

    private func swipe(_ value: DragGesture.Value) {
        guard let step = PDFPageTurn.direction(translation: value.translation,
                                               velocity: value.velocity) else { return }
        turn(step)
    }

    private func toolbar(split: Bool) -> some View {
        HStack(spacing: 4) {
            Button(action: done) {
                Image(systemName: "chevron.backward")
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("返回原版 PDF")
            .help("返回原版 PDF")
            .keyboardShortcut(.cancelAction)
            Spacer(minLength: 0)
            if ready {
                let modes: [Mode] = split ? [.translated, .between] : Mode.allCases
                if typeSize.isAccessibilitySize {
                    Menu(mode.rawValue) {
                        ForEach(modes, id: \.self) { option in
                            Button(option.rawValue) { mode = option }
                        }
                    }
                } else {
                    Picker("对照方式", selection: $mode) {
                        ForEach(modes, id: \.self) { option in Text(option.rawValue).tag(option) }
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(maxWidth: 236)
                }
            } else {
                Text("双语对照").font(.headline).lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            Button(action: settings) {
                Image(systemName: "slider.horizontal.3")
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("翻译设置")
            .help("翻译设置")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8)
        .frame(height: 52)
    }

    @ViewBuilder private func canvas(mode: Mode, viewport: CGSize) -> some View {
        if let pdf = session.page, let source = pdf.pageRef, pdf.rotation == 0,
           pdf.bounds(for: .cropBox).height > 0, pdf.bounds(for: .cropBox).width > 0 {
            let crop = pdf.bounds(for: .cropBox)
            let current = CGSize(width: pan.width + drag.width, height: pan.height + drag.height)
            let position = PDFPageTransform(crop: crop, size: viewport, zoom: zoom * magnification, drag: current)
            let draws = session.overlay?.placements(mode) ?? []
            Canvas { context, _ in
                context.withCGContext { graphics in
                    position.draw(source, in: graphics, placements: draws, annotations: pdf.annotations)
                }
            }
            .frame(width: viewport.width, height: viewport.height)
            .clipped()
            .contentShape(Rectangle())
            .overlay {
                GeometryReader { geo in
                    Color.clear.allowsHitTesting(false)
                        .onAppear { origins[mode] = geo.frame(in: .global).origin }
                        .onChange(of: geo.frame(in: .global).origin) { _, new in origins[mode] = new }
                }
            }
            .accessibilityAction(named: "解释公式") {
                let target = session.formulas.first.map { position.screenRect($0.bounds) } ?? position.page
                showFormula(at: CGPoint(x: target.midX, y: target.midY), mode: mode, position: position)
            }
            .accessibilityRepresentation {
                VStack {
                    ForEach(session.regions.indices, id: \.self) { i in
                        if mode != .translated || !ready { Text(verbatim: session.regions[i].text) }
                        if mode != .original && session.translations.indices.contains(i) {
                            Text(verbatim: session.translations[i])
                        }
                    }
                }
            }
            .gesture(MagnifyGesture().updating($magnification) { value, state, _ in
                state = value.magnification
            }.onEnded { value in
                zoom = max(1, min(5, zoom * value.magnification))
                pan = PDFPageTransform(crop: crop, size: viewport, zoom: zoom, drag: pan).offset
            })
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.48, maximumDistance: 10)
                .sequenced(before: DragGesture(minimumDistance: 0))
                .exclusively(before: DragGesture(minimumDistance: 10))
                .updating($drag) { value, state, _ in
                    if case .second(let drag) = value { state = drag.translation }
                }
                .onEnded { value in
                    switch value {
                    case .first(.second(true, let hold?)):
                        showFormula(at: hold.startLocation, mode: mode, position: position)
                    case .first: break
                    case .second(let drag):
                        if zoom == 1 { swipe(drag) }
                        else {
                            let moved = CGSize(width: pan.width + drag.translation.width,
                                               height: pan.height + drag.translation.height)
                            pan = PDFPageTransform(crop: crop, size: viewport, zoom: zoom, drag: moved).offset
                        }
                    }
                })
            .simultaneousGesture(SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture())
                .onEnded { value in
                    switch value {
                    case .first(let double):
                        if zoom > 1 { resetZoom() }
                        else {
                            zoom = 2.4
                            let offset = CGSize(width: (viewport.width / 2 - double.location.x) * zoom,
                                                height: (viewport.height / 2 - double.location.y) * zoom)
                            pan = PDFPageTransform(crop: crop, size: viewport, zoom: zoom, drag: offset).offset
                        }
                    case .second(let tap):
                        let point = position.pagePoint(tap.location)
                        let index = draws.first { $0.frame.contains(point) }?.index ??
                            session.regions.firstIndex { $0.bounds.insetBy(dx: -1, dy: -1).contains(point) }
                        if let index, session.translations.indices.contains(index) {
                            detail = LineDetail(id: index, translation: session.translations[index])
                        }
                    }
                })
        } else {
            Color.clear.frame(maxHeight: .infinity).contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded(swipe))
        }
    }

    private func showFormula(at point: CGPoint, mode: Mode, position: PDFPageTransform) {
        guard let source = session.page,
              let selection = PDFFormulaSelection.locate(on: source, at: position.pagePoint(point),
                                                         formulas: session.formulas, prose: session.regions) else { return }
        let origin = origins[mode] ?? .zero
        explain(selection, CGPoint(x: origin.x + point.x, y: origin.y + point.y))
    }

    private var pagination: some View {
        HStack(spacing: 0) {
            pageArrow(-1)
            Spacer(minLength: 0)
            VStack(spacing: 2) {
                if ready && !typeSize.isAccessibilitySize {
                    Text(hasGaps ? "点原文看译文 · 长按解释公式" : "轻点看译文 · 长按解释公式")
                        .font(.caption).foregroundStyle(ink.opacity(0.82)).lineLimit(1).minimumScaleFactor(0.7)
                }
                Text("\(max(1, page + 1)) / \(pageCount)")
                    .font(.subheadline.monospacedDigit())
                    .accessibilityLabel("第 \(page + 1) 页，共 \(pageCount) 页")
                    .lineLimit(1).minimumScaleFactor(0.65)
            }
            Spacer(minLength: 0)
            pageArrow(1)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 12)
        .padding(.vertical, 2)
    }

    private func pageArrow(_ step: Int) -> some View {
        let backwards = step < 0
        return Button { move(page + step) } label: {
            Image(systemName: backwards ? "arrow.left" : "arrow.right")
                .frame(width: 48, height: 44).contentShape(Rectangle())
        }
        .disabled(!(0..<pageCount).contains(page + step))
        .accessibilityLabel(backwards ? "上一页" : "下一页")
        .help(backwards ? "上一页" : "下一页")
    }

    @ViewBuilder private var requestPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch session.phase {
            case .scanning:
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("正在本机识别扫描页…").font(.headline)
                    Spacer(minLength: 0)
                    Button("取消", action: session.cancel).frame(minHeight: 44)
                }
                Text("不会上传页面图片。首次识别可能需要一些时间。").font(.subheadline)
            case .scanFailed:
                notice("本机识别未完成", "请稍后重试。仍可长按公式，核对选区后单独解释。")
                primary("重新识别", action: session.retryScan)
            case .restricted:
                notice("本页禁止复制", "这份 PDF 限制文字提取。请返回原版阅读。")
            case .unsupported:
                notice("本页不支持原位翻译", "旋转页或缺少可用页面坐标。请返回原版查看。")
            case .unavailable:
                notice("本页没有可安全翻译的正文", "图示和公式保留原样。可在原版长按公式，核对选区后单独解释。")
                if session.scanned { primary("重新识别", action: session.retryScan) }
            case .tooLarge:
                notice("本页文字过多", "请返回原版，选中需要的段落后使用「翻译」。")
            case .loading:
                HStack(spacing: 12) {
                    ProgressView().controlSize(.small)
                    Text("正在翻译第 \(page + 1) 页").font(.headline)
                    Spacer(minLength: 0)
                    Button("取消", role: .cancel, action: session.cancel).frame(minHeight: 44)
                }
            case .failed(let error):
                notice("这一页还没译好", error.localizedDescription)
                if [.missingKey, .invalidKey, .invalidModel, .keychain, .invalidLocalURL, .missingLocalModel, .insecureLocalKey, .cloudModel, .settingsChanged].contains(error) {
                    primary("打开翻译设置", action: settings)
                } else {
                    sendButton(retry: true)
                }
            case .ready:
                Text("原位翻译 · \(session.options.language)").font(.title3.weight(.semibold))
                if session.scanned {
                    Label("本机已识别扫描页，可长按公式查看解释", systemImage: "text.viewfinder")
                        .font(.subheadline)
                }
                if !session.formulas.isEmpty {
                    Label("已保留公式区域，长按公式可查看解释", systemImage: "function")
                        .font(.subheadline)
                }
                sendButton(retry: false)
            case .translated:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)

    }

    private func notice(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(detail).font(.body).foregroundStyle(ink.opacity(0.84))
        }
    }

    @ViewBuilder private func sendButton(retry: Bool) -> some View {
        let service = session.options.recipient
        Text("仅将第 \(page + 1) 页的 \(session.lines.count) 处文字发给 \(service)，共 \(session.requests) 次请求。\(session.options.provider.isLocal ? "请确认模型在本地运行。" : "可能产生费用。")翻页不会自动发送。")
            .font(.subheadline).lineSpacing(3).foregroundStyle(ink.opacity(0.84))
        if session.options.provider.isLocal && (session.options.model.isEmpty || session.options.endpoint?.isEmpty != false) {
            primary("配置本地模型", action: settings)
        } else {
            primary(retry ? "重新翻译本页" : "翻译本页", action: session.start)
        }
    }

    private func primary(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline)
                .padding(.horizontal, 20).frame(minHeight: 44)
                .background(ink, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .foregroundStyle(paper)
        }
        .buttonStyle(.plain)
    }

}
