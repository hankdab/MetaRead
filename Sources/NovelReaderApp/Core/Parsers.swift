import Compression
import Foundation
import CryptoKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import func zlib.crc32

struct TextDecoder {
    func decode(_ data: Data) -> String? {
        let encodings: [String.Encoding] = [
            .utf8,
            .unicode,
            .utf16,
            .utf16LittleEndian,
            .utf16BigEndian,
            .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))),
            .init(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_2312_80.rawValue)))
        ]

        for encoding in encodings {
            if let text = String(data: data, encoding: encoding), !text.isEmpty {
                return text
            }
        }
        return nil
    }
}

struct PlainTextBookParser {
    func parse(title: String, author: String, text: String) -> Book {
        let chapters = splitChapters(text)
        return Book(
            title: title,
            author: author,
            summary: "从本地或 NAS 导入的 TXT 小说。",
            coverSymbol: "doc.text.fill",
            format: .txt,
            sourceName: "导入",
            localURL: nil,
            status: .unread,
            progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
            chapters: chapters,
            addedAt: .now,
            updatedAt: .now
        )
    }

    private func splitChapters(_ text: String) -> [Chapter] {
        let lines = text.components(separatedBy: .newlines)
        var chapters: [Chapter] = []
        var currentTitle = "正文"
        var buffer: [String] = []
        var index = 0
        let pattern = #"^\s*(第[一二三四五六七八九十百千万零〇\d]+[章节卷回].*|Chapter\s+\d+.*)$"#

        for line in lines {
            if line.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                if !buffer.isEmpty {
                    chapters.append(Chapter(index: index, title: currentTitle, url: nil, localText: buffer.joined(separator: "\n"), isDownloaded: true))
                    index += 1
                    buffer.removeAll()
                }
                currentTitle = line.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                buffer.append(line)
            }
        }

        if !buffer.isEmpty {
            chapters.append(Chapter(index: index, title: currentTitle, url: nil, localText: buffer.joined(separator: "\n"), isDownloaded: true))
        }

        if chapters.isEmpty {
            return [Chapter(index: 0, title: "正文", url: nil, localText: text, isDownloaded: true)]
        }
        return chapters
    }
}

struct PDFBookParser {
    func parse(url: URL, author: String, sourceName: String) throws -> Book {
        guard let document = PDFDocument(url: url), !document.isLocked, document.pageCount > 0,
              let first = document.page(at: 0) else { throw AppServiceError.invalidResponse }
        func attribute(_ key: PDFDocumentAttribute, fallback: String) -> String {
            let value = (document.documentAttributes?[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.flatMap { $0.isEmpty ? nil : $0 } ?? fallback
        }
        var chapters: [Chapter] = []
        func append(_ title: String, page: Int) {
            chapters.append(Chapter(index: chapters.count, remoteIndex: page, title: title,
                                    url: nil, localText: "", isDownloaded: true))
        }
        func visitChildren(of node: PDFOutline) {
            for index in 0..<node.numberOfChildren {
                guard let child = node.child(at: index) else { continue }
                if let page = (child.destination ?? (child.action as? PDFActionGoTo)?.destination)?.page {
                    let index = document.index(for: page)
                    if index < document.pageCount { append(child.label ?? "第 \(index + 1) 页", page: index) }
                }
                visitChildren(of: child)
            }
        }
        if let root = document.outlineRoot { visitChildren(of: root) }
        if chapters.isEmpty {
            for start in stride(from: 0, to: document.pageCount, by: 20) {
                append("第 \(start + 1)–\(min(start + 20, document.pageCount)) 页", page: start)
            }
        }
        let box = first.bounds(for: .cropBox)
        let rotated = first.rotation % 180 != 0
        let width = max(1, rotated ? box.height : box.width)
        let height = max(1, rotated ? box.width : box.height)
        let scale = min(400 / width, 600 / height)
        let image = first.thumbnail(of: CGSize(width: width * scale, height: height * scale), for: .cropBox)
        #if os(macOS)
        let data = image.tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:])
        #else
        let data = image.pngData()
        #endif
        guard let data else { throw AppServiceError.invalidResponse }
        let cover = EPUBCoverCache().directory.appending(path: UUID().uuidString + ".png")
        try data.write(to: cover, options: .atomic)
        return Book(title: attribute(.titleAttribute, fallback: url.deletingPathExtension().lastPathComponent),
                    author: attribute(.authorAttribute, fallback: author), summary: "共 \(document.pageCount) 页 · PDF 原版阅读",
                    coverSymbol: "doc.richtext", coverImageURL: cover, format: .pdf, sourceName: sourceName,
                    localURL: url, status: .unread, progress: .init(chapterIndex: 0, scrollOffset: 0, percentage: 0),
                    chapters: chapters, addedAt: .now, updatedAt: .now)
    }
}

