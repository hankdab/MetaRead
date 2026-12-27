import PDFKit

struct PDFTextRegion: Equatable, Sendable {
    let text: String
    let bounds: CGRect
    let isHeading: Bool
}

@MainActor
enum PDFBilingualText {
    // Bound synchronous PDFKit work on a page of dense tables or malformed text.
    private static let maximumCharacters = 16_000
    private static let maximumWords = 2_000
    private static let maximumRegions = 256

    static func regions(from page: PDFPage) -> [PDFTextRegion] {
        analyze(page).prose
    }

    static func analyze(_ page: PDFPage) -> PDFPageRegions {
        guard let document = page.document, !document.isLocked, document.allowsCopying,
              page.rotation == 0, (1...maximumCharacters).contains(page.numberOfCharacters),
              let source = page.string, source.utf16.count == page.numberOfCharacters else { return .empty }
        let crop = page.bounds(for: .cropBox)
        guard !crop.isEmpty, !crop.isInfinite else { return .empty }

        var fragments: [Fragment] = []
        var remaining = maximumWords
        for line in source.split(whereSeparator: \.isNewline) {
            let words = line.split(whereSeparator: \.isWhitespace)
            remaining -= words.count
            guard remaining >= 0 else { return .empty }
            // PDFKit can report neighbouring columns or table cells as one line.
            // Use word selections rather than characterBounds, which can include
            // the entire blank gutter in the last glyph of the preceding cell.
            var run: Fragment?
            for word in words {
                guard let next = locate(word, in: source, page: page, crop: crop) else {
                    if let run { fragments.append(run) }
                    run = nil
                    continue
                }
                if let current = run, current.adjoins(next) {
                    run = Fragment(text: source[current.text.startIndex..<word.endIndex],
                                   bounds: current.bounds.union(next.bounds))
                } else {
                    if let run { fragments.append(run) }
                    run = next
                }
            }
            if let run { fragments.append(run) }
            guard fragments.count <= maximumRegions else { return .empty }
        }

        var rows: [PDFTextRegion] = []
        for item in fragments {
            let parts = partition(item, in: source, page: page, crop: crop)
            rows += parts.map { PDFTextRegion(text: String($0.text), bounds: $0.bounds, isHeading: false) }
            guard rows.count <= maximumRegions else { return .empty }
        }
        let result = PDFFormulaDetection.classify(rows)
        // Do not cover ambiguous overprints, even when only one is translatable.
        let readable = result.prose.filter { item in
            rows.filter { item.bounds.intersects($0.bounds) }.count == 1
        }
        guard !readable.isEmpty else { return PDFPageRegions(prose: [], formulas: result.formulas) }
        let typicalHeight = readable.map(\.bounds.height).sorted()[(readable.count - 1) / 2]
        let prose = readable.map { item in
            PDFTextRegion(text: item.text, bounds: item.bounds,
                          isHeading: item.bounds.height > 1.3 * typicalHeight)
        }.sorted {
            if $0.bounds.midY == $1.bounds.midY { return $0.bounds.minX < $1.bounds.minX }
            return $0.bounds.midY > $1.bounds.midY
        }
        return PDFPageRegions(prose: prose, formulas: result.formulas)
    }

    private static func partition(_ item: Fragment, in source: String, page: PDFPage, crop: CGRect) -> [Fragment] {
        let text = item.text
        guard text.utf16.count <= 400, let range = PDFFormulaDetection.mathRange(in: text),
              range != text.startIndex..<text.endIndex else { return [item] }
        let slices = [text[..<range.lowerBound], text[range], text[range.upperBound...]]
        var parts: [Fragment] = []
        for slice in slices {
            guard let first = slice.firstIndex(where: { !$0.isWhitespace }),
                  let last = slice.lastIndex(where: { !$0.isWhitespace }) else { continue }
            guard let part = locate(slice[first...last], in: source, page: page, crop: crop),
                  part.bounds.minX > (parts.last?.bounds.maxX ?? -.infinity) + 0.65 else { return [item] }
            parts.append(part)
        }
        return parts
    }

    private struct Fragment {
        let text: Substring
        let bounds: CGRect

        func adjoins(_ next: Fragment) -> Bool {
            let height = min(bounds.height, next.bounds.height)
            let gap = next.bounds.minX - bounds.maxX
            return gap >= -0.15 * height && gap < 1.35 * height &&
                abs(next.bounds.midY - bounds.midY) < 0.2 * height
        }
    }

    private static func locate(_ word: Substring, in source: String, page: PDFPage, crop: CGRect) -> Fragment? {
        let range = NSRange(word.startIndex..<word.endIndex, in: source)
        guard range.length <= 400, let selection = page.selection(for: range),
              selection.string == String(word) else { return nil }
        let rect = selection.bounds(for: page)
        guard !rect.isEmpty, rect.height >= 3, rect.height <= 180,
              crop.contains(rect), rect.width <= CGFloat(word.count) * rect.height * 1.4 else { return nil }

        // Check the direction in page space, including upside-down labels.
        if word.count > 1 {
            let first = NSRange(location: range.location, length: word.prefix(1).utf16.count)
            guard let leading = page.selection(for: first)?.bounds(for: page),
                  leading.midX < rect.midX,
                  abs(leading.midY - rect.midY) < rect.height * 0.1 else { return nil }
        }
        return Fragment(text: word, bounds: rect)
    }
}
