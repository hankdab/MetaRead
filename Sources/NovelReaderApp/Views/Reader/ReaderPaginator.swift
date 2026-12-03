import Foundation
import CoreText

struct ReaderPageSlice {
    let nsRange: NSRange
    var isFirstPage: Bool { nsRange.location == 0 }
    let text: NSAttributedString
}

final class ReaderPagination: @unchecked Sendable {
    let pages: [ReaderPageSlice]
    init(_ pages: [ReaderPageSlice]) { self.pages = pages }

    func pageIndex(anchorLocation: Int) -> Int {
        var low = 0, high = pages.count
        while low < high {
            let mid = low + (high - low) / 2
            if pages[mid].nsRange.location <= anchorLocation { low = mid + 1 }
            else { high = mid }
        }
        return max(0, low - 1)
    }
}

final class ReaderPaginator: @unchecked Sendable {
    static let shared = ReaderPaginator()
    private struct Key: Hashable {
        var document: UUID
        var width, height: CGFloat
    }
    private let cache = NSCache<ReaderCacheKey<Key>, ReaderPagination>()
    private init() {
        cache.countLimit = 16
        cache.totalCostLimit = 24 * 1024 * 1024
    }

    func paginate(_ document: ReaderDocument, pageSize: CGSize) -> ReaderPagination {
        guard pageSize.width > 0, pageSize.height > 0 else { return ReaderPagination([]) }
        let key = ReaderCacheKey(Key(document: document.id, width: pageSize.width, height: pageSize.height))
        if let cached = cache.object(forKey: key) { return cached }
        let setter = CTFramesetterCreateWithAttributedString(document.text)
        let path = CGPath(rect: CGRect(origin: .zero, size: pageSize), transform: nil)
        var slices = [ReaderPageSlice]()
        var offset = 0
        while offset < document.text.length {
            if Task.isCancelled { return ReaderPagination([]) }
            let frame = CTFramesetterCreateFrame(setter, CFRange(location: offset, length: 0), path, nil)
            let visible = CTFrameGetVisibleStringRange(frame)
            // A transient zero-height/tiny viewport cannot fit even one line. Retry on resize.
            guard visible.length > 0 else { return ReaderPagination([]) }
            let range = NSRange(location: offset, length: visible.length)
            slices.append(ReaderPageSlice(nsRange: range, text: document.text.attributedSubstring(from: range)))
            offset = NSMaxRange(range)
        }
        let result = ReaderPagination(slices)
        cache.setObject(result, forKey: key, cost: document.text.length * 24)
        return result
    }
}
