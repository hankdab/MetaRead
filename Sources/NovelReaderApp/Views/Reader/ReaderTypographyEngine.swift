import SwiftUI
import CoreText
import ImageIO

enum ReaderTypography {
    static let compactPunctuation = Set("，、。；：！？")

    static func punctuationFont(theme: ReaderTheme, character: Character) -> CTFont {
        ReaderTypographyEngine.shared.punctuationFont(theme: theme, character: character)
    }

    static func baseFont(theme: ReaderTheme, applyCustomWeight: Bool = true) -> CTFont {
        #if os(macOS)
        let weight: NSFont.Weight = theme.isBold ? .semibold : (theme.fontDesign == .cute ? .medium : .regular)
        let system = NSFont.systemFont(ofSize: theme.fontSize, weight: weight)
        let design: NSFontDescriptor.SystemDesign = switch theme.fontDesign {
        case .serif: .serif
        case .sans: .default
        case .cute, .rounded: .rounded
        case .mono: .monospaced
        }
        let base = theme.customFontName.flatMap { NSFont(name: $0, size: theme.fontSize) }
            ?? NSFont(descriptor: system.fontDescriptor.withDesign(design) ?? system.fontDescriptor, size: theme.fontSize) ?? system
        #else
        let weight: UIFont.Weight = theme.isBold ? .semibold : (theme.fontDesign == .cute ? .medium : .regular)
        let system = UIFont.systemFont(ofSize: theme.fontSize, weight: weight)
        let design: UIFontDescriptor.SystemDesign = switch theme.fontDesign {
        case .serif: .serif
        case .sans: .default
        case .cute, .rounded: .rounded
        case .mono: .monospaced
        }
        let base = theme.customFontName.flatMap { UIFont(name: $0, size: theme.fontSize) }
            ?? UIFont(descriptor: system.fontDescriptor.withDesign(design) ?? system.fontDescriptor, size: theme.fontSize)
        #endif
        if applyCustomWeight, theme.isBold, theme.customFontName != nil,
           let bold = CTFontCreateCopyWithSymbolicTraits(base as CTFont, 0, nil, .boldTrait, .boldTrait) {
            return bold
        }
        return base as CTFont
    }

    static func makePunctuationFont(theme: ReaderTheme, character: Character) -> CTFont {
        let base = baseFont(theme: theme, applyCustomWeight: false)
        let text = String(character)
        let resolved = CTFontCreateForString(base, text as CFString, CFRange(location: 0, length: text.utf16.count))
        var code = text.utf16.first!
        var glyph: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(resolved, &code, &glyph, 1) else { return resolved }
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(resolved, .default, &glyph, &advance, 1)
        let bounds = CTFontGetBoundingRectsForGlyphs(resolved, .default, &glyph, nil, 1)
        // Songti has no half-width feature. Trim only the empty glyph advance, not the ink or source text.
        let compactAdvance = min(advance.width, max(theme.fontSize * 0.45, bounds.maxX + theme.fontSize * 0.12))
        let descriptor = CTFontDescriptorCreateWithAttributes([
            kCTFontFixedAdvanceAttribute: compactAdvance
        ] as CFDictionary)
        return CTFontCreateCopyWithAttributes(resolved, theme.fontSize, nil, descriptor)
    }

    static func punctuationFonts(theme: ReaderTheme) -> [Character: Font] {
        Dictionary(uniqueKeysWithValues: compactPunctuation.map { ($0, Font(punctuationFont(theme: theme, character: $0))) })
    }

    static func attributedParagraph(_ text: String, fonts: [Character: Font]) -> AttributedString {
        var result = AttributedString(text)
        let indices = Array(result.characters.indices)
        for index in indices where compactPunctuation.contains(result.characters[index]) {
            let next = result.characters.index(after: index)
            result[index..<next].font = fonts[result.characters[index]]
        }
        return result
    }
}


