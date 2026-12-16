import SwiftUI
import CoreText
import UniformTypeIdentifiers

struct FontOption: Identifiable, Sendable {
    let id: String       // PostScript name
    let displayName: String
    let category: String
}

private let builtinFontOptions: [FontOption] = [
    .init(id: "__serif", displayName: "宋体感（内置）", category: "内置样式"),
    .init(id: "__sans", displayName: "黑体（内置）", category: "内置样式"),
    .init(id: "__rounded", displayName: "圆体（内置）", category: "内置样式"),
    .init(id: "__cute", displayName: "可爱风（内置）", category: "内置样式"),
    .init(id: "__mono", displayName: "等宽（内置）", category: "内置样式"),
]

private let systemFontCandidates: [(id: String, displayName: String, category: String)] = [
    ("PingFangSC-Regular", "苹方 细体", "系统中文"),
    ("PingFangSC-Medium", "苹方 中等", "系统中文"),
    ("PingFangSC-Semibold", "苹方 半粗", "系统中文"),
    ("HiraginoSansGB-W3", "冬青黑体 W3", "系统中文"),
    ("HiraginoSansGB-W6", "冬青黑体 W6", "系统中文"),
    ("STKaitiSC-Regular", "华文楷体", "系统中文"),
    ("STSongti-SC-Regular", "宋体 简体", "系统中文"),
    ("STSong", "华文宋体", "系统中文"),
    ("STFangsong", "华文仿宋", "系统中文"),
    ("Georgia", "Georgia", "英文衬线"),
    ("TimesNewRomanPSMT", "Times New Roman", "英文衬线"),
    ("HelveticaNeue", "Helvetica Neue", "英文无衬线"),
    ("Futura-Medium", "Futura", "英文无衬线"),
]

@MainActor
enum ReaderFontLibrary {
    static let song = FontOption(id: "SourceHanSerifCN-Medium", displayName: "思源宋体", category: "古风字体")

    static let classical: [FontOption] = [
        .init(id: "LXGWWenKaiLite-Regular", displayName: "霞鹜文楷", category: "古风字体"),
        .init(id: "ZhuqueFangsong-Regular", displayName: "朱雀仿宋", category: "古风字体"),
        song
    ]
    private static var didRegister = false

    static var resourceBundle: Bundle {
        #if SWIFT_PACKAGE
        Bundle.module
        #else
        Bundle.main
        #endif
    }

    static func bundledURL(_ name: String) -> URL? {
        for ext in ["ttf", "otf"] {
            if let url = resourceBundle.url(forResource: name, withExtension: ext, subdirectory: "Fonts")
                ?? resourceBundle.url(forResource: name, withExtension: ext) {
                return url
            }
        }
        return nil
    }

    static func registerAtStartup() {
        guard !didRegister else { return }
        didRegister = true
        for option in classical {
            if let url = bundledURL(option.id) { try? register(url) }
        }
        for url in importedFiles() { try? register(url) }
    }