private enum ComicError: LocalizedError {
    case invalidArchive, noPages, unsupported, invalidPage, tooLarge

    var errorDescription: String? {
        switch self {
        case .invalidArchive: "漫画压缩包无法读取，请检查文件是否完整，或重新打包为普通 ZIP。"
        case .noPages: "未找到漫画图片，请选择包含 JPG、PNG 或 WebP 等图片的 CBZ 或 ZIP。"
        case .unsupported: "暂不支持加密或特殊压缩的漫画，请改用未加密的普通 ZIP。"
        case .invalidPage: "漫画页损坏或格式不受支持，请检查原始图片。"
        case .tooLarge: "漫画页过大，请缩小图片或将长图分段后重新打包。"
        }
    }
}

/// Index the ZIP without extracting members to disk. Decode only the displayed pages.
struct ComicArchive: Sendable {
    private let archive: ZIPArchive
    private let pages: [String]
    var pageCount: Int { pages.count }

    init(url: URL) throws {
        guard url.isFileURL else { throw ComicError.invalidArchive }
        do { archive = try ZIPArchive(url: url) }
        catch { throw ComicError.invalidArchive }
        let extensions: Set<String> = ["jpeg", "jpg", "png", "webp", "gif", "heic", "heif", "bmp"]
        let files = archive.entries.keys.filter { name in
            guard !name.hasPrefix("/"), !name.hasSuffix("/"), !name.contains("\\"),
                  !name.contains(":"), !name.contains("\0"),
                  extensions.contains((name as NSString).pathExtension.lowercased()) else { return false }
            return name.split(separator: "/").allSatisfy {
                !$0.hasPrefix(".") && $0 != "__MACOSX" && $0 != "Thumbs.db"
            }
        }
        guard !files.isEmpty else { throw ComicError.noPages }
        for name in files {
            guard let entry = archive.entries[name], entry.flags & 1 == 0,
                  entry.method == 0 || entry.method == 8 else { throw ComicError.unsupported }
        }
        // A fixed locale preserves page numbers when devices use different system languages.
        let locale = Locale(identifier: "en_US_POSIX")
        pages = files.sorted { lhs, rhs in
            let a = (lhs as NSString).deletingLastPathComponent
            let b = (rhs as NSString).deletingLastPathComponent
            let options: String.CompareOptions = [.numeric, .caseInsensitive, .forcedOrdering]
            return (a == b ? lhs.compare(rhs, options: options, locale: locale)
                           : a.compare(b, options: options, locale: locale)) == .orderedAscending
        }
    }

    fileprivate var chapters: [Chapter] {
        var result: [Chapter] = []
        var start = 0
        while start < pages.count {
            let folder = (pages[start] as NSString).deletingLastPathComponent
            var end = start + 1
            while end < pages.count, end - start < 20,
                  (pages[end] as NSString).deletingLastPathComponent == folder { end += 1 }
            let range = end == start + 1 ? "第 \(end) 页" : "第 \(start + 1)–\(end) 页"
            let title = folder.isEmpty ? range : "\((folder as NSString).lastPathComponent) · \(range)"
            result.append(Chapter(index: result.count, remoteIndex: start, title: title,
                                  url: nil, localText: "", isDownloaded: true))
            start = end
        }
        return result
    }

