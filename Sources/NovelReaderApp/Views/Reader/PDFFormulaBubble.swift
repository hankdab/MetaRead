import SwiftUI

struct PDFFormulaBubble: View {
    @ObservedObject var note: PDFFormulaNote
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var settings = false
    @State private var copied = false
    private var dark: Bool { scheme == .dark }
    private var ink: Color { Color(hex: dark ? "#F3EBDD" : "#292720") }
    private var accent: Color { Color(hex: dark ? "#EEC5A5" : "#844226") }
    private var options: PDFFormulaNote.Options { note.options }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "function").foregroundStyle(accent)
                Text("公式解释").font(.headline)
                Spacer(minLength: 0)
                if case .result(let value) = note.phase {
                    Button {
                        #if os(iOS)
                        UIPasteboard.general.string = value
                        #else
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(value, forType: .string)
                        #endif
                        copied = true
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc").frame(width: 42, height: 42)
                    }.accessibilityLabel("复制公式解释")
                } else if note.phase != .loading {
                    Button { settings = true } label: {
                        Image(systemName: "slider.horizontal.3").frame(width: 42, height: 42)
                    }.accessibilityLabel("模型设置")
                }
                Button(action: close) {
                    Image(systemName: "xmark").frame(width: 42, height: 42)
                }.accessibilityLabel("关闭公式解释").keyboardShortcut(.cancelAction)
            }
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: options.recipient + (options.model.isEmpty ? "" : " · " + options.model))
                        .font(.subheadline).foregroundStyle(accent).textSelection(.enabled)
                    if let preview = note.image {
                        crop(preview)
                    } else {
                        Text("选区与批注重叠或无法绘制。请调整范围。").foregroundStyle(accent)
                    }
                    switch note.phase {
                    case .preview, .failed:
                        editor
                    case .loading:
                        HStack {
                            ProgressView().controlSize(.small)
                            Text("正在解释公式…")
                            Spacer()
                            Button("取消") { note.cancel() }.frame(minHeight: 44)
                        }
                    case .result(let answer):
                        Text(verbatim: answer).font(.system(.body, design: .serif)).lineSpacing(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        Text("AI 解释可能有误，请对照原公式核实。").font(.footnote).foregroundStyle(ink.opacity(0.75))
                        Button("调整选区") { copied = false; note.cancel() }.frame(minHeight: 42)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(ink)
        .tint(accent)
        .padding(.horizontal, 22).padding(.top, 19).padding(.bottom, 18)
        .background {
            MarginNote().fill(Color(hex: dark ? "#292824" : "#FFF9EB"))
                .overlay(MarginNote().stroke(ink.opacity(0.67), lineWidth: 1.15))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 5)
        }
        .padding(8)
        .sheet(isPresented: $settings, onDismiss: note.refresh) {
            NavigationStack {
                ReadingAssistantSettings().toolbar { Button("完成") { settings = false } }
            }
            #if os(macOS)
            .frame(minWidth: 440, idealWidth: 500, minHeight: 450, idealHeight: 560)
            #endif
        }
        .onChange(of: scenePhase) { _, new in
            if new == .background && note.phase == .loading { note.cancel() }
        }
        .onDisappear { if !settings { note.cancel() } }
    }

    private func crop(_ preview: CGImage) -> some View {
        GeometryReader { geo in
            Image(decorative: preview, scale: 1).resizable().scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.white.opacity(0.32), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 5).onEnded { drag in
                    guard note.phase == .preview || isError else { return }
                    let area = note.selection.area
                    let ratio = max(area.width / geo.size.width, area.height / geo.size.height)
                    note.resize(note.selection.adjusted(offset: CGSize(width: -drag.translation.width * ratio,
                                                                      height: drag.translation.height * ratio)))
                })
                .accessibilityLabel("所选公式图片")
        }.frame(height: min(138, max(65, 310 * CGFloat(preview.height) / CGFloat(preview.width))))
    }

    private var isError: Bool { if case .failed = note.phase { true } else { false } }

    private var editor: some View {
        Group {
            if options.provider.supportsFormulaImage(model: options.model) {
                Picker("发送内容", selection: $note.usePicture) {
                    Text("公式截图").tag(true)
                    Text("校对文字").tag(false)
                }.pickerStyle(.segmented).labelsHidden()
            }
            if note.usePicture || note.image == nil {
                HStack(spacing: 0) {
                    adjustment("加宽", width: 1.27)
                    adjustment("收窄", width: 0.79)
                    adjustment("增高", height: 1.27)
                    adjustment("降低", height: 0.79)
                    Spacer(minLength: 0)
                    Button("还原") { note.resize() }.frame(minWidth: 44, minHeight: 40)
                }
                Text("拖动预览可移动选区。请检查上下标和边缘，确保没有无关内容。")
                    .font(.footnote).foregroundStyle(ink.opacity(0.8))
            } else {
                TextField("输入或修正公式，如 x² + y² = r²", text: $note.expression, axis: .vertical)
                    .lineLimit(2...6).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                Text("文字草稿可能丢失上下标和分式结构，请对照预览修正后再发送。").font(.footnote)
            }
            if case .failed(let error) = note.phase {
                Text(error.localizedDescription).foregroundStyle(accent)
            }
            if options.provider.isLocal && (options.model.isEmpty || options.endpoint?.isEmpty != false) {
                Button("配置本地模型") { settings = true }.frame(minHeight: 44)
            } else {
                Text(note.usePicture ? "仅发送上方选区图片。需要支持图片的模型。" : "仅发送上方公式文字。")
                    .font(.footnote)
                Button { note.start() } label: {
                    Text("发送给 \(options.provider.title) 并解释")
                        .font(.headline).padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44)
                        .foregroundStyle(dark ? Color.black : Color.white)
                        .background(accent, in: RoundedRectangle(cornerRadius: 12))
                }.disabled(!note.canSend).opacity(note.canSend ? 1 : 0.4)
                if !options.provider.isLocal {
                    Text("本次调用可能产生 API 费用。").font(.footnote).foregroundStyle(ink.opacity(0.8))
                }
            }
        }
    }

    private func adjustment(_ label: String, width: CGFloat = 1, height: CGFloat = 1) -> some View {
        Button { note.resize(note.selection.adjusted(width: width, height: height)) } label: {
            Text(label).font(.subheadline).frame(minWidth: 42, minHeight: 40).contentShape(Rectangle())
        }.accessibilityLabel("选区" + label)
    }
}

