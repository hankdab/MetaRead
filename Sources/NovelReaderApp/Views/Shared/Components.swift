import SwiftUI
import ImageIO
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - Theme

enum AppTheme {
    static let background    = Color(hex: "#FAFAFA")
    static let surface       = Color(hex: "#F0F0F0")
    static let elevatedSurface = Color.white
    static let ink           = Color(hex: "#191919")
    static let mutedInk      = Color(hex: "#696969")
    static let hairline      = Color.black.opacity(0.10)
    static let accent        = Color(hex: "#242424")
    static let success       = Color(hex: "#555555")
    static let destructive   = Color(hex: "#C0392B")
}

// MARK: - Layout containers

struct AppScreen<Content: View>: View {
    var content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content.background(AppTheme.background.ignoresSafeArea())
    }
}

// MARK: - Page header

struct PageHeader: View {
    var title: String
    var subtitle: String?
    var trailingSystemImage: String?
    var trailingAction: (() -> Void)?

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(.system(size: 28, weight: .regular, design: .default))
                    .foregroundStyle(AppTheme.ink)
                    .kerning(0)
                if let subtitle {
                    Text(subtitle)
                        .font(.subheadline)
                        .foregroundStyle(AppTheme.mutedInk)
                        .lineLimit(2)
                }
            }
            Spacer()
            if let trailingSystemImage, let trailingAction {
                Button(action: trailingAction) {
                    Image(systemName: trailingSystemImage)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AppTheme.mutedInk)
                        .frame(width: 44, height: 44)
                        .background(AppTheme.surface, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多")
            }
        }
    }
}

// MARK: - Card

struct PremiumCard<Content: View>: View {
    var content: Content
    init(@ViewBuilder content: () -> Content) { self.content = content() }
    var body: some View {
        content
            .padding(16)
            .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Row layout

struct PremiumRow<Leading: View, Content: View, Trailing: View>: View {
    var leading: Leading
    var content: Content
    var trailing: Trailing

    init(
        @ViewBuilder leading: () -> Leading,
        @ViewBuilder content: () -> Content,
        @ViewBuilder trailing: () -> Trailing
    ) {
        self.leading = leading()
        self.content = content()
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 12) {
            leading
            content
            Spacer(minLength: 8)
            trailing
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 8)
    }
}

// MARK: - Icon chip

struct PremiumIcon: View {
    var systemName: String
    var tint: Color = AppTheme.accent

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 16, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: 32, height: 32)
            .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

// MARK: - Section label

struct PremiumSectionLabel: View {
    var title: String
    var body: some View {
        Text(title.uppercased())
            .font(.caption.weight(.semibold))
            .kerning(0)
            .foregroundStyle(AppTheme.mutedInk)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 2)
    }
}

// MARK: - Search field

struct PremiumSearchField: View {
    var placeholder: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(AppTheme.mutedInk)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(color: .black.opacity(0.02), radius: 4, y: 1)
    }
}

// MARK: - Filter pills

struct SegmentedPillBar<Option: Hashable>: View {
    var options: [(Option, String)]
    @Binding var selection: Option

    var body: some View {
        HStack(spacing: 3) {
            ForEach(options, id: \.0) { option, title in
                Button {
                    withAnimation(.snappy(duration: 0.16)) { selection = option }
                } label: {
                    Text(title)
                        .font(.subheadline.weight(selection == option ? .medium : .regular))
                        .foregroundStyle(selection == option ? AppTheme.ink : AppTheme.mutedInk)
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(
                            selection == option
                                ? AppTheme.elevatedSurface
                                : Color.clear,
                            in: Capsule()
                        )
                        .shadow(color: selection == option ? .black.opacity(0.05) : .clear, radius: 6, y: 2)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Color.black.opacity(0.04), in: Capsule())
    }
}

// MARK: - Chips & badges

struct SmallStatusChip: View {
    var title: String
    var tint: Color

    var body: some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(tint.opacity(0.10), in: Capsule())
    }
}

struct StatusBadge: View {
    var title: String
    var color: Color

    var body: some View {
        Text(title)
            .font(.caption.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.10), in: Capsule())
    }
}

struct FormatBadge: View {
    var format: BookFormat
    var body: some View { StatusBadge(title: format.rawValue.uppercased(), color: color) }

    private var color: Color {
        switch format {
        case .txt:  AppTheme.mutedInk
        case .epub: AppTheme.ink
        case .pdf: .red
        case .web:  AppTheme.accent
        }
    }
}

// MARK: - Divider

struct RowDivider: View {
    var body: some View {
        Rectangle()
            .fill(AppTheme.hairline)
            .frame(height: 1)
            .padding(.leading, 44)
    }
}

// MARK: - Empty state

struct EmptyStateView: View {
    var systemImage: String
    var title: String
    var subtitle: String

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: systemImage)
                .font(.system(size: 38, weight: .light))
                .foregroundStyle(AppTheme.mutedInk.opacity(0.6))
            VStack(spacing: 6) {
                Text(title)
                    .font(.headline.weight(.medium))
                    .foregroundStyle(AppTheme.ink)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(AppTheme.mutedInk)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 320)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding()
    }
}

// MARK: - Section title

