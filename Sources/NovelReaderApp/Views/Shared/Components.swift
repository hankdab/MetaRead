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
    var body: some View { StatusBadge(title: format == .cbz ? "漫画" : format.rawValue.uppercased(), color: color) }

    private var color: Color {
        switch format {
        case .txt:  AppTheme.mutedInk
        case .epub: AppTheme.ink
        case .pdf: .red
        case .cbz: AppTheme.ink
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
    let book: Book

    var body: some View {
        WithBookCover(book: book) { cover in
            BookCoverFace(book: book, cover: cover, spineEdition: false)
        }
    }
}

/// This view stays mounted as either face rotates out of sight. Both faces
/// switch from the generated edition to the original in the same update.
struct WithBookCover<Content: View>: View {
    let book: Book
    var shouldLoad = true
    @ViewBuilder let content: (BookCoverAsset?) -> Content
    @State private var loaded: (source: URL, asset: BookCoverAsset)?

    private struct Request: Equatable {
        let url: URL?
        let revision: Date?
    }

    var body: some View {
        let url = shouldLoad ? book.coverImageURL : nil
        // A Reader Server sync can replace the image under the same filename.
        let request = Request(url: url, revision: book.isReaderServerBacked == true ? book.updatedAt : nil)
        let current = loaded?.source == url ? loaded?.asset : nil
        // Reuse a warm pair immediately when a drag reverses direction.
        let cached = current ?? url.flatMap { BookCoverImageCache.shared.cachedAsset(for: $0) }
        content(cached)
            .task(id: request) {
                guard let url else { loaded = nil; return }
                // Skip remote requests for books that only flash past mid-swipe.
                if !url.isFileURL && cached == nil {
                    do { try await Task.sleep(for: .milliseconds(90)) } catch { return }
                }
                let asset = await BookCoverImageCache.shared.asset(for: url)
                guard !Task.isCancelled else { return }
                loaded = asset.map { (url, $0) }
            }
    }
}

struct BookCoverFace: View {
    let book: Book
    let cover: BookCoverAsset?
    let spineEdition: Bool
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: spineEdition ? 2 : 6, style: .continuous)
    }

    var body: some View {
        GeometryReader { geometry in
            ZStack {
                if let cover {
                    CoverImage(image: cover.image)
                } else if spineEdition {
                    ShelfJacket(book: book)
                } else {
                    generatedCover
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .overlay {
                if spineEdition { BindingFinish(isSpine: false) }
            }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.black.opacity(0.08), lineWidth: 0.5) }
            .background {
                if !spineEdition { shape.fill(Color(hex: "#EAE7E0")).offset(x: 2, y: 1) }
            }
        }
        .aspectRatio(2.0 / 3.0, contentMode: .fit)
    }

    private var generatedCover: some View {
        let dark = bindingSeed(book.title) % 2 == 0
        return GeometryReader { proxy in
            let w = proxy.size.width
            ZStack {
                Color(hex: dark ? "#2C2E33" : "#ECE8DF")
                Rectangle().strokeBorder((dark ? Color.white : .black).opacity(dark ? 0.14 : 0.12), lineWidth: 0.5)
                    .padding(max(2, w * 0.06))
                Text(book.title).font(.shelfSong(max(9, min(24, w * 0.17))))
                    .multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.7)
                    .padding(.horizontal, w * 0.10).padding(.vertical, w * 0.26)
                Text(book.author).font(.shelfSong(max(9, w * 0.08))).lineLimit(1).minimumScaleFactor(0.65)
                    .padding(.horizontal, w * 0.1).padding(.bottom, w * 0.13)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }.foregroundStyle(Color(hex: dark ? "#F2F0EB" : "#191919"))
        }
    }
}

// MARK: - Shelf bindings

extension Font {
    /// Keep printed lettering proportional to the book. Interface text follows Dynamic Type.
    @MainActor static func shelfSong(_ size: CGFloat, relativeTo style: Font.TextStyle? = nil) -> Font {
        let name = ReaderFontLibrary.song.id
        if let style { return .custom(name, size: size, relativeTo: style) }
        return .custom(name, fixedSize: size)
    }
}