    private func source(at index: Int) throws -> (CGImageSource, CGSize) {
        guard pages.indices.contains(index), let entry = archive.entries[pages[index]] else {
            throw ComicError.invalidPage
        }
        guard max(entry.compressedSize, entry.uncompressedSize) <= 32 * 1024 * 1024 else {
            throw ComicError.tooLarge
        }
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        let allowed: [UTType] = [.jpeg, .png, .webP, .gif, .heic, .heif, .bmp]
        guard let bytes = try? archive.dataFile(named: pages[index]),
              let source = CGImageSourceCreateWithData(bytes as CFData, options),
              let type = CGImageSourceGetType(source), allowed.contains(where: { $0.identifier == type as String }),
              let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, options) as? [CFString: Any],
              let width = metadata[kCGImagePropertyPixelWidth] as? Int,
              let height = metadata[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw ComicError.invalidPage }
        guard max(width, height) <= 65_535, width * height <= 64_000_000 else {
            throw ComicError.tooLarge
        }
        let orientation = metadata[kCGImagePropertyOrientation] as? Int ?? 1
        let rotated = (5...8).contains(orientation)
        return (source, CGSize(width: rotated ? height : width, height: rotated ? width : height))
    }

    func pageSize(at index: Int) throws -> CGSize { try source(at: index).1 }

    func image(at index: Int, maxPixelSize: Int) throws -> CGImage {
        let (source, size) = try source(at: index)
        let edge = max(size.width, size.height)
        let pixelScale = min(1, sqrt(12_000_000 / (size.width * size.height)))
        let limit = max(1, min(16_384, maxPixelSize, Int(edge * pixelScale)))
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit
        ] as CFDictionary) else { throw ComicError.invalidPage }
        return image
    }
}

struct ComicBookParser {
    func parse(url: URL, author: String, sourceName: String) throws -> Book {
        let comic = try ComicArchive(url: url)
        let image = try comic.image(at: 0, maxPixelSize: 600)
        let data = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
        else { throw ComicError.invalidPage }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw ComicError.invalidPage }
        let cover = EPUBCoverCache().directory.appending(path: UUID().uuidString + ".png")
        try (data as Data).write(to: cover, options: .atomic)
        return Book(title: url.deletingPathExtension().lastPathComponent, author: author,
                    summary: "共 \(comic.pageCount) 页 · 漫画", coverSymbol: "photo.on.rectangle.angled",
                    coverImageURL: cover, format: .cbz, sourceName: sourceName, localURL: url,
                    status: .unread, progress: .init(chapterIndex: 0, scrollOffset: 0, percentage: 0),
                    chapters: comic.chapters, addedAt: .now, updatedAt: .now)
    }
}