struct ReaderTypographyKey: Hashable, Sendable {
    let design: ReaderFontDesign
    let customFont: String?
    let size, lineSpacing, paragraphSpacing, indent, kern: Double
    let bold: Bool
    let ink: String

    init(_ theme: ReaderTheme) {
        design = theme.fontDesign
        customFont = theme.customFontName
        size = theme.fontSize
        lineSpacing = theme.lineSpacing
        paragraphSpacing = theme.paragraphSpacing
        indent = theme.effectiveFirstLineIndent
        kern = theme.fontDesign == .cute ? max(0.4, theme.effectiveCharacterSpacing) : theme.effectiveCharacterSpacing
        bold = theme.isBold
        ink = theme.foregroundHex
    }
}

// NSCache uses NSObject equality. Keep the value as well as its hash to handle collisions.
final class ReaderCacheKey<Value: Hashable>: NSObject {
    let value: Value
    private let cachedHash: Int
    init(_ value: Value) {
        self.value = value
        cachedHash = value.hashValue
    }
    override var hash: Int { cachedHash }
    override func isEqual(_ object: Any?) -> Bool { (object as? ReaderCacheKey)?.value == value }
}

// Only immutable attributed strings with immutable attribute values cross queues.
final class ReaderDocument: @unchecked Sendable {
    let id = UUID()
    let text: NSAttributedString
    let containsImages: Bool
    init(_ text: NSAttributedString, containsImages: Bool = false) {
        self.text = text
        self.containsImages = containsImages
    }
}

extension NSAttributedString.Key {
    static let yuanYueInlineImageURL = NSAttributedString.Key("YuanYueInlineImageURL")
}

private final class InlineImageMetrics {
    let size: CGSize
    init(_ size: CGSize) { self.size = size }

    func delegate() -> CTRunDelegate? {
        var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateVersion1,
            dealloc: { Unmanaged<InlineImageMetrics>.fromOpaque($0).release() },
            getAscent: { Unmanaged<InlineImageMetrics>.fromOpaque($0).takeUnretainedValue().size.height },
            getDescent: { _ in 0 },
            getWidth: { Unmanaged<InlineImageMetrics>.fromOpaque($0).takeUnretainedValue().size.width })
        let ref = Unmanaged.passRetained(self)
        let delegate = CTRunDelegateCreate(&callbacks, ref.toOpaque())
        if delegate == nil { ref.release() }
        return delegate
    }
}

final class ReaderTypographyEngine: @unchecked Sendable {
    static let shared = ReaderTypographyEngine()
    private struct FontKey: Hashable {
        var name: String?
        var design: ReaderFontDesign
        var size: Double
        var bold: Bool
        var character: Character
    }
    private struct ChapterKey: Hashable {
        var chapterID: UUID
        var title, content: String
        var imageWidth, imageHeight: CGFloat
        var typography: ReaderTypographyKey
    }
    private let fonts = NSCache<ReaderCacheKey<FontKey>, CTFont>()
    private let chapters = NSCache<ReaderCacheKey<ChapterKey>, ReaderDocument>()

    private init() {
        fonts.countLimit = 256
        chapters.countLimit = 12
        chapters.totalCostLimit = 16 * 1024 * 1024
    }

    func punctuationFont(theme: ReaderTheme, character: Character) -> CTFont {
        let key = ReaderCacheKey(FontKey(name: theme.customFontName, design: theme.fontDesign,
                                         size: theme.fontSize, bold: theme.isBold, character: character))
        if let cached = fonts.object(forKey: key) { return cached }
        let font = ReaderTypography.makePunctuationFont(theme: theme, character: character)
        fonts.setObject(font, forKey: key)
        return font
    }

