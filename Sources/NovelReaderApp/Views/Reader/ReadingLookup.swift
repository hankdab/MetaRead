import SwiftUI

enum LookupMode: String, CaseIterable, Sendable {
    case translate = "翻译", search = "搜索", explain = "AI 解释"
    static func available(for provider: TranslationProvider) -> [LookupMode] {
        provider.supportsWebSearch ? [.translate, .search] : [.translate, .explain]
    }
    var symbol: String {
        switch self {
        case .translate: "character.book.closed"
        case .search: "magnifyingglass"
        case .explain: "text.bubble"
        }
    }
}

/// One selection, one provider. A retry can pick up a corrected key or model, never a different provider.
@MainActor
final class ReadingLookup: ObservableObject, Identifiable {
    enum Phase {
        case loading, translated(String), searched(SearchAnswer), failed(TranslationError)
        #if os(macOS) && MAC_APP_STORE
        case awaitingConsent
        #endif
    }

    let mode: LookupMode
    let provider: TranslationProvider
    let language: String
    let point: CGPoint
    let selection: String
    @Published private(set) var phase: Phase = .loading
    private var operation: Task<Void, Never>?
    let endpoint: String?
    private let client: TranslationClient
    private let readKey: (TranslationProvider) throws -> String

    init(_ mode: LookupMode, text: String, provider: TranslationProvider, point: CGPoint = .zero,
         client: TranslationClient? = nil,
         readKey: ((TranslationProvider) throws -> String)? = nil) {
        self.mode = mode
        self.provider = provider
        self.language = AssistantPreferences.targetLanguage
        self.selection = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.point = point
        let endpoint = AssistantPreferences.endpoint(for: provider)
        self.endpoint = endpoint
        self.client = client ?? TranslationClient(localBaseURL: endpoint)
        self.readKey = readKey ?? { try TranslationKeys.read($0, endpoint: endpoint) }
    }

    func start() {
        operation?.cancel()
        phase = .loading
        guard !selection.isEmpty else { phase = .failed(.emptyText); return }
        guard selection.count <= TranslationClient.maxTextLength else { phase = .failed(.textTooLong); return }
        guard endpoint == AssistantPreferences.endpoint(for: provider) else {
            phase = .failed(.invalidLocalURL)
            return
        }
        let model = AssistantPreferences.model(for: provider)
        operation = Task { [weak self, provider, mode, selection, client, language, readKey, endpoint] in
            do {
                try Task.checkCancellation()
                guard endpoint == AssistantPreferences.endpoint(for: provider)
                else { throw TranslationError.invalidLocalURL }
                let key = try readKey(provider)
                #if os(macOS) && MAC_APP_STORE
                guard provider.isLocal || !key.isEmpty else { throw TranslationError.missingKey }
                guard UserDefaults.standard.bool(forKey: AssistantPreferences.consentKey(provider, endpoint: endpoint)) else {
                    self?.phase = .awaitingConsent
                    return
                }
                #endif
                let result: Phase
                switch mode {
                case .translate:
                    result = .translated(try await client.translate(text: selection, targetLanguage: language,
                        provider: provider, model: model, apiKey: key))
                case .explain:
                    result = .translated(try await client.explain(text: selection, provider: provider,
                        model: model, apiKey: key))
                case .search:
                    result = .searched(try await client.search(text: selection, provider: provider,
                        model: model, apiKey: key))
                }
                if !Task.isCancelled { self?.phase = result }
            } catch {
                if !Task.isCancelled { self?.phase = .failed(error as? TranslationError ?? .transport) }
            }
        }
    }

    #if os(macOS) && MAC_APP_STORE
    func allowSharingAndStart() {
        guard case .awaitingConsent = phase, endpoint == AssistantPreferences.endpoint(for: provider) else { return }
        UserDefaults.standard.set(true, forKey: AssistantPreferences.consentKey(provider, endpoint: endpoint))
        start()
    }
    #endif

    func cancel() {
        operation?.cancel()
        operation = nil
        if case .loading = phase { phase = .failed(.cancelled) }
        #if os(macOS) && MAC_APP_STORE
        if case .awaitingConsent = phase { phase = .failed(.cancelled) }
        #endif
    }