struct EPUBBookParser {
    func parse(url: URL, author: String, sourceName: String) throws -> Book {
        let archive = try ZIPArchive(url: url)
        let container = try archive.textFile(named: "META-INF/container.xml")
        guard let packageHref = container.firstXMLAttribute(tag: "rootfile", attribute: "full-path") else {
            throw AppServiceError.invalidResponse
        }
        let opfPath = EPUBPathResolver.resolve(packageHref, relativeTo: "")
        let opf = try archive.textFile(named: opfPath)
        let basePath = (opfPath as NSString).deletingLastPathComponent
        let title = opf.firstXMLText(tag: "dc:title")
            ?? opf.firstXMLText(tag: "title")
            ?? url.deletingPathExtension().lastPathComponent
        let creator = opf.firstXMLText(tag: "dc:creator") ?? author
        let manifest = EPUBManifest.parse(opf)
        let spineIDs = opf.xmlAttributeValues(tag: "itemref", attribute: "idref")
        let navTitles = EPUBNavigationTitles.parse(opf: opf, manifest: manifest, archive: archive, basePath: basePath)
        let coverPath = EPUBCoverDetector.coverPath(opf: opf, manifest: manifest, basePath: basePath)
        let coverImageURL = coverPath.flatMap { try? EPUBCoverCache().storeCover(from: archive, path: $0, bookURL: url) }
        let hasCover = coverImageURL != nil || coverPath != nil

        var media = EPUBMediaCache()
        let chapters = spineIDs.enumerated().compactMap { index, idref -> Chapter? in
            guard let item = manifest[idref] else { return nil }
            let path = EPUBPathResolver.resolve(item.href, relativeTo: basePath)
            guard let html = try? archive.textFile(named: path) else { return nil }
            let navTitle = navTitles[path] ?? navTitles.first { $0.key.caseInsensitiveCompare(path) == .orderedSame }?.value
            let chapterTitle = navTitle ?? html.firstHTMLTitle ?? item.title ?? "第 \(index + 1) 章"
            let text = media.replacingImages(in: html, path: path, archive: archive).readableHTMLText
            return Chapter(index: index, title: chapterTitle, url: nil, localText: text, isDownloaded: true)
        }

        guard !chapters.isEmpty else {
            throw AppServiceError.invalidResponse
        }

        return Book(
            title: title.htmlDecoded,
            author: creator.htmlDecoded,
            summary: hasCover ? "从 EPUB 文件解析导入，已检测到封面资源。" : "从 EPUB 文件解析导入。",
            coverSymbol: hasCover ? "photo.on.rectangle.angled.fill" : "text.book.closed.fill",
            coverImageURL: coverImageURL,
            format: .epub,
            sourceName: sourceName,
            localURL: url,
            status: .unread,
            progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
            chapters: chapters,
            addedAt: .now,
            updatedAt: .now
        )
    }

    func parsePlaceholder(title: String, author: String, sourceName: String, localURL: URL) -> Book {
        Book(
            title: title,
            author: author,
            summary: "EPUB 文件已保存到本地缓存，待接入 EPUB 解包与 OPF/NCX 解析。",
            coverSymbol: "text.book.closed.fill",
            format: .epub,
            sourceName: sourceName,
            localURL: localURL,
            status: .unread,
            progress: ReadingProgress(chapterIndex: 0, scrollOffset: 0, percentage: 0),
            chapters: [
                Chapter(
                    index: 0,
                    title: "EPUB 已缓存",
                    url: nil,
                    localText: """
                    这个 EPUB 文件已经保存到本地缓存。

                    下一步接入 EPUB 解包后，会读取 container.xml、OPF spine、NCX/nav 目录，并把真实章节写入书架。
                    """,
                    isDownloaded: true
                )
            ],
            addedAt: .now,
            updatedAt: .now
        )
    }
}

private struct EPUBManifestItem {
    var id: String
    var href: String
    var mediaType: String
    var title: String?
}

private enum EPUBManifest {
    static func parse(_ opf: String) -> [String: EPUBManifestItem] {
        let itemPattern = #"<item\b[^>]*>"#
        var items: [String: EPUBManifestItem] = [:]
        for rawItem in opf.matches(for: itemPattern) {
            guard let id = rawItem.xmlAttribute("id"),
                  let href = rawItem.xmlAttribute("href") else {
                continue
            }
            let mediaType = rawItem.xmlAttribute("media-type") ?? ""
            let title = rawItem.xmlAttribute("properties")
            items[id] = EPUBManifestItem(id: id, href: href, mediaType: mediaType, title: title)
        }
        return items
    }
}