    func document(chapter: Chapter, theme: ReaderTheme, maxImageWidth: CGFloat = 480,
                  pageHeight: CGFloat = 600) -> ReaderDocument {
        let hasImages = chapter.localText.contains("[[yuanyue-img:")
        let width = hasImages ? max(1, maxImageWidth) : 0
        let height = hasImages ? max(1, min(420, pageHeight * 0.7)) : 0
        let style = ReaderTypographyKey(theme)
        let key = ReaderCacheKey(ChapterKey(chapterID: chapter.id, title: chapter.title,
                                            content: chapter.localText, imageWidth: width, imageHeight: height, typography: style))
        if let cached = chapters.object(forKey: key) { return cached }

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = style.lineSpacing
        paragraph.paragraphSpacing = style.paragraphSpacing
        paragraph.firstLineHeadIndent = max(0, style.indent * style.size)
        paragraph.alignment = .justified
        #if os(macOS)
        let ink = NSColor(Color(hex: style.ink))
        #else
        let ink = UIColor(Color(hex: style.ink))
        #endif
        let attributes: [NSAttributedString.Key: Any] = [
            .font: ReaderTypography.baseFont(theme: theme), .foregroundColor: ink,
            .kern: style.kern, .paragraphStyle: paragraph.copy() as! NSParagraphStyle
        ]
        let result = NSMutableAttributedString(string: chapter.localText, attributes: attributes)
        let compact = Dictionary(uniqueKeysWithValues: ReaderTypography.compactPunctuation.map {
            ($0, punctuationFont(theme: theme, character: $0))
        })
        var offset = 0
        result.beginEditing()
        for character in chapter.localText {
            let length = character.utf16.count
            if let font = compact[character] {
                result.addAttribute(.font, value: font, range: NSRange(location: offset, length: length))
            }
            offset += length
        }
        if hasImages { insertImages(in: result, width: width, height: height) }
        result.endEditing()
        if !chapter.title.isEmpty {
            var headingTheme = theme
            headingTheme.fontSize = max(24, style.size * 1.4)
            headingTheme.isBold = true
            let heading = NSMutableParagraphStyle()
            heading.paragraphSpacing = max(22, style.paragraphSpacing * 1.6)
            result.insert(NSAttributedString(string: chapter.title + "\n", attributes: [
                .font: ReaderTypography.baseFont(theme: headingTheme), .foregroundColor: ink,
                .paragraphStyle: heading.copy() as! NSParagraphStyle
            ]), at: 0)
        }
        let document = ReaderDocument(NSAttributedString(attributedString: result), containsImages: hasImages)
        chapters.setObject(document, forKey: key, cost: result.length * 12)
        return document
    }

    private static let marker = try! NSRegularExpression(pattern: #"(?m)^\[\[yuanyue-img:([^\]\r\n]+)\]\]$"#)

    private func insertImages(in text: NSMutableAttributedString, width: CGFloat, height: CGFloat) {
        let source = text.string as NSString
        let matches = Self.marker.matches(in: text.string, range: NSRange(location: 0, length: source.length))
        let root = EPUBMediaCache.root.standardizedFileURL
        for match in matches.reversed() {
            let relative = source.substring(with: match.range(at: 1))
            let url = root.appending(path: relative).standardizedFileURL
            guard url.path.hasPrefix(root.path + "/"),
                  let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: ceil(max(width, height) * 2)
                  ] as CFDictionary) else {
                text.replaceCharacters(in: match.range, with: "〔插图缺失〕")
                continue
            }
            let scale = min(width / CGFloat(image.width), height / CGFloat(image.height))
            let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
            guard let delegate = InlineImageMetrics(size).delegate() else { continue }
            let attachment = NSTextAttachment()
            #if os(macOS)
            attachment.image = NSImage(cgImage: image, size: size)
            #else
            attachment.image = UIImage(cgImage: image)
            #endif
            attachment.bounds = CGRect(origin: .zero, size: size)
            let alignment = NSMutableParagraphStyle()
            alignment.alignment = .center
            let run = NSAttributedString(string: "\u{FFFC}", attributes: [
                .yuanYueInlineImageURL: url, .attachment: attachment, .paragraphStyle: alignment,
                NSAttributedString.Key(kCTRunDelegateAttributeName as String): delegate
            ])
            text.replaceCharacters(in: match.range, with: run)
        }
    }
}
