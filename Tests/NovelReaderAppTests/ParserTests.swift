import CoreText
import PDFKit
import XCTest
@testable import NovelReaderApp

final class ParserTests: XCTestCase {
    func testPlainTextParserSplitsChineseChapters() {
        let text = """
        第一章 起
        正文一
        第二章 承
        正文二
        """

        let book = PlainTextBookParser().parse(title: "测试", author: "作者", text: text)

        XCTAssertEqual(book.chapters.count, 2)
        XCTAssertEqual(book.chapters[0].title, "第一章 起")
        XCTAssertTrue(book.chapters[1].localText.contains("正文二"))
    }

    func testContentCleanerSupportsPlainAndRegexRules() {
        let rules = [
            ReplacementRule(pattern: "广告", replacement: "", isRegex: false, isEnabled: true),
            ReplacementRule(pattern: #"第\d+页"#, replacement: "", isRegex: true, isEnabled: true)
        ]

        let text = ContentCleaner().clean("正文广告第12页结束", replacements: rules)

        XCTAssertEqual(text, "正文结束")
    }

    func testHTMLExtractorReadsClassTextAndHref() {
        let html = #"<div class="result"><a class="title" href="/book/1">书名</a><span class="author">作者</span></div>"#
        let extractor = SimpleHTMLExtractor()
        let node = extractor.nodes(matching: ".result", in: html).first ?? ""

        XCTAssertEqual(extractor.value(".title@text", in: node), "书名")
        XCTAssertEqual(extractor.value(".title@href", in: node), "/book/1")
        XCTAssertEqual(extractor.value(".author@text", in: node), "作者")
    }

    func testHTMLExtractorReadsLegadoChainSelector() {
        let html = #"<tr><td><a href="/book/1">书名</a><a title="作者标题">作者</a></td></tr>"#
        let extractor = SimpleHTMLExtractor()

        XCTAssertEqual(extractor.value("@a.0@text", in: html), "书名")
        XCTAssertEqual(extractor.value("@a.0@href", in: html), "/book/1")
        XCTAssertEqual(extractor.value("@a.1@title", in: html), "作者标题")
    }

    func testJSONRuleExtractorReadsBasicJSONPath() {
        let json = #"{"data":{"list":[{"title":"书名","author":"作者"},{"title":"第二本","author":"佚名"}]}}"#

        XCTAssertEqual(JSONRuleExtractor.nodes("$.data.list[*]", in: json).count, 2)
        XCTAssertEqual(JSONRuleExtractor.value("$.data.list[0].title", in: json), "书名")
    }

    func testJSONRuleExtractorReadsRecursiveBracketAndFilterRules() {
        let json = #"{"data":{"list":[{"title":"书名","author":"作者"},{"title":"第二本","author":"佚名"}]},"meta":{"title":"站点标题"}}"#

        XCTAssertEqual(JSONRuleExtractor.value("$['data']['list'][1]['title']", in: json), "第二本")
        XCTAssertEqual(JSONRuleExtractor.value("$.data.list[?(@.author=='作者')].title", in: json), "书名")
        XCTAssertEqual(JSONRuleExtractor.nodes("$..title", in: json).count, 3)
    }

    func testXPathLiteExtractorReadsTextAndAttributes() {
        let html = #"<div class="result"><a id="book-link" href="/book/1">书名</a><p class="intro main">简介</p></div>"#
        let extractor = SimpleHTMLExtractor()

        XCTAssertEqual(extractor.nodes(matching: "//*[contains(@class,'result')]", in: html).count, 1)
        XCTAssertEqual(extractor.value("//*[@id='book-link']/text()", in: html), "书名")
        XCTAssertEqual(extractor.value("//a[@id='book-link']/@href", in: html), "/book/1")
        XCTAssertEqual(extractor.value("//*[contains(@class,'intro')]/text()", in: html), "简介")
    }

    func testJSRuleEvaluatorReadsInputHTML() {
        let html = #"<div id="content">正文</div>"#
        let extractor = SimpleHTMLExtractor()

        XCTAssertEqual(extractor.value("<js>return result.replace(/<[^>]+>/g, '');</js>", in: html), "正文")
    }

    func testRuleTemplateRendersSearchVariables() {
        let expression = RuleTemplate.render("/search?q={{keyword}}&raw={{keywordRaw}}&page={{page}},{" + #""method":"POST","body":"key={{key}}"}"#, keyword: "三 体", page: 3)
        let encodedKeyword = "三 体".addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "三 体"

        XCTAssertTrue(expression.contains("q=\(encodedKeyword)"))
        XCTAssertTrue(expression.contains("raw=三 体"))
        XCTAssertTrue(expression.contains("page=3"))
        XCTAssertTrue(expression.contains("body\":\"key=\(encodedKeyword)"))
    }

    func testRuleRequestBuilderParsesPostOptions() throws {
        let expression = #"/search,{"method":"POST","body":"key={{keyword}}","headers":"{\"X-Test\":\"1\"}","charset":"gbk"}"#

        let request = try RuleRequestBuilder.request(from: expression, baseURL: URL(string: "https://example.com")!)

        XCTAssertEqual(request.url?.absoluteString, "https://example.com/search")
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(String(data: request.httpBody ?? Data(), encoding: .utf8), "key={{keyword}}")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Test"), "1")
    }

    func testRuleRequestBuilderParsesHeaderObject() throws {
        let expression = #"/search,{"headers":{"X-Test":"1","X-Page":2}}"#

        let request = try RuleRequestBuilder.request(from: expression, baseURL: URL(string: "https://example.com")!)

        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Test"), "1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-Page"), "2")
    }

    func testBookSourceEngineParsesChapterContentWithCleaner() throws {
        let source = BookSource(
            name: "测试源",
            baseURL: URL(string: "https://example.com")!,
            isEnabled: true,
            rule: SourceRule(
                searchPath: "/search?q={{keyword}}",
                resultListSelector: ".result",
                titleSelector: ".title@text",
                authorSelector: ".author@text",
                bookURLSelector: ".title@href",
                tocListSelector: ".chapter-list a",
                chapterTitleSelector: "@text",
                chapterURLSelector: "@href",
                contentSelector: "#content@html",
                replacements: [
                    ReplacementRule(pattern: "广告", replacement: "", isRegex: false, isEnabled: true)
                ]
            )
        )
        let html = #"<html><body><article id="content"><p>正文广告内容</p></article></body></html>"#

        let text = try BookSourceEngine().parseChapterContent(data: Data(html.utf8), source: source)

        XCTAssertEqual(text, "正文内容")
    }

    func testEPUBPlaceholderKeepsLocalURLAndReadableChapter() {
        let url = URL(fileURLWithPath: "/tmp/book.epub")

        let book = EPUBBookParser().parsePlaceholder(title: "书", author: "作者", sourceName: "本地", localURL: url)

        XCTAssertEqual(book.format, .epub)
        XCTAssertEqual(book.localURL, url)
        XCTAssertEqual(book.chapters.count, 1)
        XCTAssertTrue(book.chapters[0].localText.contains("container.xml"))
    }

    func testEPUBParserReadsMinimalStoredArchive() throws {
        let epubURL = try makeMinimalEPUB()

        let book = try EPUBBookParser().parse(url: epubURL, author: "未知", sourceName: "测试")

        XCTAssertEqual(book.title, "测试 EPUB")
        XCTAssertEqual(book.author, "作者")
        XCTAssertEqual(book.chapters.count, 1)
        XCTAssertEqual(book.chapters[0].title, "目录里的第一章")
        XCTAssertTrue(book.chapters[0].localText.contains("正文内容"))
        XCTAssertTrue(book.summary.contains("封面"))
        XCTAssertNotNil(book.coverImageURL)
    }

    func testWebDAVParserReadsDirectoryFileSizeAndDate() {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?>
        <D:multistatus xmlns:D="DAV:">
          <D:response>
            <D:href>/books/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/books/dir/</D:href>
            <D:propstat><D:prop><D:resourcetype><D:collection/></D:resourcetype></D:prop></D:propstat>
          </D:response>
          <D:response>
            <D:href>/books/a%20book.txt</D:href>
            <D:propstat><D:prop><D:getcontentlength>42</D:getcontentlength><D:getlastmodified>Wed, 29 Apr 2026 10:00:00 GMT</D:getlastmodified></D:prop></D:propstat>
          </D:response>
        </D:multistatus>
        """

        let items = WebDAVResponseParser(baseURL: URL(string: "https://nas.local/books/")!).parse(data: Data(xml.utf8))

        XCTAssertEqual(items.count, 2)
        XCTAssertTrue(items[0].isDirectory)
        XCTAssertEqual(items[0].name, "dir")
        XCTAssertEqual(items[1].name, "a book.txt")
        XCTAssertEqual(items[1].size, 42)
        XCTAssertNotNil(items[1].modifiedAt)
    }

    func testWebDAVRequestAddsBasicAuthAndDepthHeader() throws {
        let connection = NASConnection(
            name: "家里 NAS",
            kind: .webDAV,
            baseURL: URL(string: "https://nas.local/books/")!,
            username: "reader",
            password: "secret",
            isEnabled: true
        )

        let request = WebDAVClient.authorizedRequest(url: connection.baseURL, connection: connection, method: "PROPFIND") { request in
            request.setValue("1", forHTTPHeaderField: "Depth")
        }

        let token = Data("reader:secret".utf8).base64EncodedString()
        XCTAssertEqual(request.httpMethod, "PROPFIND")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Basic \(token)")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Depth"), "1")
    }

    func testWebDAVValidateMapsAuthFailures() throws {
        let url = URL(string: "https://nas.local/books/")!
        let unauthorized = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!
        let forbidden = HTTPURLResponse(url: url, statusCode: 403, httpVersion: nil, headerFields: nil)!

        XCTAssertThrowsError(try WebDAVClient.validate(unauthorized)) { error in
            XCTAssertEqual(error.localizedDescription, AppServiceError.unauthorized.localizedDescription)
        }
        XCTAssertThrowsError(try WebDAVClient.validate(forbidden)) { error in
            XCTAssertEqual(error.localizedDescription, AppServiceError.forbidden.localizedDescription)
        }
    }

    func testExtractorUsesFirstNonEmptyFallbackRule() throws {
        let json = #"{"title":"紅樓夢","formats":{"text/plain; charset=utf-8":"https://example.com/book.txt"}}"#
        let extractor = SimpleHTMLExtractor()

        XCTAssertEqual(extractor.value("$.missing || $.title", in: json), "紅樓夢")
        XCTAssertEqual(
            extractor.value("$.formats['text/plain'] || $.formats['text/plain; charset=utf-8']", in: json),
            "https://example.com/book.txt"
        )
    }

    func testExtractorRendersJSONTemplatesAndRegexFilters() throws {
        let json = #"{"book_id":"42","chapter_id":"9","chapter_title":"正文 第一章","result":{"content":"正文内容"}}"#
        let extractor = SimpleHTMLExtractor()

        XCTAssertEqual(extractor.value("/novels/api/book/{{$.book_id}}/chapters/{{$.chapter_id}}", in: json), "/novels/api/book/42/chapters/9")
        XCTAssertEqual(extractor.value("$.chapter_title##正文\\s*", in: json), "第一章")
        XCTAssertEqual(extractor.value("{{$.result.content}}", in: json), "正文内容")
        XCTAssertEqual(extractor.value("/static/path", in: json), "/static/path")
    }

    func testJSONRuleExtractorExpandsArrayTerminalNodes() throws {
        let json = #"{"data":[{"title":"第一本"},{"title":"第二本"}]}"#

        XCTAssertEqual(JSONRuleExtractor.nodes("$.data", in: json).count, 2)
    }

    func testLegadoStyleClassAndTagSelectors() throws {
        let html = #"<li class="item"><h3><a href="/book/1">书名</a></h3><label>作者</label></li>"#
        let extractor = SimpleHTMLExtractor()
        let node = extractor.nodes(matching: "class.item", in: html).first ?? ""

        XCTAssertEqual(extractor.value("tag.h3.0@tag.a.0@text", in: node), "书名")
        XCTAssertEqual(extractor.value("tag.h3.0@tag.a.0@href", in: node), "/book/1")
        XCTAssertEqual(extractor.value("tag.label.0@text", in: node), "作者")
    }

    func testBuiltInSourcesIncludeUsablePublicDomainPresets() throws {
        let names = BuiltInBookSources.all.map(\.name)

        XCTAssertTrue(names.contains("古登堡公版书库"))
        XCTAssertTrue(names.contains("古登堡中文公版"))
        XCTAssertTrue(names.contains("古登堡英文公版"))
        XCTAssertTrue(BuiltInBookSources.all.filter { $0.name.hasPrefix("古登堡") }.allSatisfy { $0.rule.tocListSelector == "$directText" })
        XCTAssertTrue(names.contains("酷我小说"))
    }

    func testRemoteBookSourcePacksIncludeReaderAndXIU2Sources() throws {
        let urls = RemoteBookSourcePacks.all.map(\.url.absoluteString)

        XCTAssertTrue(urls.contains("https://raw.githubusercontent.com/XIU2/Yuedu/master/shuyuan"))
        XCTAssertTrue(urls.contains("https://legado.aoaostar.com/sources/71e56d4f.json"))
    }

    func testLegadoAdapterExtractsStaticSearchURLFromJSRules() throws {
        let json = """
        [{
          "bookSourceName": "番茄小说2",
          "bookSourceUrl": "https://fqapi.example.com",
          "searchUrl": "@js:function getUrl(key) { return `https://api.example.com/detail?book_id={{key}}`; return `https://api.example.com/search/page/v/?passback={{(page-1)*50}}&query={{key}}$`; }",
          "ruleSearch": {
            "bookList": "$.data[*]",
            "name": "$.book_name",
            "author": "$.author",
            "bookUrl": "https://api.example.com/book/{{$.book_id}}"
          }
        }]
        """

        let source = try XCTUnwrap(LegadoSourceAdapter.decodeSources(from: Data(json.utf8)).first)

        XCTAssertEqual(source.rule.searchPath, "https://api.example.com/search/page/v/?passback={{(page-1)*50}}&query={{keyword}}")
        XCTAssertEqual(
            RuleTemplate.render(source.rule.searchPath, keyword: "剑来", page: 3),
            "https://api.example.com/search/page/v/?passback=100&query=%E5%89%91%E6%9D%A5"
        )
    }

    func testLegadoAdapterExtractsBaseURLRelativeSearchURLFromJSRules() throws {
        let json = """
        {
          "bookSourceName": "起点中文",
          "bookSourceUrl": "https://www.qidian.com",
          "searchUrl": "@js:url=baseUrl+\\"/so/{{key}}.html,{'method':'GET'}\\";result=url;",
          "ruleSearch": {
            "bookList": "class.res-book-item",
            "name": "class.book-info-title.0@tag.a.0@text",
            "author": "class.author@class.name.0@text",
            "bookUrl": "tag.a.0@href"
          }
        }
        """

        let source = try XCTUnwrap(LegadoSourceAdapter.decodeSources(from: Data(json.utf8)).first)

        XCTAssertEqual(source.rule.searchPath, "/so/{{keyword}}.html,{'method':'GET'}")
    }

    private func makeMinimalEPUB() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: "epub-\(UUID().uuidString)", directoryHint: .isDirectory)
        let metaInf = root.appending(path: "META-INF", directoryHint: .isDirectory)
        let ops = root.appending(path: "OPS", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: metaInf, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: ops, withIntermediateDirectories: true)
        try "application/epub+zip".write(to: root.appending(path: "mimetype"), atomically: true, encoding: .utf8)
        try """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="OPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """.write(to: metaInf.appending(path: "container.xml"), atomically: true, encoding: .utf8)
        try """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns:dc="http://purl.org/dc/elements/1.1/">
          <metadata><dc:title>测试 EPUB</dc:title><dc:creator>作者</dc:creator></metadata>
          <metadata><meta name="cover" content="cover"/></metadata>
          <manifest>
            <item id="c1" href="chapter1.xhtml" media-type="application/xhtml+xml"/>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="cover" href="cover.jpg" media-type="image/jpeg" properties="cover-image"/>
          </manifest>
          <spine><itemref idref="c1"/></spine>
        </package>
        """.write(to: ops.appending(path: "content.opf"), atomically: true, encoding: .utf8)
        try """
        <html><body><nav epub:type="toc"><ol><li><a href="chapter1.xhtml">目录里的第一章</a></li></ol></nav></body></html>
        """.write(to: ops.appending(path: "nav.xhtml"), atomically: true, encoding: .utf8)
        try Data([0xff, 0xd8, 0xff, 0xd9]).write(to: ops.appending(path: "cover.jpg"))
        try """
        <html><head><title>第一章</title></head><body><h1>第一章</h1><p>正文内容</p></body></html>
        """.write(to: ops.appending(path: "chapter1.xhtml"), atomically: true, encoding: .utf8)

        let epubURL = FileManager.default.temporaryDirectory.appending(path: "minimal-\(UUID().uuidString).epub")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        process.currentDirectoryURL = root
        process.arguments = ["-0", "-q", "-r", epubURL.path, "."]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return epubURL
    }
}

final class PDFAndEPUBUpgradeTests: XCTestCase {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func makePDF(pages: Int, withOutline: Bool) throws -> URL {
        let url = try temporaryDirectory().appending(path: "样书.pdf")
        var box = CGRect(x: 0, y: 0, width: 200, height: 320)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            context.fill(CGRect(x: 10, y: 10, width: 30, height: 30))
            context.endPDFPage()
        }
        context.closePDF()
        if withOutline {
            let doc = try XCTUnwrap(PDFDocument(url: url))
            doc.documentAttributes = [PDFDocumentAttribute.titleAttribute: "PDF 样书", PDFDocumentAttribute.authorAttribute: "原作者"]
            let root = PDFOutline(), first = PDFOutline(), nested = PDFOutline()
            first.label = "第一部"
            nested.label = "附录"
            first.destination = PDFDestination(page: try XCTUnwrap(doc.page(at: 0)), at: .zero)
            nested.destination = PDFDestination(page: try XCTUnwrap(doc.page(at: pages - 1)), at: .zero)
            root.insertChild(first, at: 0)
            first.insertChild(nested, at: 0)
            doc.outlineRoot = root
            let output = url.deletingLastPathComponent().appending(path: "outline.pdf")
            XCTAssertTrue(doc.write(to: output))
            return output
        }
        return url
    }

    @MainActor
    func testPDFMetadataNestedOutlineCoverAndOfflineProgress() throws {
        let url = try makePDF(pages: 4, withOutline: true)
        var book = try PDFBookParser().parse(url: url, author: "导入", sourceName: "NAS")
        let cover = try XCTUnwrap(book.coverImageURL)
        defer { try? FileManager.default.removeItem(at: cover) }
        XCTAssertNotNil(NSImage(contentsOf: cover))
        XCTAssertEqual(book.format, .pdf)
        XCTAssertEqual(book.title, "PDF 样书")
        XCTAssertEqual(book.author, "原作者")
        XCTAssertEqual(book.summary, "共 4 页 · PDF 原版阅读")
        XCTAssertEqual(book.chapters.map(\.remoteIndex), [0, 3])
        XCTAssertEqual(book.chapters.map(\.title), ["第一部", "附录"])
        XCTAssertEqual(PDFReaderView.chapterIndex(for: 2, chapters: book.chapters), 0)
        XCTAssertEqual(PDFReaderView.chapterIndex(for: 3, chapters: book.chapters), 1)
        book.progress = ReadingProgress(chapterIndex: 0, scrollOffset: 2, percentage: 2.0 / 3)
        XCTAssertEqual(PDFReaderView.startPage(in: book, requestedChapter: nil, pageCount: 4), 2)
        XCTAssertEqual(PDFReaderView.startPage(in: book, requestedChapter: 0, pageCount: 4), 0)
        XCTAssertEqual(PDFReaderView.startPage(in: book, requestedChapter: 1, pageCount: 4), 3)
        XCTAssertTrue(book.chapters.allSatisfy { $0.localText.isEmpty })
        XCTAssertTrue(book.isFullyAvailableOffline)
        book.localURL = nil
        XCTAssertFalse(book.isFullyAvailableOffline)
    }

    func testPDFWithoutOutlineUsesTwentyPageRanges() throws {
        let url = try makePDF(pages: 21, withOutline: false)
        let book = try PDFBookParser().parse(url: url, author: "本地文件", sourceName: "本地")
        defer { if let cover = book.coverImageURL { try? FileManager.default.removeItem(at: cover) } }
        XCTAssertEqual(book.title, "样书")
        XCTAssertEqual(book.author, "本地文件")
        XCTAssertEqual(book.chapters.map(\.remoteIndex), [0, 20])
        XCTAssertEqual(book.chapters.first?.title, "第 1–20 页")
        try Data().write(to: url)
        XCTAssertThrowsError(try PDFBookParser().parse(url: url, author: "", sourceName: ""))
    }

    func testEPUBRelativeNavCoverBreaksAndInlineImageRuns() throws {
        let root = try temporaryDirectory()
        let files = root.appending(path: "files")
        func write(_ name: String, _ data: Data) throws {
            let url = files.appending(path: name)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url)
        }
        try write("META-INF/container.xml", Data(#"<container><rootfile full-path="OPS/book.opf"/></container>"#.utf8))
        try write("OPS/book.opf", Data("""
            <package><metadata><meta name="other" content="wrong"/><meta content="front" name="cover"/></metadata>
            <manifest><item id="c" href="text/Ch%201.xhtml"/>
            <item id="nav" href="navigation/nav.xhtml" properties="nav"/>
            <item id="front" href="/OPS/img/front.png" media-type="image/png"/>
            <item id="wrong" href="img/other.png" media-type="image/png"/></manifest>
            <spine><itemref idref="c"/></spine></package>
            """.utf8))
        try write("OPS/navigation/nav.xhtml", Data(#"<a href="../text/Ch%201.xhtml#p1">插图目录</a>"#.utf8))
        try write("OPS/TEXT/Ch 1.xhtml", Data("""
            <html><head><title>隐藏标题</title><style>隐藏样式</style></head><body><p>  第一段&nbsp;  文字<br/>换行</p>
            <img src="../img/front.png"/><p>第二段</p><svg><image xlink:href="../img/front.png"/></svg>
            <script>隐藏脚本</script></body></html>
            """.utf8))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 80,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let pixels = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try write("OPS/img/front.png", pixels)
        try write("OPS/img/other.png", Data([0]))
        let url = root.appending(path: "图文.epub")
        let zip = Process()
        zip.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        zip.currentDirectoryURL = files
        zip.arguments = ["-q", "-r", url.path, "."]
        try zip.run()
        zip.waitUntilExit()
        XCTAssertEqual(zip.terminationStatus, 0)
        let book = try EPUBBookParser().parse(url: url, author: "", sourceName: "")
        let cover = try XCTUnwrap(book.coverImageURL)
        defer { try? FileManager.default.removeItem(at: cover) }
        XCTAssertEqual(try Data(contentsOf: cover), pixels)
        let chapter = try XCTUnwrap(book.chapters.first)
        XCTAssertEqual(chapter.title, "插图目录")
        XCTAssertTrue(chapter.localText.hasPrefix("第一段 文字\n换行\n\n[[yuanyue-img:"))
        XCTAssertFalse(chapter.localText.contains("隐藏"))
        let doc = ReaderTypographyEngine.shared.document(chapter: chapter, theme: .classic, maxImageWidth: 80, pageHeight: 100)
        XCTAssertFalse(doc.text.string.contains("[[yuanyue-img:"))
        XCTAssertTrue(doc.text.string.contains("\u{FFFC}\n\n第二段\n\n\u{FFFC}"))
        var images: [URL] = []
        doc.text.enumerateAttribute(.yuanYueInlineImageURL, in: NSRange(location: 0, length: doc.text.length)) { url, range, _ in
            guard let url = url as? URL else { return }
            images.append(url)
            let run = doc.text.attributes(at: range.location, effectiveRange: nil)
            XCTAssertNotNil(run[NSAttributedString.Key(kCTRunDelegateAttributeName as String)])
            XCTAssertEqual((run[.attachment] as? NSTextAttachment)?.bounds.size, CGSize(width: 35, height: 70))
        }
        XCTAssertEqual(images.count, 2)
        let file = try XCTUnwrap(images.first)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        XCTAssertEqual(images.last, file)
        XCTAssertEqual(try Data(contentsOf: file), pixels)
    }
}

extension PDFAndEPUBUpgradeTests {
    @MainActor
    func testLocalAndNASImportsKeepSameNamedPDFsIndependent() async throws {
        let local = try makePDF(pages: 2, withOutline: false)
        let remote = try makePDF(pages: 3, withOutline: false)
        let database = try temporaryDirectory().appending(path: "library.sqlite")
        let store = AppStore(loadOnLaunch: false, storageURL: database)
        store.importLocalFile(local)
        let first = try XCTUnwrap(store.books.first)
        let connection = NASConnection(name: "测试 NAS", kind: .webDAV, baseURL: remote.deletingLastPathComponent(),
                                       username: "", password: "", isEnabled: true)
        let item = NASItem(name: remote.lastPathComponent, url: remote, isDirectory: false, size: nil, modifiedAt: nil)
        await store.importNASItem(item, from: connection)
        try await store.flushSave()
        let books = try SQLiteLibraryStorage(fileURL: database).load().books
        defer {
            for book in books {
                if let url = book.localURL { try? FileManager.default.removeItem(at: url) }
                if let url = book.coverImageURL { try? FileManager.default.removeItem(at: url) }
            }
        }
        XCTAssertEqual(books.count, 2)
        let second = try XCTUnwrap(books.first)
        XCTAssertEqual(second.sourceName, connection.name)
        XCTAssertNotEqual(first.localURL, second.localURL)
        XCTAssertEqual(first.localURL.flatMap(PDFDocument.init(url:))?.pageCount, 2)
        XCTAssertEqual(second.localURL.flatMap(PDFDocument.init(url:))?.pageCount, 3)
    }
}