struct PDFFormulaPresentation: ViewModifier {
    @Binding var note: PDFFormulaNote?

    private func close() { note?.cancel(); note = nil }

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { geo in
                let origin = geo.frame(in: .global).origin
                let point = CGPoint(x: (note?.point.x ?? 0) - origin.x, y: (note?.point.y ?? 0) - origin.y)
                #if os(iOS)
                let pane = LookupPlacement.otherPane(size: geo.size, divisions: geo.readerDivisions, selection: point)
                Color.clear.allowsHitTesting(false)
                    .sheet(item: Binding(get: { pane == nil ? note : nil }, set: { value in
                        if pane == nil && value == nil { close() }
                    })) { current in
                        PDFFormulaBubble(note: current, close: close)
                            .presentationDetents([.fraction(0.68), .large])
                            .presentationBackground(.clear).presentationDragIndicator(.visible)
                    }
                if let pane, let note {
                    PDFFormulaBubble(note: note, close: close).id(note.id)
                        .frame(width: min(480, pane.width), height: min(600, pane.height))
                        .position(x: pane.midX, y: pane.midY)
                }
                #else
                if let note {
                    let w = min(416, geo.size.width - 8)
                    let h = min(516, geo.size.height - 8)
                    let x = point.x >= geo.size.width / 2 ? w / 2 + 8 : geo.size.width - w / 2 - 8
                    let y = min(geo.size.height - h / 2, max(h / 2, point.y))
                    Color.clear.contentShape(Rectangle()).onTapGesture(perform: close)
                    PDFFormulaBubble(note: note, close: close).id(note.id)
                        .frame(width: max(1, w), height: max(1, h)).position(x: x, y: y)
                }
                #endif
            }
        }
        .onDisappear { close() }
    }
}