// FNV-1a keeps a title's binding stable across launches and shelf order changes.
private func bindingSeed(_ title: String) -> UInt64 {
    title.utf8.reduce(UInt64(14695981039346656037)) { ($0 ^ UInt64($1)) &* 1099511628211 }
}

private struct BindingPrint {
    let cloth: Color
    let ink: Color
    let spot: Color
    enum Motif { case coast, orbits, arch }
    let motif: Motif
    let mirrored: Bool

    private static let inks = [
        ("#27282C", "#F2E9D0", "#D36D47"), ("#C1CBBA", "#183E36", "#A3422C"),
        ("#EBE0C8", "#312B29", "#AD3621"), ("#9C382A", "#FAEAD2", "#E9B369"),
        ("#203F72", "#F5E9CD", "#EE9462"), ("#DBAF62", "#39281C", "#923926"),
        ("#214B41", "#F6EACA", "#E2AE64"), ("#E5DFD2", "#1D3768", "#C4482D"),
        ("#536571", "#FBF0DB", "#F3B778"), ("#CEAFA0", "#422A30", "#93331E"),
        ("#643246", "#F6E9D7", "#EBA975")
    ]

    init(_ title: String) {
        let seed = bindingSeed(title)
        // The 11 colours and 3 plates are coprime, so each colour gets all three prints.
        let palette = Self.inks[Int(seed % UInt64(Self.inks.count))]
        cloth = Color(hex: palette.0)
        ink = Color(hex: palette.1)
        spot = Color(hex: palette.2)
        motif = switch seed % 3 {
        case 0: .arch
        case 1: .coast
        default: .orbits
        }
        mirrored = seed & 0x80 != 0
    }
}

struct ShelfBookSpine: View {
    let book: Book
    let artwork: CoverBindingArtwork?

    var body: some View {
        let print = BindingPrint(book.title)
        let ink = artwork.map { Color(cgColor: $0.ink) } ?? print.ink
        let accent = artwork.map { Color(cgColor: $0.accent) } ?? print.spot
        let title = book.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let author = book.author.filter { !$0.isWhitespace }
        let shape = RoundedRectangle(cornerRadius: 2, style: .continuous)
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let showsAuthor = w >= 29 && title.count <= 4 && (1...4).contains(author.count)
                && !author.allSatisfy(\.isASCII) && !["未知", "未知作者", "作者未知"].contains(author)
            ZStack {
                if let artwork {
                    Image(decorative: artwork.strip, scale: 1).resizable()
                } else {
                    print.cloth
                    BindingIllustration(print: print)
                        .frame(width: w * 1.42, height: h * 0.178)
                        .position(x: w / 2, y: h * 0.785)
                }
                Circle().fill(accent)
                    .frame(width: w * 0.092, height: w * 0.092)
                    .position(x: w / 2, y: h * 0.082)
                spineTitle(title, width: w, height: h * (showsAuthor ? 0.294 : 0.46))
                    .position(x: w / 2, y: h * (showsAuthor ? 0.277 : 0.36))
                if showsAuthor {
                    Text(author.map(String.init).joined(separator: "\n"))
                        .font(.shelfSong(max(7, w * 0.22)))
                        .multilineTextAlignment(.center)
                        .lineLimit(4).minimumScaleFactor(0.8)
                        .frame(width: w * 0.76, height: h * 0.16)
                        .position(x: w / 2, y: h * 0.512)
                }
            }
            .foregroundStyle(ink)
            .overlay { BindingFinish(isSpine: true) }
            .clipShape(shape)
            .overlay { shape.strokeBorder(.black.opacity(0.19), lineWidth: 0.6) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(book.title))
    }

