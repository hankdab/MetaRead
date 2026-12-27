import PDFKit
import Vision

/// The page stays on the main actor. Only a bounded, immutable raster reaches Vision.
@MainActor
enum PDFScanRecognizer {
    enum Failure: Error { case tooLarge, unavailable }
    private static var busy = false

    // PDFView can add selectable Live Text after opening a bitmap page.
    // The backing page still needs the scan-specific paper and ink checks.
    static func imageBacked(_ page: PDFPage) -> Bool {
        guard let dict = page.pageRef?.dictionary else { return false }
        var resources: CGPDFDictionaryRef?, fonts: CGPDFDictionaryRef?, objects: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(dict, "Resources", &resources), let resources,
              !CGPDFDictionaryGetDictionary(resources, "Font", &fonts),
              CGPDFDictionaryGetDictionary(resources, "XObject", &objects), let objects else { return false }
        return CGPDFDictionaryGetCount(objects) > 0
    }

    static func recognize(_ page: PDFPage) async throws -> [PDFTextRegion] {
        // Even during rapid page changes only one bitmap/request may be live.
        while busy { try await Task.sleep(for: .milliseconds(40)) }
        try Task.checkCancellation()
        guard let document = page.document, !document.isLocked, document.allowsCopying,
              page.rotation == 0, let source = page.pageRef, source.rotationAngle == 0,
              page.numberOfCharacters == 0 || (page.numberOfCharacters <= 16_000 &&
                page.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true)
        else { return [] }
        busy = true
        defer { busy = false }
        let crop = page.bounds(for: .cropBox)
        guard !crop.isNull, !crop.isInfinite, abs(crop.minX) <= 100_000, abs(crop.minY) <= 100_000,
              (16...2048).contains(crop.width), (16...2048).contains(crop.height),
              page.annotations.count <= 512 else { throw Failure.tooLarge }
        let annotations = page.annotations.map(\.bounds)
        let image = try raster(source, crop: crop)
        try Task.checkCancellation()
        let job = Job()
        let task = Task.detached(priority: .userInitiated) {
            try job.run(image, crop: crop, excluding: annotations)
        }
        let rows = await withTaskCancellationHandler {
            await task.result
        } onCancel: {
            task.cancel()
            job.request.cancel()
        }
        try Task.checkCancellation()
        guard page.document === document, !document.isLocked, document.allowsCopying,
              page.rotation == 0, page.bounds(for: .cropBox) == crop,
              page.annotations.map(\.bounds) == annotations else { return [] }
        return try rows.get()
    }

    private static func raster(_ source: CGPDFPage, crop: CGRect) throws -> CGImage {
        let scale = min(3, 2400 / max(crop.width, crop.height))
        let width = Int(ceil(crop.width * scale)), height = Int(ceil(crop.height * scale))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { throw Failure.unavailable }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: CGFloat(width) / crop.width, y: CGFloat(height) / crop.height)
        context.translateBy(x: -crop.minX, y: -crop.minY)
        context.clip(to: crop)
        context.drawPDFPage(source)
        guard let image = context.makeImage() else { throw Failure.unavailable }
        return image
    }

    // One worker owns the request. The only concurrent operation is Vision's cancel().
    private final class Job: @unchecked Sendable {
        let request = VNRecognizeTextRequest()

        func run(_ image: CGImage, crop: CGRect, excluding annotations: [CGRect]) throws -> [PDFTextRegion] {
            try Task.checkCancellation()
            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            request.automaticallyDetectsLanguage = true
            let available = try request.supportedRecognitionLanguages()
            let languages = ["en-US", "zh-Hans", "zh-Hant", "fr-FR", "de-DE", "es-ES", "ja-JP", "ko-KR"]
            request.recognitionLanguages = languages.filter(available.contains)
            try Task.checkCancellation()
            try VNImageRequestHandler(cgImage: image, orientation: .up).perform([request])
            try Task.checkCancellation()
            let observations = request.results ?? []
            guard observations.count <= 256 else { throw Failure.tooLarge }
            // Both Vision and PDF use a bottom-left origin. Include the crop offset exactly once.
            let boxes = observations.map {
                $0.boundingBox.applying(CGAffineTransform(a: crop.width, b: 0, c: 0, d: crop.height,
                                                         tx: crop.minX, ty: crop.minY))
            }
            var lines: [(text: String, bounds: CGRect)] = []
            var remaining = 16_000
            for (index, item) in observations.enumerated() {
                let box = boxes[index]
                guard crop.contains(box), (3...180).contains(box.height), box.width >= 1,
                      abs(item.topLeft.y - item.topRight.y) * crop.height <= box.height * 0.20,
                      !annotations.contains(where: { $0.intersects(box.insetBy(dx: -1, dy: -1)) }),
                      !boxes.indices.contains(where: { $0 != index && boxes[$0].intersects(box) }),
                      let candidate = item.topCandidates(1).first, candidate.confidence >= 0.6 else { continue }
                let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, text.utf16.count <= 400,
                      text.rangeOfCharacter(from: .controlCharacters) == nil else { continue }
                remaining -= text.utf16.count
                guard remaining >= 0 else { throw Failure.tooLarge }
                lines.append((text, box))
            }
            guard !lines.isEmpty else { return [] }
            let typical = lines.map(\.bounds.height).sorted()[(lines.count - 1) / 2]
            return lines.map {
                PDFTextRegion(text: $0.text, bounds: $0.bounds, isHeading: $0.bounds.height > 1.3 * typical)
            }.sorted {
                if $0.bounds.midY == $1.bounds.midY { return $0.bounds.minX < $1.bounds.minX }
                return $0.bounds.midY > $1.bounds.midY
            }
        }
    }
}