private enum EPUBNavigationTitles {
    static func parse(opf: String, manifest: [String: EPUBManifestItem], archive: ZIPArchive, basePath: String) -> [String: String] {
        if let navItem = manifest.values.first(where: { $0.title?.contains("nav") == true || $0.href.lowercased().contains("nav.") }),
           let nav = try? archive.textFile(named: EPUBPathResolver.resolve(navItem.href, relativeTo: basePath)) {
            let titles = resolved(parseNavHTML(nav), item: navItem, basePath: basePath)
            if !titles.isEmpty { return titles }
        }

        if let ncxItem = manifest.values.first(where: { $0.mediaType.contains("ncx") || $0.href.lowercased().hasSuffix(".ncx") }),
           let ncx = try? archive.textFile(named: EPUBPathResolver.resolve(ncxItem.href, relativeTo: basePath)) {
            return resolved(parseNCX(ncx), item: ncxItem, basePath: basePath)
        }

        return [:]
    }

    private static func resolved(_ links: [String: String], item: EPUBManifestItem, basePath: String) -> [String: String] {
        let path = EPUBPathResolver.resolve(item.href, relativeTo: basePath)
        var result: [String: String] = [:]
        for (href, title) in links {
            result[EPUBPathResolver.resolve(href, relativeTo: (path as NSString).deletingLastPathComponent)] = title
        }
        return result
    }

    private static func parseNavHTML(_ html: String) -> [String: String] {
        let linkPattern = #"<a\b[^>]*href=["']([^"']+)["'][^>]*>([\s\S]*?)</a>"#
        guard let regex = try? NSRegularExpression(pattern: linkPattern, options: [.caseInsensitive]) else { return [:] }
        let range = NSRange(html.startIndex..., in: html)
        var titles: [String: String] = [:]
        for match in regex.matches(in: html, range: range) where match.numberOfRanges > 2 {
            guard let hrefRange = Range(match.range(at: 1), in: html),
                  let titleRange = Range(match.range(at: 2), in: html) else {
                continue
            }
            let href = String(html[hrefRange]).htmlDecoded.withoutFragment
            let title = String(html[titleRange]).strippingTags.trimmingCharacters(in: .whitespacesAndNewlines).htmlDecoded
            if !href.isEmpty && !title.isEmpty {
                titles[href] = title
            }
        }
        return titles
    }

    private static func parseNCX(_ ncx: String) -> [String: String] {
        let pointPattern = #"<navPoint\b[\s\S]*?</navPoint>"#
        var titles: [String: String] = [:]
        for point in ncx.matches(for: pointPattern) {
            guard let src = point.firstXMLAttribute(tag: "content", attribute: "src")?.withoutFragment,
                  let text = point.firstXMLText(tag: "text")?.htmlDecoded,
                  !text.isEmpty else {
                continue
            }
            titles[src] = text
        }
        return titles
    }
}

