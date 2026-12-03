import SwiftUI

/// Measurements are relative to the safe reading viewport. Only the controls extend
/// into the trailing system rail. Both readers use the same reservations for their content.
struct ReaderOverlayLayout {
    let size: CGSize
    let trailingSafeArea, topSafeArea, bottomSafeArea: CGFloat

    var usesSystemRail: Bool { trailingSafeArea >= 48 }
    var railWidth: CGFloat { usesSystemRail ? min(56, trailingSafeArea) : 56 }
    var trailingPadding: CGFloat { usesSystemRail ? (trailingSafeArea - railWidth) / 2 : 12 }
    var topPadding: CGFloat { usesSystemRail ? max(152, topSafeArea + 128) : 8 }
    var bottomPadding: CGFloat { usesSystemRail ? max(16, bottomSafeArea + 10) : 12 }
    let cardHeight: CGFloat = 116
    private let gap: CGFloat = 8

    private var railLeading: CGFloat {
        size.width + (usesSystemRail ? trailingSafeArea : 0) - trailingPadding - railWidth
    }

    var cardWidth: CGFloat { min(320, max(0, railLeading - 2 * gap)) }

    func readingSize(showsHUD: Bool, showsScrubber: Bool) -> CGSize {
        guard showsHUD else { return size }
        return CGSize(width: usesSystemRail ? size.width : max(1, railLeading - gap),
                      height: showsScrubber ? max(1, size.height - bottomPadding - cardHeight - gap) : size.height)
    }
}

private struct ReaderHUDDeadline: Equatable {
    let interaction: UUID
    let enabled: Bool
}

extension View {
    func readerHUDAutoHide(interaction: UUID, enabled: Bool, hide: @escaping @MainActor () -> Void) -> some View {
        task(id: ReaderHUDDeadline(interaction: interaction, enabled: enabled)) {
            guard enabled else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { hide() }
        }
    }
}

struct ReaderOverlayViews: View {
    let layout: ReaderOverlayLayout
    let title: String
    let index, count: Int
    let isPDF: Bool
    let itemTitle: (Int) -> String
    let mode: ReaderReadingMode
    @Binding var showsScrubber: Bool
    @Binding var isScrubbing: Bool
    let interact, close, catalog, toggleMode, style: () -> Void
    let jump: (Int) -> Void
    var toggleSidebar: (() -> Void)?
    var sidebarIsOpen = false
    var showsCacheMenu: Binding<Bool> = .constant(false)
    var cache: (() -> Void)?
    var download: (() -> Void)?
    @State private var preview: Int?

    private var unit: String { isPDF ? "页" : "章" }
    private var target: Int { min(max(0, preview ?? index), max(0, count - 1)) }

    var body: some View {
        HStack(alignment: showsScrubber ? .bottom : .center, spacing: 8) {
            if showsScrubber {
                progressCard
                    .frame(width: layout.cardWidth, height: layout.cardHeight)
                    .readerGlass(radius: 18)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            ViewThatFits(in: .vertical) {
                tools.fixedSize(horizontal: false, vertical: true)
                ScrollView { tools }.scrollIndicators(.hidden)
            }
            .frame(width: layout.railWidth)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .readerGlass(radius: 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: showsScrubber ? .bottomTrailing : .trailing)
        .padding(.top, layout.topPadding)
        .padding(.bottom, layout.bottomPadding)
        .padding(.trailing, layout.trailingPadding)
        .tint(.primary)
    }

    private var tools: some View {
        VStack(spacing: 0) {
            tool("返回", "chevron.backward", iconOnly: true, action: close)
            Divider().padding(.horizontal, 10)
            tool("目录", "list.bullet", action: catalog)
            if let toggleSidebar {
                tool("速览", "sidebar.left", action: toggleSidebar)
                    .accessibilityValue(sidebarIsOpen ? "已展开" : "已收起")
            }
            tool("进度", "slider.horizontal.3") {
                withAnimation(.easeOut(duration: 0.2)) { showsScrubber.toggle() }
            }
            .disabled(count == 0)
            tool(mode == .paged ? "翻页" : "滚动", mode.symbol, action: toggleMode)
            tool("排版", "textformat.size", action: style)
            if cache != nil || download != nil {
                tool("缓存", "arrow.down.to.line") { showsCacheMenu.wrappedValue = true }
                    .confirmationDialog("缓存与下载", isPresented: showsCacheMenu) {
                        if let cache { Button("缓存后续 50 章") { interact(); cache() } }
                        if let download { Button("下载整本 / 导出") { interact(); download() } }
                        Button("取消", role: .cancel) { interact() }
                    }
            }
        }
        .padding(.vertical, 5)
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(count > 0 ? "第 \(target + 1) / \(count) \(unit)" : "暂无\(unit)")
                .font(.caption.monospacedDigit())
            HStack {
                Text(itemTitle(target)).lineLimit(1)
                Spacer(minLength: 4)
                let fraction = count > 1 ? Double(target) / Double(count - 1) : Double(count)
                Text(fraction.formatted(.percent.precision(.fractionLength(0))))
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            HStack(spacing: 0) {
                tool("上一" + unit, "chevron.left", iconOnly: true) { jump(index - 1) }
                    .disabled(index == 0)
                Slider(value: Binding(get: { Double(target) }, set: { value in
                    preview = Int(value.rounded())
                    interact()
                }), in: 0...Double(max(1, count - 1)), step: 1) { editing in
                    isScrubbing = editing
                    interact()
                    if !editing {
                        jump(target)
                        preview = nil
                    }
                }
                .frame(minHeight: 44)
                .disabled(count < 2)
                .accessibilityLabel(isPDF ? "页码" : "章节进度")
                .accessibilityAdjustableAction { direction in
                    let next = index + (direction == .increment ? 1 : -1)
                    if (0..<count).contains(next) { interact(); jump(next) }
                }
                tool("下一" + unit, "chevron.right", iconOnly: true) { jump(index + 1) }
                    .disabled(index + 1 >= count)
            }
        }
        .padding(.horizontal, 10)
        .onDisappear { preview = nil; isScrubbing = false }
    }

    private func tool(_ title: String, _ icon: String, iconOnly: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button {
            interact()
            action()
        } label: {
            VStack(spacing: 2) {
                Image(systemName: icon).font(.system(size: 16, weight: .medium))
                if !iconOnly { Text(title).font(.system(size: 10, weight: .medium)) }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .help(title)
    }
}

private extension View {
    func readerGlass(radius: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return background(.ultraThinMaterial, in: shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.13), lineWidth: 0.5).allowsHitTesting(false) }
            .shadow(color: .black.opacity(0.09), radius: 9, y: 3)
    }
}
