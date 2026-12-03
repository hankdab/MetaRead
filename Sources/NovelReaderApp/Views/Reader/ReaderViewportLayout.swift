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
    let size: CGSize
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
