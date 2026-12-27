import SwiftUI

extension GeometryProxy {
    var readerDivisions: [CGRect] {
        #if compiler(>=6.4) && os(iOS) && !targetEnvironment(macCatalyst)
        if #available(iOS 27.1, *) {
            // Retain pane positions while the hinge becomes active or inactive.
            return reservedRegions(kind: .division, options: .includeInactive).map { region in
                CGRect(x: region.frame.minX - region.margins.leading,
                       y: region.frame.minY - region.margins.top,
                       width: region.frame.width + region.margins.leading + region.margins.trailing,
                       height: region.frame.height + region.margins.top + region.margins.bottom)
            }
        }
        #endif
        return []
    }
}

struct ReaderViewportLayout: Equatable, Sendable {
    static func hasSideStatusArea(size: CGSize, insets: EdgeInsets) -> Bool {
        // Keep camera clearance on short landscape phones and devices with a symmetric inset.
        (size.width < size.height || size.height >= 560) && insets.trailing >= 48 && insets.leading < 48
    }

    let size: CGSize
    let division: CGRect?
    let left: CGRect
    let right: CGRect?
    let spine: CGRect?
    let sidebar: CGRect?
    let wide: Bool
    let horizontalMargin: CGFloat
    var isSpread: Bool { right != nil }
    var contentSize: CGSize {
        CGSize(width: max(0, min(left.width, right?.width ?? left.width) - 2 * horizontalMargin),
               height: max(0, left.height - 68))
    }

    init(size: CGSize, divisions: [CGRect] = [], mode: ReaderReadingMode = .paged,
         dualPage: Bool = true, showSidebar: Bool = true, viewportWidth: CGFloat? = nil) {
        self.size = size
        let bounds = CGRect(origin: .zero, size: size)
        let fold = divisions.map { $0.intersection(bounds) }.first {
            !$0.isNull && !$0.isEmpty &&
            (($0.height >= size.height * 0.7 && $0.minX >= 110 && size.width - $0.maxX >= 110) ||
             ($0.width >= size.width * 0.7 && $0.minY >= 100 && size.height - $0.maxY >= 100))
        }
        division = fold
        let horizontal = fold.flatMap { $0.width > $0.height ? $0 : nil }
        let vertical = fold.flatMap { $0.height >= $0.width ? $0 : nil }
        // Keep spread and sidebar availability stable when the controls reserve a gutter.
        let availableWidth = viewportWidth ?? size.width
        wide = horizontal == nil && availableWidth >= 560 && (vertical != nil || availableWidth >= 760)
        let middle = vertical ?? CGRect(x: (size.width - 28) / 2, y: 0, width: 28, height: size.height)
        let leading = CGRect(x: 0, y: 0, width: middle.minX, height: size.height)
        let trailing = CGRect(x: middle.maxX, y: 0, width: size.width - middle.maxX, height: size.height)
        horizontalMargin = size.width < 560 ? 22 : 36

        if wide && mode == .paged && dualPage {
            left = leading
            right = trailing
            spine = middle
            sidebar = nil
        } else {
            right = nil
            spine = nil
            let showsSidebar = wide && mode == .scroll && showSidebar
            sidebar = showsSidebar ? leading : nil
            var region = showsSidebar ? trailing : bounds
            if let horizontal {
                let top = CGRect(x: 0, y: 0, width: size.width, height: horizontal.minY)
                let bottom = CGRect(x: 0, y: horizontal.maxY, width: size.width, height: size.height - horizontal.maxY)
                region = top.height >= bottom.height ? top : bottom
            } else if vertical != nil && !showsSidebar && mode == .paged {
                region = leading.width >= trailing.width ? leading : trailing
            }
            let width = min(region.width, (wide ? 680 : 620) + 2 * horizontalMargin)
            left = CGRect(x: region.midX - width / 2, y: region.minY, width: width, height: region.height)
        }
    }
}

enum PDFPageTurn {
    static func isFitted(scale: CGFloat, estimated: CGFloat, applied: CGFloat) -> Bool {
        // Duo's system rail can change PDFKit's estimate after the cover has been fitted.
        // Accept the scale we actually applied, without treating a pinch as an automatic fit.
        guard scale > 0, estimated > 0 else { return false }
        return scale <= estimated * 1.02 || (applied > 0 && abs(scale - applied) < 0.001)
    }

    /// A short flick must finish in the same direction as the drag.
    static func direction(translation: CGSize, velocity: CGSize = .zero) -> Int? {
        let x = translation.width
        guard abs(x) > abs(translation.height) * 1.5 else { return nil }
        let flick = abs(x) >= 22 && abs(velocity.width) >= 380 &&
            abs(velocity.width) > abs(velocity.height) && x.sign == velocity.width.sign
        guard abs(x) >= 48 || flick else { return nil }
        return x < 0 ? 1 : -1
    }

    static func destination(from page: Int, step: Int, count: Int, spread: Bool) -> Int? {
        guard (0..<count).contains(page), step == 1 || step == -1 else { return nil }
        if !spread {
            let target = page + step
            return (0..<count).contains(target) ? target : nil
        }
        // PDFKit's book layout is [0], [1,2], [3,4], ... . A jump can select either leaf.
        let leading = page == 0 ? 0 : page - (page - 1) % 2
        if step < 0 { return leading == 0 ? nil : max(0, leading - 2) }
        let next = leading == 0 ? 1 : leading + 2
        guard next < count else { return nil }
        // Reaching the last spread should also finish the book when it has two leaves.
        return next == count - 2 ? count - 1 : next
    }
}

enum TwoFingerSidebarGesture {
    /// Returns `false` to dismiss the sidebar on a two-finger swipe left, `true` to open
    /// on a two-finger swipe right, or `nil` when the gesture is vertical or sub-threshold.
    static func targetVisibility(translation: CGPoint, velocity: CGPoint) -> Bool? {
        let absX = abs(translation.x), absY = abs(translation.y)
        guard absX > absY * 1.15 else { return nil }
        if translation.x <= -38 || (velocity.x <= -280 && translation.x <= -16) {
            return false
        }
        if translation.x >= 38 || (velocity.x >= 280 && translation.x >= 16) {
            return true
        }
        return nil
    }
}
