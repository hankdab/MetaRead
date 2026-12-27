#if os(iOS)
import UIKit
import CoreText

/// Hit testing uses the same Core Text frame as drawing. No duplicate text layout or repagination.
class SelectablePage: UIView, @MainActor UIEditMenuInteractionDelegate {
    var textFrame: CTFrame? { didSet { clearSelection() } }
    var source: NSString = ""
    var column = CGSize.zero
    var lookup = LookupAction()
    private var firstWord: NSRange?
    private var selection: NSRange?
    private var highlights: [CGRect] = []
    private lazy var edit = UIEditMenuInteraction(delegate: self)

    override init(frame: CGRect) {
        super.init(frame: frame)
        addInteraction(edit)
        let gesture = UILongPressGestureRecognizer(target: self, action: #selector(selectText(_:)))
        gesture.minimumPressDuration = 0.42
        addGestureRecognizer(gesture)
    }

    required init?(coder: NSCoder) { fatalError() }

    private struct Line {
        let line: CTLine
        let origin: CGPoint
        let range: NSRange
        let rect: CGRect
    }

    private func lines() -> [Line] {
        guard let textFrame else { return [] }
        let lines = CTFrameGetLines(textFrame) as! [CTLine]
        guard !lines.isEmpty else { return [] }
        var origins = [CGPoint](repeating: .zero, count: lines.count)
        CTFrameGetLineOrigins(textFrame, CFRange(location: 0, length: 0), &origins)
        return lines.enumerated().map { i, line in
            let range = CTLineGetStringRange(line)
            let origin = CGPoint(x: (bounds.width - column.width) / 2 + origins[i].x,
                                 y: 32 + column.height - origins[i].y)
            var ascent: CGFloat = 0, descent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &ascent, &descent, nil)
            return Line(line: line, origin: origin, range: NSRange(location: range.location, length: range.length),
                        rect: CGRect(x: origin.x, y: origin.y - ascent, width: width, height: ascent + descent))
        }
    }

    private func word(at point: CGPoint, extending: Bool) -> NSRange? {
        guard let line = lines().filter({ $0.range.length > 0 }).min(by: {
            abs($0.rect.midY - point.y) < abs($1.rect.midY - point.y)
        }), extending || line.rect.insetBy(dx: -6, dy: -8).contains(point),
            NSMaxRange(line.range) <= source.length else { return nil }
        let relative = CGPoint(x: point.x - line.origin.x, y: 0)
        let hit = CTLineGetStringIndexForPosition(line.line, relative)
        guard hit != kCFNotFound else { return nil }
        var index = min(max(line.range.location, hit), NSMaxRange(line.range) - 1)
        if index > line.range.location, CTLineGetOffsetForStringIndex(line.line, index, nil) > relative.x {
            index -= 1
        }
        var result = source.rangeOfComposedCharacterSequence(at: index)
        if extending { return result }
        source.enumerateSubstrings(in: line.range, options: [.byWords, .localized, .substringNotRequired]) {
            _, range, _, stop in
            if NSLocationInRange(index, range) { result = range; stop.pointee = true }
        }
        return result
    }

    private func highlight(_ range: NSRange) {
        guard range != selection else { return }
        selection = range
        highlights = lines().compactMap { line in
            let part = NSIntersectionRange(range, line.range)
            guard part.length > 0 else { return nil }
            let x = CTLineGetOffsetForStringIndex(line.line, part.location, nil)
            let end = CTLineGetOffsetForStringIndex(line.line, NSMaxRange(part), nil)
            return CGRect(x: line.origin.x + min(x, end), y: line.rect.minY - 2,
                          width: abs(end - x), height: line.rect.height + 4)
        }
        setNeedsDisplay()
    }

    func drawHighlight(in context: CGContext) {
        guard !highlights.isEmpty else { return }
        context.saveGState()
        context.setFillColor(UIColor.systemOrange.withAlphaComponent(0.28).cgColor)
        context.fill(highlights)
        context.restoreGState()
    }

    @objc private func selectText(_ gesture: UILongPressGestureRecognizer) {
        let point = gesture.location(in: self)
        switch gesture.state {
        case .began:
            guard let range = word(at: point, extending: false) else { return }
            firstWord = range
            highlight(range)
            UISelectionFeedbackGenerator().selectionChanged()
        case .changed:
            guard let firstWord, let end = word(at: point, extending: true) else { return }
            highlight(NSUnionRange(firstWord, end))
        case .ended:
            guard let rect = highlights.first else { clearSelection(); return }
            edit.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil,
                sourcePoint: CGPoint(x: rect.midX, y: rect.midY)))
        default:
            clearSelection()
        }
    }

    private func clearSelection() {
        firstWord = nil
        selection = nil
        highlights.removeAll()
        setNeedsDisplay()
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let selection, NSMaxRange(selection) <= source.length, let rect = highlights.first else { return nil }
        let text = source.substring(with: selection)
        let copy = UIAction(title: "复制", image: UIImage(systemName: "doc.on.doc")) { _ in
            UIPasteboard.general.string = text
        }
        return UIMenu(children: lookup.actions(text: text, view: self, rect: rect) + [copy])
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, targetRectFor configuration: UIEditMenuConfiguration) -> CGRect {
        highlights.first ?? .null
    }

    func editMenuInteraction(_ interaction: UIEditMenuInteraction, willDismissMenuFor configuration: UIEditMenuConfiguration,
                             animator: any UIEditMenuInteractionAnimating) {
        clearSelection()
    }
}
#endif
