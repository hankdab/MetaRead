import PDFKit
import SwiftUI
import ImageIO
import UniformTypeIdentifiers

/// Geometry is in unrotated PDF page points. Only the displayed crop can be encoded.
@MainActor
struct PDFFormulaSelection {
    let page: PDFPage
    let area: CGRect
    let text: String

    static func locate(on page: PDFPage, at point: CGPoint, formulas: [PDFFormulaRegion],
                       prose: [PDFTextRegion] = [], allowManual: Bool = true) -> Self? {
        let crop = page.bounds(for: .cropBox)
        guard permitted(page), crop.contains(point) else { return nil }
        if let hit = formulas.filter({ $0.bounds.insetBy(dx: -4, dy: -4).contains(point) })
            .min(by: { $0.bounds.width < $1.bounds.width }) {
            var rect = hit.bounds
            var parts = [hit]
            // Include the integral limits and adjacent terms, never cross
            // a prose run or bridge the gutter to a remote equation number.
            for _ in 0..<4 {
                let padding = min(26, max(10, rect.height * 0.60))
                let reach = rect.insetBy(dx: -padding, dy: -min(10, padding / 2))
                for next in formulas where reach.intersects(next.bounds) && !parts.contains(next) {
                    let union = rect.union(next.bounds)
                    guard union.width <= crop.width * 0.9, union.height <= crop.height * 0.28,
                          !prose.contains(where: { $0.bounds.intersects(union) }) else { continue }
                    rect = union
                    parts.append(next)
                    if parts.count >= 32 { break }
                }
                if parts.count >= 32 { break }
            }
            let pad = min(max(rect.height * 0.19, 4), 12)
            let text = parts.sorted { $0.bounds.minX < $1.bounds.minX }.map(\.text).joined(separator: " ")
            let bounds = rect.insetBy(dx: -pad, dy: -pad).intersection(crop)
            if valid(bounds, in: crop) { return Self(page: page, area: bounds, text: text) }
        }
        guard allowManual else { return nil }
        let size = CGSize(width: crop.width * 0.62, height: min(crop.height * 0.18, crop.width * 0.23))
        let area = bounded(center: point, size: size, in: crop)
        guard valid(area, in: crop) else { return nil }
        return Self(page: page, area: area, text: "")
    }

    static func permitted(_ page: PDFPage) -> Bool {
        guard let document = page.document, !document.isLocked, document.allowsCopying,
              page.rotation == 0, page.pageRef?.rotationAngle == 0 else { return false }
        let crop = page.bounds(for: .cropBox)
        return (24...4096).contains(crop.width) && (24...4096).contains(crop.height) &&
            abs(crop.minX) < 100_000 && abs(crop.minY) < 100_000
    }

    private static func valid(_ rect: CGRect, in crop: CGRect) -> Bool {
        crop.contains(rect) && rect.width >= 6 && rect.height >= 5 &&
            rect.width * rect.height <= (crop.width * crop.height * 0.40).nextUp
    }

    private static func bounded(center: CGPoint, size: CGSize, in crop: CGRect) -> CGRect {
        let w = min(crop.width, max(12, size.width))
        let h = min(crop.height * 0.4, max(10, size.height))
        return CGRect(x: max(crop.minX, min(crop.maxX - w, center.x - w / 2)),
                      y: max(crop.minY, min(crop.maxY - h, center.y - h / 2)), width: w, height: h)
    }

    func adjusted(width: CGFloat = 1, height: CGFloat = 1, offset: CGSize = .zero) -> Self {
        let box = Self.bounded(center: CGPoint(x: area.midX + offset.width, y: area.midY + offset.height),
                               size: CGSize(width: area.width * width, height: area.height * height),
                               in: page.bounds(for: .cropBox))
        return Self(page: page, area: box, text: text)
    }

    var isAllowed: Bool {
        Self.permitted(page) && Self.valid(area, in: page.bounds(for: .cropBox)) &&
            !page.annotations.contains(where: { $0.shouldDisplay && $0.bounds.intersects(area) })
    }

    func render() -> CGImage? {
        guard isAllowed, let source = page.pageRef else { return nil }
        let scale = min(4, 1500 / max(area.width, area.height))
        let w = Int(ceil(area.width * scale)), h = Int(ceil(area.height * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
                                      bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: w, height: h))
        context.scaleBy(x: CGFloat(w) / area.width, y: CGFloat(h) / area.height)
        context.translateBy(x: -area.minX, y: -area.minY)
        context.clip(to: area)
        context.drawPDFPage(source)
        return context.makeImage()
    }

    static func encode(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw TranslationError.invalidFormulaImage }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw TranslationError.invalidFormulaImage }
        return data as Data
    }
}

@MainActor
final class PDFFormulaNote: ObservableObject, Identifiable {
    typealias Options = PDFBilingualSession.Options
    typealias Explain = @MainActor (String, Data?, Options) async throws -> String
    enum Phase: Equatable { case preview, loading, result(String), failed(TranslationError) }

    let point: CGPoint
    private let explain: Explain
    private let original: PDFFormulaSelection
    @Published private(set) var selection: PDFFormulaSelection
    @Published private(set) var image: CGImage?
    @Published private(set) var options: Options
    @Published private(set) var phase: Phase = .preview
    @Published var usePicture: Bool
    @Published var expression: String
    private var request: Task<Void, Never>?

    init(_ selection: PDFFormulaSelection, point: CGPoint, options: Options = .current,
         explain: @escaping Explain = { text, image, options in
             guard options == .current else { throw TranslationError.settingsChanged }
             let key = try TranslationKeys.read(options.provider, endpoint: options.endpoint)
             return try await TranslationClient(localBaseURL: options.endpoint)
                .explainFormula(text: text, imagePNG: image, provider: options.provider, model: options.model, apiKey: key)
         }) {
        self.point = point
        self.explain = explain
        self.options = options
        original = selection
        self.selection = selection
        image = selection.render()
        expression = selection.text
        usePicture = options.provider.supportsFormulaImage(model: options.model)
    }

    func refresh() {
        cancel()
        options = .current
        if !options.provider.supportsFormulaImage(model: options.model) { usePicture = false }
    }

    func resize(_ value: PDFFormulaSelection? = nil) {
        guard phase != .loading else { return }
        selection = value ?? original
        image = selection.render()
        phase = .preview
    }

    var canSend: Bool {
        phase != .loading && image != nil && selection.isAllowed && (!usePicture || options.provider.supportsFormulaImage(model: options.model)) && (usePicture ||
            !expression.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    func start() {
        guard canSend, let image, PDFFormulaSelection.permitted(selection.page) else { return }
        let text = usePicture ? "" : expression.trimmingCharacters(in: .whitespacesAndNewlines)
        let includeImage = usePicture
        request?.cancel()
        phase = .loading
        request = Task { [weak self, options, explain] in
            do {
                try Task.checkCancellation()
                let png = includeImage ? try PDFFormulaSelection.encode(image) : nil
                let value = try await explain(text, png, options)
                guard !Task.isCancelled else { return }
                self?.phase = .result(value)
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(error as? TranslationError ?? .transport)
            }
        }
    }

    func cancel() {
        request?.cancel()
        request = nil
        phase = .preview
    }

    deinit { request?.cancel() }
}