    deinit { operation?.cancel() }
}

/// The tip is drawn in the margin. The slight stroke variation stays still while scrolling.
struct MarginNote: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        let t = min(65, w * 0.25)
        var p = Path()
        p.move(to: CGPoint(x: 20, y: 12))
        p.addLine(to: CGPoint(x: t - 10, y: 12))
        p.addQuadCurve(to: CGPoint(x: t - 13, y: 1), control: CGPoint(x: t - 9, y: 7))
        p.addQuadCurve(to: CGPoint(x: t + 10, y: 12), control: CGPoint(x: t + 3, y: 5))
        p.addQuadCurve(to: CGPoint(x: w - 22, y: 12), control: CGPoint(x: w * 0.58, y: 10))
        p.addQuadCurve(to: CGPoint(x: w - 2, y: 32), control: CGPoint(x: w, y: 11))
        p.addQuadCurve(to: CGPoint(x: w - 2, y: h - 22), control: CGPoint(x: w, y: h * 0.48))
        p.addQuadCurve(to: CGPoint(x: w - 22, y: h - 2), control: CGPoint(x: w - 2, y: h))
        p.addQuadCurve(to: CGPoint(x: 23, y: h - 2), control: CGPoint(x: w * 0.48, y: h - 5))
        p.addQuadCurve(to: CGPoint(x: 2, y: h - 21), control: CGPoint(x: 2, y: h - 1))
        p.addQuadCurve(to: CGPoint(x: 2, y: 32), control: CGPoint(x: 0, y: h * 0.55))
        p.addQuadCurve(to: CGPoint(x: 20, y: 12), control: CGPoint(x: 2, y: 13))
        p.closeSubpath()
        return p
    }
}

struct LookupBubble: View {
    @ObservedObject var lookup: ReadingLookup
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var copied = false
    @State private var settings = false