struct SectionTitle: View {
    var title: String
    var subtitle: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.headline.weight(.medium))
            if let subtitle {
                Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Stat tile

struct StatTile: View {
    var title: String
    var value: String
    var systemImage: String
    var tint: Color

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.title3.weight(.medium))
                    .monospacedDigit()
                    .foregroundStyle(AppTheme.ink)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(AppTheme.mutedInk)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

// MARK: - Progress pill

struct ProgressPill: View {
    var value: Double
    var body: some View {
        Text(value.formatted(.percent.precision(.fractionLength(0))))
            .font(.caption.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.quaternary, in: Capsule())
    }
}

// MARK: - Book cover

struct BookCoverView: View {
    var book: Book
    @State private var loadedCover: (url: URL, image: PlatformImage)?
    private let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let loadedCover, loadedCover.url == book.resolvedCoverImageURL {
                    CoverImage(image: loadedCover.image)
                } else {
                    generatedCover
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipShape(shape)
            .overlay { shape.strokeBorder(.black.opacity(0.08), lineWidth: 0.5) }
            .background { shape.fill(Color(hex: "#EAE7E0")).offset(x: 2, y: 1) }
        }
        .task(id: book.resolvedCoverImageURL) {
            guard let url = book.resolvedCoverImageURL else { loadedCover = nil; return }
            let image = await BookCoverImageCache.shared.image(for: url)
            guard !Task.isCancelled else { return }
            loadedCover = image.map { (url, $0) }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
    }

    private var generatedCover: some View {
        let dark = book.title.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 } % 2 == 0
        return GeometryReader { proxy in
            let w = proxy.size.width
            ZStack {
                Color(hex: dark ? "#2C2E33" : "#ECE8DF")
                Rectangle().strokeBorder((dark ? Color.white : .black).opacity(dark ? 0.14 : 0.12), lineWidth: 0.5)
                    .padding(max(2, w * 0.06))
                Text(book.title).font(.system(size: max(9, min(24, w * 0.17)), weight: .semibold, design: .serif))
                    .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.7)
                    .padding(.horizontal, w * 0.10).padding(.vertical, w * 0.26)
                Text(book.author).font(.caption2).lineLimit(1).minimumScaleFactor(0.65)
                    .padding(.horizontal, w * 0.1).padding(.bottom, w * 0.13)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }.foregroundStyle(Color(hex: dark ? "#F2F0EB" : "#191919"))
        }
    }
}

// MARK: - Internals

#if os(macOS)
typealias PlatformImage = NSImage
#else
typealias PlatformImage = UIImage
#endif

private struct CoverImage: View {
    var image: PlatformImage
    var body: some View {
        #if os(macOS)
        Image(nsImage: image).resizable().scaledToFill()
        #else
        Image(uiImage: image).resizable().scaledToFill()
        #endif
    }
}

@MainActor
final class BookCoverImageCache {
    static let shared = BookCoverImageCache()
    private let images = NSCache<NSString, PlatformImage>()
    private var pending = [URL: Task<PlatformImage?, Never>]()

    private init() {
        images.totalCostLimit = 48 * 1024 * 1024
    }

    func image(for url: URL) async -> PlatformImage? {
        let key = url.absoluteString as NSString
        if let cached = images.object(forKey: key) { return cached }
        if let running = pending[url] { return await running.value }
        let task = Task { () -> PlatformImage? in
            defer { pending[url] = nil }
            let decoded = await Task.detached(priority: .utility) { await Self.thumbnail(for: url) }.value
            guard let decoded else { return nil }
            #if os(macOS)
            let image = NSImage(cgImage: decoded, size: .zero)
            #else
            let image = UIImage(cgImage: decoded)
            #endif
            images.setObject(image, forKey: key, cost: decoded.bytesPerRow * decoded.height)
            return image
        }
        pending[url] = task
        return await task.value
    }

    nonisolated private static func thumbnail(for url: URL) async -> CGImage? {
        let source: CGImageSource?
        if url.isFileURL {
            source = CGImageSourceCreateWithURL(url as CFURL, nil)
        } else {
            guard ["http", "https"].contains(url.scheme),
                  let (data, response) = try? await URLSession.shared.data(from: url),
                  let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            source = CGImageSourceCreateWithData(data as CFData, nil)
        }
        guard let source else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1200
        ] as CFDictionary)
    }
}

// MARK: - Extensions

extension ReadingStatus {
    var tint: Color {
        switch self {
        case .unread:   .secondary
        case .reading:  AppTheme.accent
        case .finished: AppTheme.success
        }
    }
}

extension DownloadState {
    var tint: Color {
        switch self {
        case .queued:   .secondary
        case .running:  AppTheme.accent
        case .paused:   .orange
        case .failed:   AppTheme.destructive
        case .finished: AppTheme.success
        }
    }
}

extension DownloadKind {
    var title: String {
        switch self {
        case .book:    "整书"
        case .chapter: "章节"
        case .file:    "文件"
        }
    }
}

extension Color {
    init(hex: String) {
        let clean = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let value = UInt64(clean, radix: 16) ?? 0
        let r = Double((value >> 16) & 0xff) / 255
        let g = Double((value >>  8) & 0xff) / 255
        let b = Double( value        & 0xff) / 255
        self.init(red: r, green: g, blue: b)
    }
}

extension View {
    @ViewBuilder
    func platformInlineNavigationTitle() -> some View {
        #if os(iOS)
        navigationBarTitleDisplayMode(.inline)
        #else
        self
        #endif
    }
}
