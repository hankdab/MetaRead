import SwiftUI

struct ReaderStylePanel: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var pdf = false
    @State private var expanded = false
    private let papers = [
        ("纸页", "#F4ECD8", "#2B251D"), ("素宣", "#FAF8F4", "#1D1D1F"),
        ("竹青灰", "#E8ECE8", "#1F2723"), ("深墨", "#161719", "#D6D1C7"), ("墨屏", "#F7F7F7", "#141414")
    ]
    private let spacings = [("紧凑", 4.0, 8.0), ("适中", 8.0, 12.0), ("舒朗", 13.0, 20.0)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if showsMode {
                        Picker("阅读方式", selection: $store.readerTheme.readingMode) {
                            ForEach(ReaderReadingMode.allCases) { Text($0.title).tag($0) }
                        }.pickerStyle(.segmented)
                        Toggle("展开时自动双页", isOn: $store.readerTheme.effectiveDualPageWhenUnfolded)
                        Divider()
                    }
                    HStack {
                        ForEach(papers, id: \.0) { paper in
                            let selected = store.readerTheme.backgroundHex == paper.1
                            Button {
                                store.readerTheme.name = paper.0
                                store.readerTheme.backgroundHex = paper.1
                                store.readerTheme.foregroundHex = paper.2
                            } label: {
                                VStack(spacing: 6) {
                                    Circle().fill(Color(hex: paper.1))
                                        .overlay { Circle().stroke(.black.opacity(0.16), lineWidth: 0.5) }
                                        .padding(3)
                                        .overlay { Circle().strokeBorder(selected ? Color.primary : .clear, lineWidth: 1.5) }
                                        .frame(width: 39, height: 39)
                                    Text(paper.0).font(.caption)
                                }.frame(maxWidth: .infinity)
                            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                        }
                    }
                    if !pdf {
                        Divider()
                        HStack {
                            Text("字号")
                            Spacer()
                            Button("− A") { store.readerTheme.fontSize -= 1 }.disabled(store.readerTheme.fontSize <= 14)
                            Text("\(Int(store.readerTheme.fontSize))").monospacedDigit().frame(width: 42)
                            Button("A +") { store.readerTheme.fontSize += 1 }.disabled(store.readerTheme.fontSize >= 32)
                        }.buttonStyle(.borderless)
                        HStack {
                            Text("间距")
                            Spacer()
                            ForEach(spacings, id: \.0) { preset in
                                let selected = store.readerTheme.lineSpacing == preset.1 && store.readerTheme.paragraphSpacing == preset.2
                                Button(preset.0) {
                                    store.readerTheme.lineSpacing = preset.1
                                    store.readerTheme.paragraphSpacing = preset.2
                                }.buttonStyle(.plain).padding(.vertical, 6).padding(.horizontal, 9)
                                    .background(.primary.opacity(selected ? 0.11 : 0), in: Capsule())
                            }
                        }
                        NavigationLink {
                            FontPickerView()
                        } label: {
                            HStack {
                                Text("字体")
                                Spacer()
                                Text(store.readerTheme.customFontName.map(ReaderFontLibrary.displayName) ?? store.readerTheme.fontDesign.title)
                                    .foregroundStyle(.secondary)
                                Image(systemName: "chevron.forward").font(.caption)
                            }
                        }.buttonStyle(.plain)
                        Divider()
                        DisclosureGroup("精细排版", isExpanded: $expanded) {
                            VStack(spacing: 12) {
                                adjustment("行距", $store.readerTheme.lineSpacing, 2...20, 1)
                                adjustment("段距", $store.readerTheme.paragraphSpacing, 4...28, 1)
                                adjustment("字距", $store.readerTheme.effectiveCharacterSpacing, 0...4, 0.5)
                                adjustment("首行缩进", $store.readerTheme.effectiveFirstLineIndent, 0...4, 0.5)
                                Toggle("加粗正文", isOn: $store.readerTheme.isBold)
                                Button("恢复默认排版") {
                                    let t = ReaderTheme.classic
                                    store.readerTheme.fontSize = t.fontSize
                                    store.readerTheme.lineSpacing = t.lineSpacing
                                    store.readerTheme.paragraphSpacing = t.paragraphSpacing
                                    store.readerTheme.characterSpacing = t.characterSpacing
                                    store.readerTheme.firstLineIndent = t.firstLineIndent
                                    store.readerTheme.customFontName = nil
                                    store.readerTheme.fontDesign = t.fontDesign
                                    store.readerTheme.isBold = t.isBold
                                }
                            }.padding(.top, 12)
                        }
                    }
                }.padding(22).frame(maxWidth: 560).frame(maxWidth: .infinity)
            }
            .tint(.primary)
            .navigationTitle("阅读排版").platformInlineNavigationTitle()
            .toolbar { Button("完成") { dismiss() } }
        }
        #if os(macOS)
        .frame(width: 460, height: 480)
        #else
        .presentationDetents([.medium, .large])
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        .presentationDragIndicator(.visible)
        #endif
    }

    private var showsMode: Bool {
        #if os(iOS)
        true
        #else
        pdf
        #endif
    }

    private func adjustment(_ title: String, _ value: Binding<Double>, _ limits: ClosedRange<Double>, _ step: Double) -> some View {
        HStack {
            Text(title).frame(width: 68, alignment: .leading)
            Slider(value: value, in: limits, step: step).accessibilityLabel(title)
            Text(value.wrappedValue.formatted()).monospacedDigit().frame(width: 32)
        }
    }
}