    @ViewBuilder private func spineTitle(_ title: String, width: CGFloat, height: CGFloat) -> some View {
        if title.allSatisfy(\.isASCII) {
            Text(title)
                .font(.system(size: width * 0.44, weight: .semibold, design: .serif))
                .lineLimit(1).minimumScaleFactor(0.58).frame(width: height)
                .rotationEffect(.degrees(90))
        } else {
            let compact = title.filter { !$0.isWhitespace }
            let limit = min(12, max(7, Int(height / 8.5)))
            let glyphs = compact.count > limit ? String(compact.prefix(limit - 1)) + "︙" : compact
            let step = min(width * 0.62, height / CGFloat(max(1, glyphs.count)))
            let font = Font.shelfSong(step * 0.87)
            Canvas { context, size in
                for (i, glyph) in glyphs.enumerated() {
                    let text = Text(String(glyph)).font(font)
                    context.draw(text, at: CGPoint(x: size.width / 2, y: step * (CGFloat(i) + 0.5)))
                }
            }
            .frame(width: width, height: step * CGFloat(glyphs.count))
        }
    }
}

private struct ShelfJacket: View {
    let book: Book

    var body: some View {
        let print = BindingPrint(book.title)
        GeometryReader { proxy in
            let w = proxy.size.width, h = proxy.size.height
            let title = book.title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            let shortTitle = title.count <= 7
            let titleSize = w * (shortTitle ? 0.17 : 0.133)
            ZStack {
                print.cloth
                BindingMark().frame(width: w * 0.08, height: w * 0.08)
                    .position(x: w * 0.52, y: h * 0.076)
                Text(title)
                    .font(.shelfSong(titleSize))
                    .tracking(w * 0.012).multilineTextAlignment(.center)
                    .lineLimit(shortTitle ? 1 : 2).minimumScaleFactor(0.54)
                    .frame(width: w * 0.8, height: h * 0.245)
                    .position(x: w * 0.52, y: h * 0.247)
                Text(book.author)
                    .font(.shelfSong(w * 0.069))
                    .tracking(w * 0.012).lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: w * 0.76)
                    .position(x: w * 0.52, y: h * 0.412)
                BindingIllustration(print: print)
                    .frame(width: w, height: h * 0.52)
                    .position(x: w / 2, y: h * 0.74)
            }
            .foregroundStyle(print.ink)
        }
    }
}

// A tiny open-book printer's mark, shared by the cover and spine.
private struct BindingMark: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 20, y: size.height / 20)
            var pages = Path()
            for y: CGFloat in [1, 6, 11] {
                pages.move(to: CGPoint(x: 1, y: y))
                pages.addQuadCurve(to: CGPoint(x: 10, y: y + 4), control: CGPoint(x: 6, y: y))
                pages.addQuadCurve(to: CGPoint(x: 19, y: y), control: CGPoint(x: 14, y: y))
            }
            context.stroke(pages, with: .foreground, lineWidth: 2.3)
        }
    }
}

