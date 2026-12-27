import SwiftUI
import CoreText
import UniformTypeIdentifiers

struct SettingsView: View {
    @EnvironmentObject private var store: AppStore
    @State private var isBackupImporterPresented = false
    @State private var isBackupExporterPresented = false
    @State private var backupDocument = LibraryBackupDocument(data: Data())

    private var enabledSourceCount: Int {
        store.sources.filter(\.isEnabled).count
    }

    private var fontLabel: String {
        if let custom = store.readerTheme.customFontName, !custom.isEmpty {
            return ReaderFontLibrary.displayName(custom)
        }
        return store.readerTheme.fontDesign.title
    }

    private var statusMessage: String? {
        let text = store.activityMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text == "准备就绪" ? nil : text
    }

    var body: some View {
        NavigationStack {
            AppScreen {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        PageHeader(title: "设置", subtitle: statusMessage)
                            .padding(.top, 18)

                        serviceSummary
                        sourceSummary
                        readingStyleCard
                        syncCard
                        backupCard
                        Link(destination: URL(string: "https://github.com/hankdab/MetaRead/blob/main/PRIVACY.md")!) {
                            Label("隐私政策", systemImage: "hand.raised")
                                .foregroundStyle(AppTheme.ink)
                        }
                        .padding(.vertical, 8)
                    }
                    .frame(maxWidth: 680)
                    .padding(.horizontal, 18)
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 28)
                }
            }
            .platformInlineNavigationTitle()
            .fileImporter(isPresented: $isBackupImporterPresented, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
                guard case .success(let urls) = result, let url = urls.first else { return }
                guard url.startAccessingSecurityScopedResource() else { return }
                defer { url.stopAccessingSecurityScopedResource() }
                if let data = try? Data(contentsOf: url) {
                    store.importLibraryBackup(data)
                }
            }
            .fileExporter(isPresented: $isBackupExporterPresented, document: backupDocument, contentType: .json, defaultFilename: "MetaReadBackup") { result in
                if case .failure(let error) = result {
                    store.activityMessage = "导出失败：\(error.localizedDescription)"
                }
            }
        }
    }

    private var serviceSummary: some View {
        VStack(alignment: .leading, spacing: 9) {
            PremiumSectionLabel(title: "阅读服务")
            PremiumCard {
                VStack(spacing: 0) {
                    settingsLink("小说服务", detail: store.novelConnection?.name ?? "连接 go-novel-dl，搜索并阅读小说",
                                 icon: "text.book.closed") {
                        NovelServiceSettingsView()
                    }
                    RowDivider()
                    settingsLink("NAS 与阅读服务器", detail: connectionDetail, icon: "externaldrive") {
                        NASView()
                    }
                }
            }
        }
    }

    private var connectionDetail: String {
        let count = store.nasConnections.filter { $0.kind != .goNovel }.count
        return count == 0 ? "同步 Reader 书架，或从 WebDAV 导入" : "已添加 \(count) 个连接"
    }

    private var sourceSummary: some View {
        VStack(alignment: .leading, spacing: 9) {
            PremiumSectionLabel(title: "书源与检索")
            PremiumCard {
                VStack(spacing: 0) {
                    settingsLink("翻译与联网搜索", detail: "设置服务商、翻译语言和 API Key",
                                 icon: "character.book.closed") {
                        ReadingAssistantSettings()
                    }
                    RowDivider()
                    settingsLink("书源管理", detail: store.sources.isEmpty
                                 ? "添加推荐书源，或导入自己的书源"
                                 : "已启用 \(enabledSourceCount) 个，共 \(store.sources.count) 个",
                                 icon: "books.vertical") {
                        BookSourceManagementView()
                    }
                    RowDivider()
                    settingsLink("备用书源搜索", detail: "用已启用的书源查找书名或作者",
                                 icon: "magnifyingglass") {
                        LegacySourceSearchView()
                    }
                }
            }
        }
    }

    private func settingsLink<Destination: View>(
        _ title: String, detail: String, icon: String, @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink(destination: destination()) {
            PremiumRow {
                PremiumIcon(systemName: icon)
            } content: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).foregroundStyle(AppTheme.ink)
                    Text(detail).font(.subheadline).foregroundStyle(AppTheme.mutedInk)
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            } trailing: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(AppTheme.mutedInk)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var readingStyleCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            PremiumSectionLabel(title: "阅读")
            PremiumCard {
                VStack(spacing: 12) {
                    NavigationLink {
                        FontPickerView()
                            .environmentObject(store)
                    } label: {
                        HStack(spacing: 12) {
                            Text("字体")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(AppTheme.ink)
                                .frame(width: 44, alignment: .leading)
                            Spacer()
                            Text(fontLabel)
                                .font(.subheadline)
                                .foregroundStyle(AppTheme.mutedInk)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(AppTheme.mutedInk)
                        }
                    }
                    .buttonStyle(.plain)
                    RowDivider()
                    sliderRow(title: "字号", value: $store.readerTheme.fontSize, range: 14...30, step: 1)
                    RowDivider()
                    sliderRow(title: "行距", value: $store.readerTheme.lineSpacing, range: 2...18, step: 1)
                    RowDivider()
                    sliderRow(
                        title: "字距",
                        value: $store.readerTheme.effectiveCharacterSpacing,
                        range: 0...4,
                        step: 0.5,
                        valueText: { $0.formatted(.number.precision(.fractionLength(1))) }
                    )
                    RowDivider()
                    sliderRow(
                        title: "首行",
                        value: $store.readerTheme.effectiveFirstLineIndent,
                        range: 0...4,
                        step: 0.5,
                        valueText: { "\($0.formatted(.number.precision(.fractionLength(1))))字" }
                    )
                    RowDivider()
                    sliderRow(title: "段距", value: $store.readerTheme.paragraphSpacing, range: 4...28, step: 1)
                    RowDivider()
                    Toggle("加粗正文", isOn: $store.readerTheme.isBold)
                        .tint(AppTheme.accent)
                        .font(.subheadline.weight(.medium))
                        .onChange(of: store.readerTheme.isBold) { _, _ in store.save() }
                }
            }
        }
    }

    private var syncCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            PremiumSectionLabel(title: "iCloud 备份")
            PremiumCard {
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        Button {
                            Task { await store.pushCloudSync() }
                        } label: {
                            Label("上传", systemImage: "icloud.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            Task { await store.pullCloudSync() }
                        } label: {
                            Label("恢复", systemImage: "icloud.and.arrow.down")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accent)
                    }
                    .padding(.top, 12)
                }
            }
        }
    }

    private var backupCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            PremiumSectionLabel(title: "备份")
            PremiumCard {
                VStack(spacing: 0) {
                    #if os(macOS) && MAC_APP_STORE
                    settingsLink("从旧版 Mac 迁入图书", detail: "保留当前书架，只追加本地图书和进度", icon: "books.vertical") {
                        MacLibraryMigrationView()
                    }
                    RowDivider()
                    #endif
                    settingsActionRow(title: "导出书库备份", subtitle: "保存书架、书源和阅读状态", icon: "square.and.arrow.up") {
                        backupDocument = LibraryBackupDocument(data: store.exportLibraryBackup() ?? Data())
                        isBackupExporterPresented = true
                    }
                    RowDivider()
                    settingsActionRow(title: "恢复书库备份", subtitle: "从 JSON 备份恢复", icon: "arrow.counterclockwise") {
                        isBackupImporterPresented = true
                    }
                    RowDivider()
                    settingsActionRow(title: "保存当前配置", subtitle: "立即写入本地数据库", icon: "checkmark.seal") {
                        Task {
                            do { try await store.flushSave(); store.activityMessage = "配置已保存" }
                            catch { store.activityMessage = "保存失败：\(error.localizedDescription)" }
                        }
                    }
                }
            }
        }
    }

    private func sliderRow(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double,
        valueText: @escaping (Double) -> String = { Int($0).formatted() }
    ) -> some View {
        HStack(spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(AppTheme.ink)
                .frame(width: 44, alignment: .leading)
            Slider(value: value, in: range, step: step, onEditingChanged: { isEditing in
                if !isEditing { store.save() }
            })
            .tint(AppTheme.accent)
            Text(valueText(value.wrappedValue))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(AppTheme.mutedInk)
                .frame(width: 44, alignment: .trailing)
        }
        .padding(.vertical, 4)
    }

    private func toggleRow(title: String, icon: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            PremiumIcon(systemName: icon, tint: AppTheme.accent)
            Toggle(title, isOn: isOn)
                .tint(AppTheme.accent)
                .font(.subheadline.weight(.medium))
        }
        .padding(.vertical, 8)
    }

    private func settingsActionRow(title: String, subtitle: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            PremiumRow {
                PremiumIcon(systemName: icon, tint: AppTheme.accent)
            } content: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(AppTheme.ink)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(AppTheme.mutedInk)
                }
            } trailing: {
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(AppTheme.mutedInk)
            }
        }
        .buttonStyle(.plain)
    }
}

