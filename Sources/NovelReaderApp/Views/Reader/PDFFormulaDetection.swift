import Foundation

struct PDFFormulaRegion: Equatable, Sendable {
    let text: String
    let bounds: CGRect
}

struct PDFPageRegions: Sendable {
    let prose: [PDFTextRegion]
    let formulas: [PDFFormulaRegion]

    static let empty = PDFPageRegions(prose: [], formulas: [])
}

/// Pure geometry and string checks, also usable on Vision's background queue.
/// Only PDFKit has reliable positions for portions of a line. Preserve OCR
/// observations whole rather than guessing glyph widths.
enum PDFFormulaDetection {
    static func classify(_ items: [PDFTextRegion]) -> PDFPageRegions {
        guard items.count <= 256 else { return .empty }
        var prose: [PDFTextRegion] = []
        var formulas: [PDFFormulaRegion] = []
        var fragments: [PDFTextRegion] = []
        var budget = 16_000
        for item in items {
            let box = item.bounds
            guard !box.isEmpty, box.minX.isFinite, box.minY.isFinite,
                  box.maxX.isFinite, box.maxY.isFinite else { continue }
            budget -= item.text.utf16.count
            guard budget >= 0 else { return .empty }
            if mathRange(in: item.text[...]) != nil {
                formulas.append(.init(text: item.text, bounds: box))
            } else {
                if isFragment(item.text) { fragments.append(item) }
                if isProse(item.text) { prose.append(item) }
            }
        }

        // A PDF may place limits, indices, equation numbers or matrix cells
        // in separate text runs. Attach only immediate mathematical neighbours.
        let anchors = formulas
        if !anchors.isEmpty {
            for item in fragments {
                if anchors.contains(where: { adjacent(item, to: $0) }) {
                    formulas.append(.init(text: item.text, bounds: item.bounds))
                }
            }
        }
        prose.removeAll { row in
            let frame = row.bounds.insetBy(dx: -0.65, dy: -0.35)
            return formulas.contains { frame.intersects($0.bounds) }
        }
        return PDFPageRegions(prose: prose, formulas: formulas)
    }

    private static func adjacent(_ item: PDFTextRegion, to anchor: PDFFormulaRegion) -> Bool {
        let h = max(item.bounds.height, anchor.bounds.height)
        let area = anchor.bounds.insetBy(dx: -h, dy: -0.8 * h)
        if area.intersects(item.bounds) { return true }
        // Right-aligned equation number on the same baseline.
        return item.text.hasPrefix("(") && item.text.hasSuffix(")") &&
            item.bounds.minX > anchor.bounds.maxX && abs(item.bounds.midY - anchor.bounds.midY) < h * 0.4
    }

    private static func isFragment(_ text: String) -> Bool {
        guard !text.isEmpty, text.count <= 40 else { return false }
        let words = text.split(whereSeparator: \.isWhitespace)
        return !words.isEmpty && words.allSatisfy(isOperand)
    }

    private static func isOperand(_ token: Substring) -> Bool {
        guard token.count <= 40 else { return false }
        let letters = token.filter(\.isLetter)
        // Detached limits, differential terms and products in a math context.
        if ["dx", "dy", "dz", "dt", "du", "dv", "xy", "ab", "mc", "ij"].contains(letters) { return true }
        return letters.count <= 1 && token.allSatisfy { c in
            c.isLetter || c.isNumber || "()[]|.,-'′″".contains(c)
        }
    }

    private static func isProse(_ text: String) -> Bool {
        text.count <= 400 && !text.contains("�") &&
            text.split(whereSeparator: \.isWhitespace).contains { $0.filter(\.isLetter).count >= 2 }
    }

    private static let functions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc", "sinh", "cosh", "tanh",
        "log", "ln", "exp", "lim", "sqrt", "det", "arcsin", "arccos", "arctan"
    ]

    private static func hasMarker(_ token: Substring) -> Bool {
        if token.unicodeScalars.contains(where: { scalar in
            switch scalar.value {
            case 0x2070...0x209F, 0x1D400...0x1D7FF, 0x239B...0x23AD, 0x2150...0x215E:
                return true
            default:
                return scalar.properties.generalCategory == .mathSymbol ||
                    "+*/^_=<>±×÷²³¹¼½¾·∂∆∇∏∑∫√∞≈≤≥−⋅|".unicodeScalars.contains(scalar)
            }
        }) { return true }
        if token.count == 1, let scalar = token.unicodeScalars.first,
           (0x391...0x3C9).contains(scalar.value) { return true }
        if let bracket = token.firstIndex(of: "(") {
            let prefix = token[..<bracket].reversed().prefix(while: \.isLetter).reversed()
            if prefix.count == 1 || functions.contains(String(prefix)) { return true }
        }
        if token.contains("-"), token.contains(where: \.isLetter), token.first != "-", token.last != "-",
           token.split(separator: "-").allSatisfy({ $0.count == 1 || $0.allSatisfy(\.isNumber) }) {
            return true
        }
        return false
    }

    /// Keep everything between the outermost operators together. The sides
    /// must contain independent prose before native extraction can split them.
    static func mathRange(in text: Substring) -> Range<String.Index>? {
        let words = text.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        var first: Int?
        var last = 0
        for i in words.indices {
            let word = words[i]
            let followedByOperand = i + 1 < words.count &&
                (words[i + 1].hasPrefix("(") || isOperand(words[i + 1]))
            if hasMarker(word) || (functions.contains(String(word)) && (followedByOperand || words.count == 1)) ||
                (word == "-" && i > 0 && isOperand(words[i - 1]) && followedByOperand) {
                first = first ?? i
                last = i
            }
        }
        guard var start = first else {
            let matrix = text.contains("[") && text.contains("]") &&
                (words.count >= 2 || text.contains(",")) &&
                text.filter({ $0.isNumber || $0.isLetter }).count >= 2 &&
                words.allSatisfy(isOperand)
            return matrix ? text.startIndex..<text.endIndex : nil
        }
        while start > 0 && isOperand(words[start - 1]) { start -= 1 }
        while last + 1 < words.count && isOperand(words[last + 1]) { last += 1 }
        let before = words[..<start]
        let after = words[(last + 1)...]
        guard before.count >= 2 || after.count >= 2 else { return text.startIndex..<text.endIndex }
        return words[start].startIndex..<words[last].endIndex
    }
}
