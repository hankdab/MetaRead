import Foundation
import Combine
import PDFKit

/// A reader instance owns one session. No text, keys or translations are written to disk.
@MainActor
final class PDFBilingualSession: ObservableObject {
    struct Options: Hashable {
        let provider: TranslationProvider
        let language: String
        let model: String
        var endpoint: String? = nil

        var recipient: String {
            AssistantPreferences.recipient(provider, endpoint: endpoint)
        }

        static var current: Self {
            let service = AssistantPreferences.provider
            return Self(provider: service, language: AssistantPreferences.targetLanguage,
                        model: AssistantPreferences.model(for: service), endpoint: AssistantPreferences.endpoint(for: service))
        }
    }

    enum Phase: Equatable {
        case scanning, scanFailed, unavailable, restricted, unsupported, tooLarge, ready, loading, translated
        case failed(TranslationError)
    }

    private struct PageKey: Equatable {
        let index: Int
        let options: Options
    }

    private struct Entry {
        let key: PageKey
        let original: [String]
        let translated: [String]
    }

    typealias Translator = @MainActor ([String], Options, String) async throws -> [String]
    @Published private(set) var phase: Phase = .unavailable
    private(set) var index = -1
    private(set) var options = Options.current
    private(set) var lines: [String] = []
    private(set) var translations: [String] = []
    private(set) var page: PDFPage?
    private(set) var regions: [PDFTextRegion] = []
    private(set) var overlay: PDFTranslationOverlay?
    private(set) var requests = 0

    private(set) var formulas: [PDFFormulaRegion] = []
    private(set) var scanned = false
    private var recent: [Entry] = []
    private var scans: [(id: ObjectIdentifier, index: Int, crop: CGRect, rows: PDFPageRegions)] = []
    typealias Scanner = @MainActor (PDFPage) async throws -> [PDFTextRegion]
    private let scanner: Scanner
    private var generation = UUID()
    private var operation: Task<Void, Never>?
    private let readKey: ((TranslationProvider) throws -> String)?
    private let translate: Translator

    init(readKey: ((TranslationProvider) throws -> String)? = nil,
         scanner: @escaping Scanner = { try await PDFScanRecognizer.recognize($0) },
         translate: @escaping Translator = { lines, options, key in
             try await TranslationClient(localBaseURL: options.endpoint).translatePDFLines(lines, targetLanguage: options.language,
                 provider: options.provider, model: options.model, apiKey: key)
         }) {
        self.readKey = readKey
        self.scanner = scanner
        self.translate = translate
    }

    func prepare(_ page: PDFPage, index: Int, options: Options = .current) {
        prepare(lines: [], index: index, options: options)
        self.page = page
        guard let document = page.document, document.allowsCopying, !document.isLocked else {
            phase = .restricted
            return
        }
        guard page.rotation == 0, page.pageRef?.rotationAngle == 0 else { phase = .unsupported; return }
        guard page.numberOfCharacters <= 16_000 else { phase = .tooLarge; return }
        let isScan = page.numberOfCharacters == 0 || page.string?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true
        guard isScan else {
            apply(PDFBilingualText.analyze(page), to: page, scanned: PDFScanRecognizer.imageBacked(page))
            return
        }
        scanned = true
        let crop = page.bounds(for: .cropBox)
        let id = ObjectIdentifier(page)
        if let hit = scans.last(where: { $0.id == id && $0.index == index && $0.crop == crop }) {
            apply(hit.rows, to: page, scanned: true)
            return
        }
        phase = .scanning
        let token = generation
        operation = Task { [weak self, scanner] in
            do {
                try Task.checkCancellation()
                let recognized = try await scanner(page)
                guard let self, generation == token, !Task.isCancelled else { return }
                guard page.document === document, !document.isLocked, document.allowsCopying,
                      page.bounds(for: .cropBox) == crop, page.rotation == 0 else {
                    phase = .restricted
                    operation = nil
                    return
                }
                let rows = PDFFormulaDetection.classify(recognized)
                if !rows.prose.isEmpty || !rows.formulas.isEmpty {
                    scans.append((id, index, crop, rows))
                    if scans.count > 6 { scans.removeFirst() }
                }
                operation = nil
                apply(rows, to: page, scanned: true)
            } catch {
                guard let self, generation == token, !Task.isCancelled else { return }
                if case PDFScanRecognizer.Failure.tooLarge = error { phase = .tooLarge }
                else { phase = .scanFailed }
                operation = nil
            }
        }
    }