    private var dark: Bool { scheme == .dark }
    private var ink: Color { Color(hex: dark ? "#F1EADB" : "#292824") }
    private var accent: Color { Color(hex: dark ? "#F3B89B" : "#8B402A") }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: lookup.mode.symbol).foregroundStyle(accent).accessibilityHidden(true)
                Text(lookup.mode.rawValue).font(.headline)
                Spacer(minLength: 0)
                if case .translated(let value) = lookup.phase {
                    Button {
                        #if os(iOS)
                        UIPasteboard.general.string = value
                        #else
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(value, forType: .string)
                        #endif
                        copied = true
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 44, height: 44)
                    }.accessibilityLabel(copied ? "已复制" : (lookup.mode == .explain ? "复制解释" : "复制译文"))
                }
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 44, height: 44)
                }.accessibilityLabel("关闭批注")
                    .keyboardShortcut(.cancelAction)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(AssistantPreferences.recipient(lookup.provider, endpoint: lookup.endpoint) + "  ·  " + (lookup.mode == .translate ? lookup.language : (lookup.mode == .explain ? "本地解释 · 不联网搜索" : "联网搜索")))
                        .font(.subheadline).foregroundStyle(accent)
                    switch lookup.phase {
                    #if os(macOS) && MAC_APP_STORE
                    case .awaitingConsent:
                        Text("允许向 \(lookup.provider.title) 发送选中文字吗？").font(.headline)
                        Text(lookup.provider.isLocal ? "仅向上方地址发送选中文字和必要参数。请确认服务没有转发请求。你可随时在设置中撤销授权。" : "每次你点翻译或搜索时，元阅会发送选中文字和模型、语言等必要参数。联网搜索可能将查询交给搜索服务。两项功能都可能产生 API 费用。你可随时在划词设置中撤销授权。")
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 16) {
                            Button("取消", action: close).buttonStyle(.bordered)
                            Button("允许并\(lookup.mode.rawValue)", action: lookup.allowSharingAndStart)
                                .buttonStyle(.borderedProminent)
                        }
                    #endif
                    case .loading:
                        HStack(spacing: 12) {
                            ProgressView().controlSize(.small)
                            Text(lookup.mode == .translate ? "正在翻译…" : (lookup.mode == .explain ? "正在解释…" : "正在搜索…"))
                        }
                        Button("取消") { lookup.cancel() }.frame(minHeight: 44)
                    case .failed(let problem):
                        Text(problem.localizedDescription)
                        if problem != .emptyText && problem != .textTooLong {
                            Button { lookup.start() } label: {
                                Label("重试", systemImage: "arrow.clockwise").frame(minHeight: 44)
                            }
                        }
                        if lookup.provider.isLocal || [.missingKey, .invalidKey, .invalidModel, .keychain, .forbidden].contains(problem) {
                            Button("划词设置") { settings = true }.frame(minHeight: 44)
                        }
                    case .translated(let value):
                        Text(verbatim: value).font(.title3).lineSpacing(6).textSelection(.enabled)
                        HStack(spacing: 11) {
                            Capsule().fill(accent.opacity(0.56)).frame(width: 2)
                            Text(verbatim: String(lookup.selection.prefix(300)))
                                .font(.callout).foregroundStyle(ink.opacity(0.76))
                                .lineSpacing(3).lineLimit(3)
                                .accessibilityLabel("原文，" + String(lookup.selection.prefix(300)))
                        }.fixedSize(horizontal: false, vertical: true)
                    case .searched(let answer):
                        if lookup.provider == .openAI {
                            Text(answer.attributedText).lineSpacing(5).textSelection(.enabled)
                            Divider()
                        }
                        Text("来源").font(.subheadline.bold())
                        if lookup.provider == .deepSeek {
                            // Each ranked result already has a linked title immediately above its snippet.
                            Text(answer.attributedText).lineSpacing(6).textSelection(.enabled)
                        } else {
                            sourceLinks(answer.sources)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
            }.scrollBounceBehavior(.basedOnSize)
        }
        .buttonStyle(.plain).tint(accent).foregroundStyle(ink)
        .padding(.horizontal, 22).padding(.top, 21).padding(.bottom, 18)
        .background {
            MarginNote().fill(Color(hex: dark ? "#262623" : "#FFFCF1"))
                .shadow(color: .black.opacity(0.12), radius: 7, y: 4)
            MarginNote().stroke(ink.opacity(0.82), style: StrokeStyle(lineWidth: 1.35, lineJoin: .round))
            MarginNote().stroke(ink.opacity(0.28), lineWidth: 0.65)
                .padding(.horizontal, 2).padding(.vertical, 1.5)
        }
        .padding(10)
        .sheet(isPresented: $settings) {
            NavigationStack {
                ReadingAssistantSettings().toolbar { Button("完成") { settings = false } }
            }
            #if os(macOS)
            .frame(minWidth: 440, minHeight: 480)
            #endif
        }
    }

    private func sourceLinks(_ sources: [SearchCitation]) -> some View {
        ForEach(sources, id: \.url) { item in
            Link(destination: item.url) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(verbatim: item.title).multilineTextAlignment(.leading)
                        Text(verbatim: item.url.host ?? "").font(.caption)
                    }
                    Spacer()
                    Image(systemName: "arrow.up.right")
                }.frame(minHeight: 44)
            }.foregroundStyle(accent)
        }
    }
}

/// Only an actual device division creates a second reading surface, never an arbitrary wide screen.
enum LookupPlacement {
    static func otherPane(size: CGSize, divisions: [CGRect], selection: CGPoint) -> CGRect? {
        let bounds = CGRect(origin: .zero, size: size)
        guard bounds.contains(selection) else { return nil }
        for division in divisions {
            let hinge = bounds.intersection(division)
            guard !hinge.isNull, !hinge.contains(selection) else { continue }
            var pane = bounds
            if hinge.height >= size.height * 0.7 && hinge.width < hinge.height {
                if selection.x < hinge.minX { pane.origin.x = hinge.maxX; pane.size.width -= hinge.maxX }
                else { pane.size.width = hinge.minX }
            } else if hinge.width >= size.width * 0.7 && hinge.height < hinge.width {
                if selection.y < hinge.minY { pane.origin.y = hinge.maxY; pane.size.height -= hinge.maxY }
                else { pane.size.height = hinge.minY }
            } else { continue }
            if pane.width >= 290 && pane.height >= 240 { return pane }
        }
        return nil
    }
}