struct BookSourceManagementView: View {
    @EnvironmentObject private var store: AppStore
    @State private var isSourceImporterPresented = false
    @State private var sourceEditor: BookSourceEditorPresentation?
    @State private var showingDeleteAllConfirmation = false
    @State private var sourcePendingDeletion: BookSource?
    @State private var remoteSourceURL = ""
    @State private var request: RemoteImport?
    @State private var failedRequest: RemoteImport?
    @State private var remoteMessage = ""
    @State private var localMessage = ""
    @State private var fileImportFailed = false
    @State private var showPacks = false
    @FocusState private var enteringURL: Bool

    private struct RemoteImport: Equatable {
        let value: String
        var packName: String?
    }

    private var enabledCount: Int { store.sources.filter(\.isEnabled).count }
    private var canImportLink: Bool {
        request == nil && !remoteSourceURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        Form {
            addSources
                .disabled(request != nil)
            remoteSources
            if !store.sources.isEmpty {
                installedSources
                    .disabled(request != nil)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("书源管理")
        .platformInlineNavigationTitle()
        .task(id: request) {
            guard let action = request else { return }
            let success = await store.importBookSourceURL(action.value)
            guard !Task.isCancelled, request == action else { return }
            request = nil
            failedRequest = success ? nil : action
            remoteMessage = store.activityMessage
            if success && action.packName == nil { remoteSourceURL = "" }
        }
        .onDisappear { request = nil }
        .fileImporter(isPresented: $isSourceImporterPresented, allowedContentTypes: [.json, .plainText],
                      allowsMultipleSelection: false) { result in
            do {
                guard let url = try result.get().first else { return }
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                store.importBookSourceJSON(try Data(contentsOf: url))
                fileImportFailed = !store.activityMessage.hasPrefix("已导入 ") || store.activityMessage == "已导入 0 个书源"
                localMessage = fileImportFailed ? "未发现可用书源。请选择元阅或 Legado 格式的 JSON 文件。" : store.activityMessage
            } catch CocoaError.userCancelled {
                return
            } catch {
                fileImportFailed = true
                localMessage = "无法读取文件，请检查文件是否已下载并允许元阅访问。"
            }
        }
        .sheet(item: $sourceEditor) { presentation in
            switch presentation {
            case .add:
                BookSourceEditorView()
                    .environmentObject(store)
            case .edit(let source):
                BookSourceEditorView(source: source)
                    .environmentObject(store)
            }
        }
        .confirmationDialog("删除全部书源？", isPresented: $showingDeleteAllConfirmation, titleVisibility: .visible) {
            Button("删除全部书源", role: .destructive) {
                store.deleteAllBookSources()
                localMessage = ""
                remoteMessage = ""
                failedRequest = nil
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后需要重新导入，或重新添加推荐书源。")
        }
        .confirmationDialog(
            "删除书源？",
            isPresented: Binding(
                get: { sourcePendingDeletion != nil },
                set: { isPresented in
                    if !isPresented {
                        sourcePendingDeletion = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            if let source = sourcePendingDeletion {
                Button("删除 \(source.name)", role: .destructive) {
                    store.deleteBookSource(source)
                    localMessage = ""
                    remoteMessage = ""
                    failedRequest = nil
                    sourcePendingDeletion = nil
                }
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("删除后不会影响已经加入书架的书籍。")
        }
    }

    private var addSources: some View {
        Section {
            if store.sources.isEmpty {
                VStack(alignment: .leading, spacing: 5) {
                    Text("还没有书源").font(.headline)
                    Text("添加书源后，就能在备用书源搜索中查找在线书籍。本地阅读无需书源。")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
            }
            Button {
                store.installBuiltInBookSources()
                fileImportFailed = false
                localMessage = store.activityMessage
            } label: {
                Label("添加推荐书源", systemImage: "books.vertical")
            }
            Button {
                isSourceImporterPresented = true
            } label: {
                Label(fileImportFailed ? "重新选择书源文件" : "导入 JSON / Legado 文件",
                      systemImage: "square.and.arrow.down")
            }
            Button {
                sourceEditor = .add
            } label: {
                Label("手动添加书源", systemImage: "plus")
            }
            if !localMessage.isEmpty {
                Label(localMessage, systemImage: fileImportFailed ? "exclamationmark.circle" : "checkmark.circle")
                    .font(.callout)
                    .foregroundStyle(fileImportFailed ? AppTheme.destructive : AppTheme.ink)
            }
        } header: {
            Text("添加书源")
        }
    }

    private var remoteSources: some View {
        Section {
            TextField("书源链接", text: $remoteSourceURL, prompt: Text("https:// 或 legado://"))
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .submitLabel(.go)
                #endif
                .focused($enteringURL)
                .disabled(request != nil)
                .onSubmit { if canImportLink { startImport(RemoteImport(value: remoteSourceURL)) } }
                .onChange(of: remoteSourceURL) { _, newValue in
                    if failedRequest != nil || !newValue.isEmpty {
                        failedRequest = nil
                        remoteMessage = ""
                    }
                }
            if let request {
                ProgressView(request.packName.map { "正在导入 \($0)" } ?? "正在导入书源")
                Button("取消导入", role: .cancel) {
                    self.request = nil
                    remoteMessage = "已取消导入"
                }
            } else {
                if !remoteMessage.isEmpty {
                    Label(remoteMessage, systemImage: failedRequest == nil ? "checkmark.circle" : "exclamationmark.circle")
                        .font(.callout)
                        .foregroundStyle(failedRequest == nil ? AppTheme.ink : AppTheme.destructive)
                }
                if let failedRequest {
                    Button {
                        startImport(failedRequest)
                    } label: {
                        Label(failedRequest.packName.map { "重试导入 \($0)" } ?? "重试导入", systemImage: "arrow.clockwise")
                    }
                }
                if failedRequest == nil || failedRequest?.packName != nil {
                    Button {
                        startImport(RemoteImport(value: remoteSourceURL))
                    } label: {
                        Label("从链接导入", systemImage: "link.badge.plus")
                    }
                    .disabled(!canImportLink)
                }
            }
            DisclosureGroup("浏览远程书源包", isExpanded: $showPacks) {
                ForEach(RemoteBookSourcePacks.all) { pack in
                    Button {
                        startImport(RemoteImport(value: pack.url.absoluteString, packName: pack.name))
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(pack.name)
                                Text(pack.detail).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "arrow.down.circle")
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("导入 \(pack.name)，\(pack.detail)")
                }
            }
            .disabled(request != nil)
        } header: {
            Text("远程导入")
        } footer: {
            Text("请只导入可信来源的书源。导入时会更新同名书源。")
        }
    }

    private func startImport(_ action: RemoteImport) {
        guard request == nil else { return }
        enteringURL = false
        localMessage = ""
        fileImportFailed = false
        showPacks = false
        failedRequest = nil
        remoteMessage = ""
        request = action
    }

    private var installedSources: some View {
        Section {
            HStack {
                Text("已启用 \(enabledCount) 个，共 \(store.sources.count) 个")
                    .foregroundStyle(.secondary)
                Spacer()
                Menu("批量管理") {
                    Button("仅启用推荐书源") { store.enableOnlyBuiltInBookSources() }
                    Button("停用全部书源") { store.setAllSourcesEnabled(false) }
                        .disabled(enabledCount == 0)
                    Button("删除全部书源", role: .destructive) { showingDeleteAllConfirmation = true }
                }
                .frame(minHeight: 44)
            }
            ForEach($store.sources) { $source in
                HStack(spacing: 12) {
                    Toggle(isOn: $source.isEnabled) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(source.name)
                            Text(source.baseURL.host ?? "未指定站点")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .onChange(of: source.isEnabled) { _, _ in
                        store.save()
                    }

                    Menu {
                        Button {
                            sourceEditor = .edit(source)
                        } label: {
                            Label("编辑", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            sourcePendingDeletion = source
                        } label: {
                            Label("删除", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("\(source.name) 的操作")
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button(role: .destructive) {
                        sourcePendingDeletion = source
                    } label: {
                        Label("删除", systemImage: "trash")
                    }
                    Button {
                        sourceEditor = .edit(source)
                    } label: {
                        Label("编辑", systemImage: "pencil")
                    }
                    .tint(AppTheme.accent)
                }
            }
        } header: {
            Text("已安装书源")
        }
    }
}

private enum BookSourceEditorPresentation: Identifiable {
    case add
    case edit(BookSource)

    var id: String {
        switch self {
        case .add:
            "add"
        case .edit(let source):
            "edit-\(source.id.uuidString)"
        }
    }
}

struct LibraryBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

struct BookSourceEditorView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    private let editingSource: BookSource?
    @State private var name: String
    @State private var baseURL: String
    @State private var isEnabled: Bool
    @State private var searchPath: String
    @State private var resultListSelector: String
    @State private var titleSelector: String
    @State private var authorSelector: String
    @State private var bookURLSelector: String
    @State private var tocListSelector: String
    @State private var chapterTitleSelector: String
    @State private var chapterURLSelector: String
    @State private var contentSelector: String
    @State private var replacements: [ReplacementRule]
    private var siteURL: URL? {
        let value = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if let editingSource, value == editingSource.baseURL.absoluteString { return editingSource.baseURL }
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme),
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    init(source: BookSource? = nil) {
        editingSource = source
        _name = State(initialValue: source?.name ?? "")
        _baseURL = State(initialValue: source?.baseURL.absoluteString ?? "")
        _isEnabled = State(initialValue: source?.isEnabled ?? true)
        _searchPath = State(initialValue: source?.rule.searchPath ?? "/search?q={{keyword}}")
        _resultListSelector = State(initialValue: source?.rule.resultListSelector ?? ".result")
        _titleSelector = State(initialValue: source?.rule.titleSelector ?? ".title@text")
        _authorSelector = State(initialValue: source?.rule.authorSelector ?? ".author@text")
        _bookURLSelector = State(initialValue: source?.rule.bookURLSelector ?? ".title@href")
        _tocListSelector = State(initialValue: source?.rule.tocListSelector ?? ".chapter-list a")
        _chapterTitleSelector = State(initialValue: source?.rule.chapterTitleSelector ?? "@text")
        _chapterURLSelector = State(initialValue: source?.rule.chapterURLSelector ?? "@href")
        _contentSelector = State(initialValue: source?.rule.contentSelector ?? "#content@html")
        _replacements = State(initialValue: source?.rule.replacements ?? [])
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名称", text: $name)
                    TextField("站点地址", text: $baseURL, prompt: Text("https://example.com"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        #endif
                    Toggle("启用书源", isOn: $isEnabled)
                } header: {
                    Text("基本信息")
                } footer: {
                    if !baseURL.isEmpty && siteURL == nil {
                        Text("请填写以 https:// 或 http:// 开头的完整站点地址。")
                            .foregroundStyle(AppTheme.destructive)
                    } else if name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || siteURL == nil {
                        Text("填写书源名称和站点地址后即可保存。")
                    }
                }
                Section("搜索") {
                    TextField("搜索路径", text: $searchPath)
                    TextField("结果列表", text: $resultListSelector)
                    TextField("标题", text: $titleSelector)
                    TextField("作者", text: $authorSelector)
                    TextField("书籍链接", text: $bookURLSelector)
                }
                Section("目录与正文") {
                    TextField("目录列表", text: $tocListSelector)
                    TextField("章节标题", text: $chapterTitleSelector)
                    TextField("章节链接", text: $chapterURLSelector)
                    TextField("正文", text: $contentSelector)
                }
            }
            .navigationTitle(editingSource == nil ? "新增书源" : "编辑书源")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard let url = siteURL, !trimmedName.isEmpty else { return }
                        var source = BookSource(
                            name: trimmedName,
                            baseURL: url,
                            isEnabled: isEnabled,
                            rule: SourceRule(
                                searchPath: searchPath,
                                resultListSelector: resultListSelector,
                                titleSelector: titleSelector,
                                authorSelector: authorSelector,
                                bookURLSelector: bookURLSelector,
                                tocListSelector: tocListSelector,
                                chapterTitleSelector: chapterTitleSelector,
                                chapterURLSelector: chapterURLSelector,
                                contentSelector: contentSelector,
                                replacements: replacements
                            )
                        )
                        if let editingSource {
                            source.id = editingSource.id
                        }
                        store.saveBookSource(source)
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || siteURL == nil)
                }
            }
            .padding()
            #if os(macOS)
            .frame(width: 620, height: 620)
            #endif
        }
    }
}