// Small three-ink prints. Work in the same plate coordinates on both faces,
// cropping the outer edges on the spine.
private struct BindingIllustration: View {
    let print: BindingPrint

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 200, y: size.height / 156)
            if print.mirrored {
                context.translateBy(x: 200, y: 0)
                context.scaleBy(x: -1, y: 1)
            }
            switch print.motif {
            case .coast: coast(in: context)
            case .orbits: orbits(in: context)
            case .arch: arch(in: context)
            }
        }
        .clipped()
    }

    private func coast(in context: GraphicsContext) {
        let ink = GraphicsContext.Shading.color(print.ink)
        let spot = GraphicsContext.Shading.color(print.spot)
        context.fill(Path(ellipseIn: CGRect(x: 95, y: 6, width: 66, height: 66)), with: spot)
        // Staggered headlands and a narrow, uninterrupted horizon.
        var far = Path()
        far.move(to: CGPoint(x: 0, y: 34))
        far.addCurve(to: CGPoint(x: 120, y: 86), control1: CGPoint(x: 52, y: 40), control2: CGPoint(x: 58, y: 78))
        far.addLine(to: CGPoint(x: 0, y: 86))
        context.fill(far, with: .color(print.ink.opacity(0.42)))
        var near = Path()
        near.move(to: CGPoint(x: 80, y: 91))
        near.addCurve(to: CGPoint(x: 200, y: 32), control1: CGPoint(x: 153, y: 82), control2: CGPoint(x: 151, y: 42))
        near.addLine(to: CGPoint(x: 200, y: 91))
        context.fill(near, with: ink)
        var birds = Path()
        for (x, y): (CGFloat, CGFloat) in [(54, 22), (73, 31), (38, 29)] {
            birds.move(to: CGPoint(x: x - 6, y: y - 2))
            birds.addQuadCurve(to: CGPoint(x: x, y: y + 1), control: CGPoint(x: x - 3, y: y - 2))
            birds.addQuadCurve(to: CGPoint(x: x + 6, y: y - 2), control: CGPoint(x: x + 3, y: y - 2))
        }
        context.stroke(birds, with: ink, lineWidth: 1.3)
        // Strips widen towards the foreground. Break each strip where the sun falls.
        for i in 0..<20 {
            let t = CGFloat(i)
            let y = 94 + t * 3.2
            let width = 6 + t + sin(t * 4) * 6
            let x = 127 + sin(t * 1.9) * 8
            let height = 0.7 + t * 0.123
            context.fill(Path(CGRect(x: 0, y: y, width: x - width, height: height)), with: ink)
            context.fill(Path(CGRect(x: x + width, y: y, width: 200 - x - width, height: height)), with: ink)
            context.fill(Path(CGRect(x: x - width + 2, y: y, width: 2 * width - 4, height: height)), with: spot)
        }
        var sails = Path()
        sails.addLines([CGPoint(x: 45, y: 105), CGPoint(x: 66, y: 63), CGPoint(x: 66, y: 105)])
        sails.addLines([CGPoint(x: 69, y: 79), CGPoint(x: 83, y: 105), CGPoint(x: 69, y: 105)])
        context.fill(sails, with: spot)
        var hull = Path()
        hull.addLines([CGPoint(x: 39, y: 108), CGPoint(x: 88, y: 108),
                       CGPoint(x: 79, y: 116), CGPoint(x: 48, y: 116)])
        context.fill(hull, with: ink)
    }

    private func orbits(in context: GraphicsContext) {
        let ink = GraphicsContext.Shading.color(print.ink)
        let spot = GraphicsContext.Shading.color(print.spot)
        context.fill(Path(ellipseIn: CGRect(x: 66, y: 19, width: 82, height: 82)), with: spot)
        var rings = context
        rings.translateBy(x: 104, y: 79)
        rings.rotate(by: .degrees(-24))
        for i in 0..<14 {
            let radius = CGFloat(66 + i * 5)
            let rect = CGRect(x: -radius, y: -radius * 0.31, width: radius * 2, height: radius * 0.62)
            rings.stroke(Path(ellipseIn: rect), with: ink, lineWidth: 0.55 + CGFloat(i) * 0.045)
        }
        for (x, y, r): (CGFloat, CGFloat, CGFloat) in [(164, 20, 3), (41, 48, 6), (142, 132, 11)] {
            context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: ink)
        }
    }

    private func arch(in context: GraphicsContext) {
        let ink = GraphicsContext.Shading.color(print.ink)
        context.fill(Path(ellipseIn: CGRect(x: 76, y: 46, width: 48, height: 48)), with: .color(print.spot))
        var arcade = Path()
        for i in 0..<9 {
            let r = CGFloat(33 + i * 4)
            let foot = CGFloat(104 + i * 6)
            arcade.move(to: CGPoint(x: 100 - r, y: foot))
            arcade.addArc(center: CGPoint(x: 100, y: 72), radius: r, startAngle: .degrees(180),
                          endAngle: .degrees(360), clockwise: false)
            arcade.addLine(to: CGPoint(x: 100 + r, y: foot))
        }
        context.stroke(arcade, with: ink, lineWidth: 1.7)
        for i in 0..<7 {
            let step = CGFloat(i)
            let rect = CGRect(x: 69 - step * 5, y: 106 + step * 8, width: 62 + step * 10, height: 6)
            context.fill(Path(rect), with: ink)
        }
    }
}

private struct BindingFinish: View {
    let isSpine: Bool