    static func descriptors(at url: URL) -> [FontOption] {
        let descriptors = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] ?? []
        return descriptors.map {
            let font = CTFontCreateWithFontDescriptor($0, 20, nil)
            return FontOption(id: CTFontCopyPostScriptName(font) as String,
                              displayName: CTFontCopyFullName(font) as String, category: "已导入字体")
        }
    }

    static func register(_ url: URL) throws {
        var error: Unmanaged<CFError>?
        if !CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error), let error = error?.takeRetainedValue(),
           CFErrorGetCode(error) != CTFontManagerError.alreadyRegistered.rawValue {
            throw error
        }
    }

    static func fontsDirectory() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
            .appendingPathComponent("Fonts", isDirectory: true)
    }

    static func importedFiles(in directory: URL = fontsDirectory()) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        return urls.filter { ["ttf", "otf"].contains($0.pathExtension.lowercased()) }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    enum ImportError: LocalizedError {
        case invalidFont
        var errorDescription: String? { "不是有效的 TTF / OTF 字体" }
    }

    static func install(from sourceURL: URL, in directory: URL = fontsDirectory()) throws -> FontOption {
        guard ["ttf", "otf"].contains(sourceURL.pathExtension.lowercased()),
              let first = descriptors(at: sourceURL).first else { throw ImportError.invalidFont }
        for existing in importedFiles(in: directory) {
            if let option = descriptors(at: existing).first(where: { $0.id == first.id }) {
                try register(existing)
                return option
            }
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let destination = directory.appendingPathComponent("\(UUID().uuidString).\(sourceURL.pathExtension.lowercased())")
        do {
            try FileManager.default.copyItem(at: sourceURL, to: destination)
            try register(destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
        return first
    }

    static func displayName(_ postScriptName: String) -> String {
        classical.first { $0.id == postScriptName }?.displayName
            ?? CTFontCopyFullName(CTFontCreateWithName(postScriptName as CFString, 12, nil)) as String
    }
}

struct FontPickerView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var importedFonts: [FontOption] = []
    @State private var isFontImporterPresented = false
    @State private var importError: String?

    private var availableSystemFonts: [FontOption] {
        systemFontCandidates.compactMap { candidate in
            let font = CTFontCreateWithName(candidate.id as CFString, 12, nil)
            let actualName = CTFontCopyPostScriptName(font) as String
            guard actualName == candidate.id else { return nil }
            return FontOption(id: candidate.id, displayName: candidate.displayName, category: candidate.category)
        }
    }

    private var currentSelection: String {
        store.readerTheme.customFontName ?? "__\(store.readerTheme.fontDesign.rawValue)"
    }

    var body: some View {
        Form {
            Section("我的字体") {
                Button {
                    isFontImporterPresented = true
                } label: {
                    Label("导入字体", systemImage: "square.and.arrow.down")
                }
                ForEach(importedFonts) { option in fontRow(option) }
                if let error = importError {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Section("古风字体") {
                ForEach(ReaderFontLibrary.classical) { option in fontRow(option) }
            }
            Section("内置样式") {
                ForEach(builtinFontOptions) { option in
                    fontRow(option)
                }
            }

            let systemFonts = availableSystemFonts
            if !systemFonts.isEmpty {
                let categories = Dictionary(grouping: systemFonts, by: \.category)
                ForEach(Array(categories.keys.sorted()), id: \.self) { category in
                    Section(category) {
                        ForEach(categories[category] ?? []) { option in
                            fontRow(option)
                        }
                    }
                }
            }

        }
        .navigationTitle("选择字体")
        .onAppear { ReaderFontLibrary.registerAtStartup(); loadImportedFonts() }
        .fileImporter(
            isPresented: $isFontImporterPresented,
            allowedContentTypes: [
                UTType(filenameExtension: "ttf") ?? .data,
                UTType(filenameExtension: "otf") ?? .data,
            ],
            allowsMultipleSelection: false
        ) { result in
            importError = nil
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                installFont(from: url)
            case .failure(let error):
                let nsError = error as NSError
                if nsError.domain != NSCocoaErrorDomain || nsError.code != NSUserCancelledError {
                    importError = "无法打开字体文件：\(error.localizedDescription)"
                }
            }
        }
    }

    @ViewBuilder
    private func fontRow(_ option: FontOption) -> some View {
        Button {
            applyFont(option)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    if option.id.hasPrefix("__") {
                        Text(option.displayName)
                    } else {
                        Text(option.displayName).font(.subheadline.weight(.medium))
                        Text("山静日长，清风入卷。")
                            .font(.custom(option.id, size: 21))
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if currentSelection == option.id {
                    Image(systemName: "checkmark")
                        .foregroundStyle(AppTheme.ink)
                }
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func applyFont(_ option: FontOption) {
        if option.id.hasPrefix("__") {
            let designRaw = String(option.id.dropFirst(2))
            store.readerTheme.fontDesign = ReaderFontDesign(rawValue: designRaw) ?? .serif
            store.readerTheme.customFontName = nil
        } else {
            store.readerTheme.customFontName = option.id
        }
        store.saveMetadata()
    }

    private func installFont(from sourceURL: URL) {
        do {
            let option = try ReaderFontLibrary.install(from: sourceURL)
            loadImportedFonts()
            store.readerTheme.customFontName = option.id
            store.saveMetadata()
        } catch {
            importError = "导入字体失败：\(error.localizedDescription)"
        }
    }

    private func loadImportedFonts() {
        var seen = Set<String>()
        importedFonts = ReaderFontLibrary.importedFiles().flatMap { url -> [FontOption] in
            try? ReaderFontLibrary.register(url)
            return ReaderFontLibrary.descriptors(at: url).filter { seen.insert($0.id).inserted }
        }
    }
}