private enum EPUBCoverDetector {
    static func coverPath(opf: String, manifest: [String: EPUBManifestItem], basePath: String) -> String? {
        if let coverID = opf.matches(for: #"(?i)<meta\b[^>]*>"#)
            .first(where: { $0.xmlAttribute("name")?.lowercased() == "cover" })?.xmlAttribute("content"),
           let item = manifest[coverID],
           item.mediaType.hasPrefix("image/") {
            return EPUBPathResolver.resolve(item.href, relativeTo: basePath)
        }
        let item = manifest.values.first { item in
            item.mediaType.hasPrefix("image/")
                && (item.title?.contains("cover-image") == true || item.href.lowercased().contains("cover"))
        }
        return item.map { EPUBPathResolver.resolve($0.href, relativeTo: basePath) }
    }
}

private struct EPUBCoverCache {
    var directory: URL {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
            .appending(path: "NovelReaderApp/Covers", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func storeCover(from archive: ZIPArchive, path: String, bookURL: URL) throws -> URL {
        let data = try archive.dataFile(named: path)
        let ext = URL(fileURLWithPath: path).pathExtension.isEmpty ? "jpg" : URL(fileURLWithPath: path).pathExtension
        let safeBase = bookURL.deletingPathExtension().lastPathComponent
            .replacingOccurrences(of: #"[^A-Za-z0-9_-]+"#, with: "-", options: .regularExpression)
        let destination = directory.appending(path: "\(safeBase)-\(UUID().uuidString).\(ext)")
        try data.write(to: destination, options: [.atomic])
        return destination
    }
}

enum EPUBPathResolver {
    static func resolve(_ href: String, relativeTo basePath: String) -> String {
        let path = href.withoutFragment.removingPercentEncoding ?? href.withoutFragment
        let combined = path.hasPrefix("/") ? path : basePath + "/" + path
        var parts: [Substring] = []
        for part in combined.split(separator: "/") {
            switch part {
            case ".": continue
            case "..": if !parts.isEmpty { parts.removeLast() }
            default: parts.append(part)
            }
        }
        return parts.joined(separator: "/")
    }
}

struct EPUBMediaCache {
    static var root: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "NovelReaderApp/EPUBMedia", directoryHint: .isDirectory)
    }
    private var directoryName: String?
    private var markers: [String: String] = [:]
    private static let imageTags = try! NSRegularExpression(pattern: #"(?i)<(img|image)\b[^>]*>"#)

    mutating func replacingImages(in html: String, path: String, archive: ZIPArchive) -> String {
        let result = NSMutableString(string: html)
        for match in Self.imageTags.matches(in: html, range: NSRange(html.startIndex..., in: html)).reversed() {
            let tag = (html as NSString).substring(with: match.range)
            let src = tag.xmlAttribute("src") ?? tag.xmlAttribute("xlink:href") ?? tag.xmlAttribute("href")
            guard let src else { continue }
            let member = EPUBPathResolver.resolve(src, relativeTo: (path as NSString).deletingLastPathComponent)
            if markers[member] == nil, let bytes = try? archive.dataFile(named: member) {
                if directoryName == nil { directoryName = archive.fingerprint }
                guard let directoryName else { continue }
                let directory = Self.root.appending(path: directoryName, directoryHint: .isDirectory)
                // Hash the member path so different directories can both contain image01.jpg.
                let key = SHA256.hash(data: Data(member.utf8)).map { String(format: "%02x", $0) }.joined()
                let ext = (member as NSString).pathExtension
                let filename = key + (ext.isEmpty ? "" : "." + ext)
                let destination = directory.appending(path: filename)
                do {
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    if !FileManager.default.fileExists(atPath: destination.path) { try bytes.write(to: destination, options: .atomic) }
                    markers[member] = "\n\n[[yuanyue-img:\(directoryName)/\(filename)]]\n\n"
                } catch { continue }
            }
            if let marker = markers[member] { result.replaceCharacters(in: match.range, with: marker) }
        }
        return result as String
    }
}

struct ZIPArchive: Sendable {
    private let data: Data
    fileprivate let entries: [String: ZIPEntry]

    init(url: URL) throws {
        data = try Data(contentsOf: url, options: .mappedIfSafe)
        entries = try ZIPArchive.readEntries(from: data)
    }

    var fingerprint: String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    func textFile(named name: String) throws -> String {
        let fileData = try dataFile(named: name)
        guard let text = TextDecoder().decode(fileData) else {
            throw AppServiceError.invalidResponse
        }
        return text
    }

    func dataFile(named name: String) throws -> Data {
        let normalizedName = name.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let entry = entries[normalizedName] ?? entries.first(where: { $0.key.caseInsensitiveCompare(normalizedName) == .orderedSame })?.value else {
            throw AppServiceError.invalidResponse
        }
        return try entry.extract(from: data)
    }

    private static func readEntries(from data: Data) throws -> [String: ZIPEntry] {
        // ZIP32 puts the directory footer within the final 22 + 65,535 bytes.
        let tail = max(0, data.count - 65_557)..<data.count
        guard let eocdOffset = data.range(of: Data([0x50, 0x4b, 0x05, 0x06]), options: .backwards, in: tail)?.lowerBound,
              eocdOffset + 22 <= data.count, data.uint32LE(at: eocdOffset + 4) == 0 else {
            throw AppServiceError.invalidResponse
        }
        let centralDirectorySize = Int(data.uint32LE(at: eocdOffset + 12))
        let centralDirectoryOffset = Int(data.uint32LE(at: eocdOffset + 16))
        let centralDirectoryEnd = centralDirectoryOffset + centralDirectorySize
        guard centralDirectoryEnd <= eocdOffset, centralDirectorySize <= 32 * 1024 * 1024 else {
            throw AppServiceError.invalidResponse
        }
        var offset = centralDirectoryOffset
        var entries: [String: ZIPEntry] = [:]

        for _ in 0..<Int(data.uint16LE(at: eocdOffset + 10)) {
            guard offset + 46 <= centralDirectoryEnd, data.uint32LE(at: offset) == 0x02014b50 else {
                throw AppServiceError.invalidResponse
            }
            let method = Int(data.uint16LE(at: offset + 10))
            let compressedSize = Int(data.uint32LE(at: offset + 20))
            let uncompressedSize = Int(data.uint32LE(at: offset + 24))
            let nameLength = Int(data.uint16LE(at: offset + 28))
            let extraLength = Int(data.uint16LE(at: offset + 30))
            let commentLength = Int(data.uint16LE(at: offset + 32))
            let localHeaderOffset = Int(data.uint32LE(at: offset + 42))
            let nameStart = offset + 46
            let nameEnd = nameStart + nameLength
            guard nameLength <= 4096, nameEnd + extraLength + commentLength <= centralDirectoryEnd,
                  localHeaderOffset + 30 <= centralDirectoryOffset else { throw AppServiceError.invalidResponse }
            let bytes = data[nameStart..<nameEnd]
            let name = String(bytes: bytes, encoding: .utf8)
                ?? String(bytes: bytes, encoding: .init(rawValue: CFStringConvertEncodingToNSStringEncoding(
                    CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))))
                ?? String(decoding: bytes, as: UTF8.self)
            entries[name] = ZIPEntry(
                flags: data.uint16LE(at: offset + 8),
                checksum: data.uint32LE(at: offset + 16),
                directoryOffset: centralDirectoryOffset,
                method: method,
                compressedSize: compressedSize,
                uncompressedSize: uncompressedSize,
                localHeaderOffset: localHeaderOffset
            )
            offset = nameEnd + extraLength + commentLength
        }

        return entries
    }
}

private struct ZIPEntry: Sendable {
    var flags: UInt16
    var checksum: UInt32
    var directoryOffset: Int
    var method: Int
    var compressedSize: Int
    var uncompressedSize: Int
    var localHeaderOffset: Int