    // Reuse one deterministic grain tile so the paper doesn't shimmer while turning.
    private static let grain: CGImage? = {
        var state: UInt32 = 1969
        let pixels = (0..<(128 * 128)).map { _ -> UInt8 in
            state = state &* 1664525 &+ 1013904223
            return UInt8(state >> 24)
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: 128, height: 128, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 128,
                       space: CGColorSpaceCreateDeviceGray(), bitmapInfo: [], provider: provider,
                       decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }()

    var body: some View {
        ZStack {
            if let grain = Self.grain {
                Image(decorative: grain, scale: 2).resizable(resizingMode: .tile)
                    .interpolation(.none).opacity(isSpine ? 0.08 : 0.06)
            }
            LinearGradient(stops: isSpine ? [
                .init(color: .black.opacity(0.34), location: 0),
                .init(color: .white.opacity(0.15), location: 0.09),
                .init(color: .clear, location: 0.33),
                .init(color: .clear, location: 0.71),
                .init(color: .black.opacity(0.12), location: 0.92),
                .init(color: .black.opacity(0.34), location: 1)
            ] : [
                .init(color: .black.opacity(0.26), location: 0),
                .init(color: .white.opacity(0.16), location: 0.018),
                .init(color: .black.opacity(0.06), location: 0.046),
                .init(color: .black.opacity(0.22), location: 0.055),
                .init(color: .white.opacity(0.18), location: 0.065),
                .init(color: .clear, location: 0.094),
                .init(color: .clear, location: 0.98),
                .init(color: .black.opacity(0.09), location: 1)
            ], startPoint: .leading, endPoint: .trailing)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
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
final class BookCoverAsset {
    let image: PlatformImage
    let artwork: CoverBindingArtwork?
    let modified: Date?

    init(image: PlatformImage, artwork: CoverBindingArtwork?, modified: Date?) {
        self.image = image
        self.artwork = artwork
        self.modified = modified
    }
}

@MainActor
final class BookCoverImageCache {
    static let shared = BookCoverImageCache()
    private let images = NSCache<NSString, BookCoverAsset>()
    private var pending = [Source: Task<BookCoverAsset?, Never>]()

    private struct Source: Hashable {
        let url: URL
        let modified: Date?

        init(_ original: URL) {
            guard original.isFileURL else { url = original; modified = nil; return }
            url = LibraryCache.resolve(original) ?? original
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            modified = attributes?[.modificationDate] as? Date
        }
    }

    private init() {
        images.totalCostLimit = 48 * 1024 * 1024
    }

    func cachedAsset(for url: URL) -> BookCoverAsset? {
        images.object(forKey: url.absoluteString as NSString)
    }

    func asset(for url: URL) async -> BookCoverAsset? {
        let source = await Task.detached(priority: .userInitiated) { Source(url) }.value
        guard !Task.isCancelled else { return nil }
        let key = source.url.absoluteString as NSString
        if let cached = cachedAsset(for: source.url) {
            if source.modified == nil || source.modified == cached.modified { return cached }
            images.removeObject(forKey: key)
        }
        if let running = pending[source] { return await running.value }
        let task = Task { () -> BookCoverAsset? in
            defer { pending[source] = nil }
            let result = await Task.detached(priority: .utility) { () -> (CGImage, CoverBindingArtwork?)? in
                guard let decoded = await Self.thumbnail(for: source.url) else { return nil }
                return (decoded, CoverBindingArtwork.make(from: decoded))
            }.value
            guard let (decoded, artwork) = result else { return nil }
            #if os(macOS)
            let image = NSImage(cgImage: decoded, size: .zero)
            #else
            let image = UIImage(cgImage: decoded)
            #endif
            let asset = BookCoverAsset(image: image, artwork: artwork, modified: source.modified)
            let stripCost = artwork.map { $0.strip.bytesPerRow * $0.strip.height } ?? 0
            images.setObject(asset, forKey: key, cost: decoded.bytesPerRow * decoded.height + stripCost)
            return asset
        }
        pending[source] = task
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
