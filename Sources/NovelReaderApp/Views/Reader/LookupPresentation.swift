import SwiftUI

#if os(iOS)
struct LookupAction: Sendable {
    var present: @MainActor @Sendable (ReadingLookup) -> Void = { _ in }

    @MainActor
    func actions(text: String, view: UIView, rect: CGRect) -> [UIAction] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        let provider = AssistantPreferences.provider
        let endpoint = AssistantPreferences.endpoint(for: provider)
        let point = view.convert(CGPoint(x: rect.midX, y: rect.midY), to: nil)
        return LookupMode.available(for: provider).map { mode in
            let action = UIAction(title: "\(mode.rawValue) · \(provider.title)", image: UIImage(systemName: mode.symbol)) { _ in
                guard endpoint == AssistantPreferences.endpoint(for: provider) else { return }
                present(ReadingLookup(mode, text: text, provider: provider, point: point))
            }
            action.subtitle = "仅发送所选文字至 \(AssistantPreferences.recipient(provider, endpoint: endpoint))"
            return action
        }
    }
}

extension EnvironmentValues {
    @Entry var readerLookup = LookupAction()
}

struct LookupPresenter: ViewModifier {
    let dark: Bool
    @State private var lookup: ReadingLookup?

    private func close() {
        lookup?.cancel()
        lookup = nil
    }

    func body(content: Content) -> some View {
        content.environment(\.readerLookup, LookupAction { next in
            lookup?.cancel()
            lookup = next
            next.start()
        })
        .overlay {
            GeometryReader { geo in
                let origin = geo.frame(in: .global).origin
                let pane = lookup.flatMap { item in
                    LookupPlacement.otherPane(size: geo.size, divisions: geo.readerDivisions,
                        selection: CGPoint(x: item.point.x - origin.x, y: item.point.y - origin.y))
                }
                Color.clear.allowsHitTesting(false)
                    .sheet(item: Binding(get: { pane == nil ? lookup : nil }, set: { value in
                        if value == nil && pane == nil { close() }
                    })) { item in
                        LookupBubble(lookup: item, close: close)
                            .environment(\.colorScheme, dark ? .dark : .light)
                            .presentationDetents([.medium, .large])
                            .presentationBackground(.clear)
                            .presentationDragIndicator(.visible)
                    }
                if let pane, let lookup {
                    LookupBubble(lookup: lookup, close: close)
                        .environment(\.colorScheme, dark ? .dark : .light)
                        .frame(width: min(500, pane.width), height: min(560, pane.height))
                        .position(x: pane.midX, y: pane.midY)
                        .id(lookup.id)
                }
            }
        }
        .onDisappear { close() }
    }
}
#else
import AppKit

private final class LookupMenuItem: NSMenuItem {
    var performLookup: (() -> Void)?
    @objc func invoke() { performLookup?() }
}

@MainActor
final class MacLookupPresenter: NSObject, NSPopoverDelegate {
    private var popover: NSPopover?
    private(set) var active: ReadingLookup?
    var dark = false
    var makeLookup: (LookupMode, String, TranslationProvider) -> ReadingLookup = {
        ReadingLookup($0, text: $1, provider: $2)
    }

    func extend(_ base: NSMenu?, text: String, source: NSView, rect: CGRect) -> NSMenu? {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return base }
        let menu = (base?.copy() as? NSMenu) ?? NSMenu()
        let provider = AssistantPreferences.provider
        let endpoint = AssistantPreferences.endpoint(for: provider)
        if menu.numberOfItems > 0 { menu.insertItem(.separator(), at: 0) }
        for mode in LookupMode.available(for: provider).reversed() {
            let item = LookupMenuItem(title: "\(mode.rawValue) · \(provider.title)",
                                      action: #selector(LookupMenuItem.invoke), keyEquivalent: "")
            item.toolTip = "仅发送所选文字至 \(AssistantPreferences.recipient(provider, endpoint: endpoint))"
            item.image = NSImage(systemSymbolName: mode.symbol, accessibilityDescription: nil)
            item.target = item
            item.performLookup = { [weak self, weak source] in
                guard let self, let source, source.window != nil else { return }
                guard endpoint == AssistantPreferences.endpoint(for: provider) else { return }
                show(makeLookup(mode, text, provider), at: rect, in: source)
            }
            menu.insertItem(item, at: 0)
        }
        return menu
    }

    private func show(_ item: ReadingLookup, at rect: CGRect, in view: NSView) {
        close()
        let anchor = rect.intersection(view.visibleRect)
        guard !anchor.isNull else { return }
        let pop = NSPopover()
        let note = LookupBubble(lookup: item) { [weak self] in self?.close() }
            .environment(\.colorScheme, dark ? .dark : .light)
            .frame(width: 378, height: 318)
        pop.contentViewController = NSHostingController(rootView: note)
        pop.behavior = .transient
        pop.delegate = self
        popover = pop
        active = item
        pop.show(relativeTo: anchor, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
        item.start()
    }

    func close() {
        active?.cancel()
        active = nil
        popover?.delegate = nil
        popover?.close()
        popover = nil
    }

    func popoverDidClose(_ notification: Notification) { close() }
}

final class LookupTextView: NSTextView {
    let presenter = MacLookupPresenter()

    override func menu(for event: NSEvent) -> NSMenu? {
        let base = super.menu(for: event)
        let range = selectedRange()
        guard let window, range.location != NSNotFound, range.length > 0 else { return base }
        let contents = string as NSString
        guard NSMaxRange(range) <= contents.length else { return base }
        let start = firstRect(forCharacterRange: range, actualRange: nil)
        // Reserve the full block, including the last line of a multiline selection.
        let last = contents.rangeOfComposedCharacterSequence(at: NSMaxRange(range) - 1)
        let end = firstRect(forCharacterRange: last, actualRange: nil)
        let rect = convert(window.convertFromScreen(start.union(end)), from: nil)
        return presenter.extend(base, text: contents.substring(with: range), source: self, rect: rect)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { presenter.close() }
        super.viewWillMove(toWindow: newWindow)
    }
}
#endif