    func extract(from archive: Data) throws -> Data {
        let local = localHeaderOffset
        guard archive.uint32LE(at: local) == 0x04034b50,
              flags & 1 == 0, archive.uint16LE(at: local + 6) & 1 == 0,
              Int(archive.uint16LE(at: local + 8)) == method,
              compressedSize <= 64 * 1024 * 1024, uncompressedSize <= 64 * 1024 * 1024 else {
            throw AppServiceError.invalidResponse
        }
        let nameLength = Int(archive.uint16LE(at: local + 26))
        let extraLength = Int(archive.uint16LE(at: local + 28))
        let dataStart = local + 30 + nameLength + extraLength
        let dataEnd = dataStart + compressedSize
        guard dataEnd <= directoryOffset else {
            throw AppServiceError.invalidResponse
        }
        let compressed = Data(archive[dataStart..<dataEnd])
        let result: Data
        switch method {
        case 0:
            result = compressed
        case 8:
            result = try inflate(compressed)
        default:
            throw AppServiceError.unsupportedFileType("ZIP compression method \(method)")
        }
        guard result.count == uncompressedSize,
              result.withUnsafeBytes({ crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32(result.count)) }) == checksum
        else { throw AppServiceError.invalidResponse }
        return result
    }

    private func inflate(_ compressed: Data) throws -> Data {
        guard !compressed.isEmpty else { throw AppServiceError.invalidResponse }
        // One extra byte distinguishes a complete stream from a truncated output buffer.
        let outputCapacity = uncompressedSize + 1
        var output = Data(count: outputCapacity)
        let decodedCount = output.withUnsafeMutableBytes { outputBuffer in
            compressed.withUnsafeBytes { inputBuffer in
                compression_decode_buffer(
                    outputBuffer.bindMemory(to: UInt8.self).baseAddress!,
                    outputCapacity,
                    inputBuffer.bindMemory(to: UInt8.self).baseAddress!,
                    compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
        }
        guard decodedCount > 0 else {
            throw AppServiceError.invalidResponse
        }
        output.removeSubrange(decodedCount..<output.count)
        return output
    }
}

private extension Data {
    func uint16LE(at offset: Int) -> UInt16 {
        guard offset + 2 <= count else { return 0 }
        return self[offset..<offset + 2].enumerated().reduce(UInt16(0)) { result, pair in
            result | (UInt16(pair.element) << UInt16(pair.offset * 8))
        }
    }

    func uint32LE(at offset: Int) -> UInt32 {
        guard offset + 4 <= count else { return 0 }
        return self[offset..<offset + 4].enumerated().reduce(UInt32(0)) { result, pair in
            result | (UInt32(pair.element) << UInt32(pair.offset * 8))
        }
    }
}

private extension String {
    func firstXMLText(tag: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: tag)
        let pattern = #"<\#(escaped)\b[^>]*>([\s\S]*?)</\#(escaped)>"#
        return firstCapture(pattern: pattern)?.strippingTags.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func firstXMLAttribute(tag: String, attribute: String) -> String? {
        matches(for: #"<\#(tag)\b[^>]*>"#).first?.xmlAttribute(attribute)
    }

    func xmlAttributeValues(tag: String, attribute: String) -> [String] {
        matches(for: #"<\#(tag)\b[^>]*>"#).compactMap { $0.xmlAttribute(attribute) }
    }

    func xmlAttribute(_ name: String) -> String? {
        firstCapture(pattern: #"\s\#(name)\s*=\s*["']([^"']+)["']"#)?.htmlDecoded
    }

    var firstHTMLTitle: String? {
        firstXMLText(tag: "title")
            ?? firstXMLText(tag: "h1")
            ?? firstXMLText(tag: "h2")
    }

    var readableHTMLText: String {
        strippingTags.htmlDecoded
            .replacingOccurrences(of: #"[ \t\r\u00A0]+"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: #"(?m)^ +| +$"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var withoutFragment: String {
        components(separatedBy: "#").first ?? self
    }

    var strippingTags: String {
        replacingOccurrences(of: #"(?is)<(head|script|style)\b[^>]*>.*?</\1\s*>"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)<br\s*/?>"#, with: "\n", options: .regularExpression)
            .replacingOccurrences(of: #"(?i)</(?:p|div|h[1-6]|li|blockquote|tr)\s*>"#, with: "\n\n", options: .regularExpression)
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    }

    func firstCapture(pattern: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return nil }
        let range = NSRange(startIndex..., in: self)
        guard let match = regex.firstMatch(in: self, range: range),
              match.numberOfRanges > 1,
              let captureRange = Range(match.range(at: 1), in: self) else {
            return nil
        }
        return String(self[captureRange])
    }
}

struct ContentCleaner {
    func clean(_ text: String, replacements: [ReplacementRule]) -> String {
        replacements.filter(\.isEnabled).reduce(text) { partial, rule in
            if rule.isRegex {
                return partial.replacingOccurrences(of: rule.pattern, with: rule.replacement, options: .regularExpression)
            }
            return partial.replacingOccurrences(of: rule.pattern, with: rule.replacement)
        }
    }
}
