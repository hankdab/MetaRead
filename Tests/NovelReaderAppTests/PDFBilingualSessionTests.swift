import XCTest
@testable import NovelReaderApp

@MainActor
final class PDFBilingualSessionTests: XCTestCase {
    private typealias Options = PDFBilingualSession.Options
    private let options = Options(provider: .deepSeek, language: "简体中文", model: "fixture-model")

    private func eventually(file: StaticString = #filePath, line: UInt = #line, _ predicate: () -> Bool) async {
        let deadline = ContinuousClock.now + .seconds(2)
        while !predicate() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Session did not reach expected state", file: file, line: line)
                return
            }
            await Task.yield()
        }
    }

    func testExplicitSendOnlyAndCacheRequiresSamePageTextAndOptions() async {
        var reads: [TranslationProvider] = []
        var calls = 0
        let lines = ["A quiet morning", "in the hills."]
        let expected = options
        let session = PDFBilingualSession(readKey: { provider in
            reads.append(provider)
            return "fixture-key"
        }, translate: { input, settings, key in
            calls += 1
            XCTAssertEqual(input, lines)
            XCTAssertEqual(settings, expected)
            XCTAssertEqual(key, "fixture-key")
            return ["清晨宁静", "群山环抱。"]
        })
        session.prepare(lines: lines, index: 2, options: options)
        await Task.yield()
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(session.requests, 1)
        XCTAssertTrue(reads.isEmpty)
        XCTAssertEqual(calls, 0)

        session.start()
        XCTAssertEqual(session.phase, .loading)
        session.start()
        await eventually { session.phase == .translated }
        session.start()
        session.prepare(lines: lines, index: 3, options: options)
        XCTAssertEqual(session.phase, .ready)
        session.prepare(lines: ["Different text"], index: 2, options: options)
        XCTAssertEqual(session.phase, .ready)
        for changed in [
            Options(provider: .openAI, language: options.language, model: options.model),
            Options(provider: options.provider, language: "日语", model: options.model),
            Options(provider: options.provider, language: options.language, model: "another-model")
        ] {
            session.prepare(lines: lines, index: 2, options: changed)
            XCTAssertEqual(session.phase, .ready)
            XCTAssertTrue(session.translations.isEmpty)
        }
        session.prepare(lines: lines, index: 2, options: options)
        XCTAssertEqual(session.phase, .translated)
        XCTAssertEqual(session.translations, ["清晨宁静", "群山环抱。"])
        session.start()
        await Task.yield()
        XCTAssertEqual(reads, [.deepSeek])
        XCTAssertEqual(calls, 1)
    }

    func testPageTurnCancelsOldRequestAndLateResultCannotOverwriteOrCache() async {
        var pending: CheckedContinuation<Void, Never>?
        var oldReturned = false
        let session = PDFBilingualSession(readKey: { _ in "fixture-key" }, translate: { lines, _, _ in
            if lines == ["First"] {
                // A provider may still complete after cancellation. Resume it only after page two wins.
                await withCheckedContinuation { pending = $0 }
                XCTAssertTrue(Task.isCancelled)
                oldReturned = true
                return ["第一页"]
            }
            return ["第二页"]
        })
        session.prepare(lines: ["First"], index: 0, options: options)
        session.start()
        await eventually { pending != nil }
        session.prepare(lines: ["Second"], index: 1, options: options)
        XCTAssertEqual(session.phase, .ready)
        session.start()
        await eventually { session.phase == .translated }
        pending?.resume()
        await eventually { oldReturned }
        XCTAssertEqual(session.index, 1)
        XCTAssertEqual(session.lines, ["Second"])
        XCTAssertEqual(session.translations, ["第二页"])
        XCTAssertEqual(session.phase, .translated)
        session.prepare(lines: ["First"], index: 0, options: options)
        XCTAssertEqual(session.phase, .ready)
        XCTAssertTrue(session.translations.isEmpty)
    }

    func testMissingKeyFailureAndMisalignmentRequireExplicitRetries() async {
        var reads = 0
        var calls = 0
        let session = PDFBilingualSession(readKey: { _ in
            reads += 1
            return reads == 1 ? "  " : "fixture-key"
        }, translate: { _, _, _ in
            calls += 1
            if calls == 1 { throw TranslationError.timedOut }
            if calls == 2 { return ["缺行"] }
            return ["甲", "乙"]
        })
        session.prepare(lines: ["A", "B"], index: 0, options: options)
        for (count, error) in [TranslationError.missingKey, .timedOut, .pdfAlignment].enumerated() {
            session.start()
            await eventually { session.phase == .failed(error) }
            XCTAssertEqual(calls, count)
            XCTAssertTrue(session.translations.isEmpty)
        }
        session.start()
        await eventually { session.phase == .translated }
        XCTAssertEqual(session.translations, ["甲", "乙"])
        XCTAssertEqual(reads, 4)
        XCTAssertEqual(calls, 3)
    }

    func testUnavailableRestrictedAndOversizePagesCannotSend() async {
        let session = PDFBilingualSession(readKey: { _ in
            XCTFail("Unexpected credential access")
            return "fixture-key"
        }, translate: { _, _, _ in
            XCTFail("Unexpected translation")
            return []
        })
        session.prepare(lines: Array(repeating: "A", count: 65), index: 1, options: options)
        XCTAssertEqual(session.requests, 2)
        let cases: [([String], Bool, PDFBilingualSession.Phase)] = [
            ([], true, .unavailable), (["Restricted"], false, .restricted),
            (Array(repeating: "A", count: 257), true, .tooLarge)
        ]
        for (lines, allowed, phase) in cases {
            session.prepare(lines: lines, index: 0, options: options, allowed: allowed)
            session.start()
            await Task.yield()
            XCTAssertEqual(session.phase, phase)
            XCTAssertEqual(session.requests, 0)
            XCTAssertTrue(session.lines.isEmpty)
            XCTAssertTrue(session.translations.isEmpty)
        }
    }

    func testRecentPagesEvictLeastRecentlyUsedAndResetClearsCachedData() async {
        let session = PDFBilingualSession(readKey: { _ in "fixture-key" }, translate: { _, _, _ in ["译文"] })
        for index in 0...6 {
            if index == 6 {
                session.prepare(lines: ["Line"], index: 0, options: options)
                XCTAssertEqual(session.phase, .translated)
            }
            session.prepare(lines: ["Line"], index: index, options: options)
            session.start()
            await eventually { session.phase == .translated }
        }
        session.prepare(lines: ["Line"], index: 1, options: options)
        XCTAssertEqual(session.phase, .ready)
        session.prepare(lines: ["Line"], index: 0, options: options)
        XCTAssertEqual(session.phase, .translated)
        session.reset()
        XCTAssertEqual(session.index, -1)
        XCTAssertEqual(session.requests, 0)
        XCTAssertEqual(session.phase, .unavailable)
        XCTAssertTrue(session.lines.isEmpty)
        XCTAssertTrue(session.translations.isEmpty)
        session.prepare(lines: ["Line"], index: 0, options: options)
        XCTAssertEqual(session.phase, .ready)
    }

    func testImmediateCancelAndResetPreventPendingWork() async {
        let session = PDFBilingualSession(readKey: { _ in
            XCTFail("Cancelled before key lookup")
            return "fixture-key"
        }, translate: { _, _, _ in
            XCTFail("Cancelled before sending")
            return []
        })
        session.prepare(lines: ["Page"], index: 0, options: options)
        session.start()
        session.cancel()
        XCTAssertEqual(session.phase, .ready)
        XCTAssertEqual(session.lines, ["Page"])
        session.start()
        session.reset()
        await Task.yield()
        XCTAssertEqual(session.phase, .unavailable)
        XCTAssertTrue(session.lines.isEmpty)
        XCTAssertTrue(session.translations.isEmpty)
    }
}