    func retryScan() {
        guard let page, scanned, phase == .scanFailed || phase == .unavailable else { return }
        prepare(page, index: index, options: options)
    }

    private func apply(_ result: PDFPageRegions, to source: PDFPage, scanned: Bool) {
        prepare(lines: result.prose.map(\.text), index: index, options: options)
        page = source
        self.scanned = scanned
        formulas = result.formulas
        if !lines.isEmpty { regions = result.prose }
        if phase == .translated { drawTranslation() }
    }

    private func drawTranslation() {
        guard let page else { return }
        overlay = PDFTranslationOverlay(page: page, regions: regions, translations: translations,
                                        scanned: scanned, protected: formulas.map(\.bounds))
    }

    func prepare(lines: [String], index: Int, options: Options, allowed: Bool = true) {
        cancel()
        self.index = index
        self.options = options
        self.lines = []
        page = nil
        regions = []
        formulas = []
        scanned = false
        overlay = nil
        translations = []
        requests = 0
        guard allowed else { phase = .restricted; return }
        guard !lines.isEmpty else { phase = .unavailable; return }
        do { requests = try TranslationClient.pdfRequestCount(for: lines) }
        catch { phase = .tooLarge; return }
        self.lines = lines
        let key = PageKey(index: index, options: options)
        if let hit = recent.firstIndex(where: { $0.key == key && $0.original == lines }) {
            let entry = recent.remove(at: hit)
            recent.append(entry)
            translations = entry.translated
            phase = .translated
        } else {
            phase = .ready
        }
    }

    // Only the explicit, per-page send button calls this. Neither navigation nor
    // an earlier selection-sharing decision authorizes a page request.
    func start() {
        switch phase {
        case .ready, .failed: break
        default: return
        }
        let token = UUID()
        generation = token
        phase = .loading
        let key = PageKey(index: index, options: options)
        operation = Task { [weak self, readKey, translate, lines] in
            do {
                try Task.checkCancellation()
                let provider = key.options.provider
                if let page = self?.page, page.document?.allowsCopying != true || page.document?.isLocked == true {
                    self?.phase = .restricted
                    return
                }
                if readKey == nil && key.options != .current { throw TranslationError.settingsChanged }
                if provider.isLocal && key.options.model.isEmpty { throw TranslationError.missingLocalModel }
                let secret = try readKey?(provider) ?? TranslationKeys.read(provider, endpoint: key.options.endpoint)
                guard provider.isLocal || !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw TranslationError.missingKey
                }
                try Task.checkCancellation()
                let result = try await translate(lines, key.options, secret)
                try Task.checkCancellation()
                guard let self, generation == token else { return }
                guard result.count == lines.count else { throw TranslationError.pdfAlignment }
                translations = result
                drawTranslation()
                recent.append(Entry(key: key, original: lines, translated: result))
                if recent.count > 6 { recent.removeFirst() }
                phase = .translated
                operation = nil
            } catch {
                guard let self, generation == token, !Task.isCancelled else { return }
                phase = .failed(error as? TranslationError ?? .transport)
                operation = nil
            }
        }
    }

    func cancel() {
        generation = UUID()
        operation?.cancel()
        operation = nil
        if phase == .loading { phase = .ready }
        if phase == .scanning { phase = .unavailable }
    }

    func reset() {
        cancel()
        recent = []
        scans = []
        page = nil
        regions = []
        formulas = []
        scanned = false
        overlay = nil
        lines = []
        translations = []
        index = -1
        requests = 0
        phase = .unavailable
    }

    deinit { operation?.cancel() }
}
