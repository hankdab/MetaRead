import SwiftUI

enum CatalogSearchState: Equatable {
    case disconnected, connecting, ready, searching, stopped, empty, results
    case failed(String)

    @MainActor
    init(store: AppStore, refreshing: Bool, stopped: Bool) {
        if store.novelConnection == nil { self = .disconnected }
        else if refreshing { self = .connecting }
        else if store.isNovelSearching { self = .searching }
        else if let error = store.novelSearchError { self = .failed(error) }
        else if !store.novelResults.isEmpty { self = .results }
        else if stopped { self = .stopped }
        else if store.hasNovelSearched { self = .empty }
        else { self = .ready }
    }
}

struct DiscoverView: View {
    @EnvironmentObject private var store: AppStore
    @State private var keyword = ""
    @FocusState private var keywordFocused: Bool
    @State private var readerBook: Book?
    @State private var downloadBook: Book?
    @State private var operationError: String?
    @State private var showSettings = false
    @State private var showAdd = false
    @State private var showSources = false
    @State private var showSourceManager = false
    @State private var refreshID: UUID?
    private var refreshing: Bool { refreshID != nil }
    @State private var stopped = false

    private var state: CatalogSearchState {
        CatalogSearchState(store: store, refreshing: refreshing, stopped: stopped)
    }

    private var hasSources: Bool {
        store.sources.contains(where: \.isEnabled)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if store.novelConnection != nil {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass").foregroundStyle(AppTheme.mutedInk)
                        TextField("书名、作者或链接", text: $keyword)
                            .textFieldStyle(.plain).submitLabel(.search)
                            .autocorrectionDisabled().focused($keywordFocused)
                            #if os(iOS)
                            .textInputAutocapitalization(.never)
                            #endif
                            .onSubmit(search)
                        Button {
                            if store.isNovelSearching {
                                store.cancelNovelSearch()
                                stopped = true
                            } else { search() }
                        } label: {
                            Image(systemName: store.isNovelSearching ? "stop.circle" : "arrow.right.circle.fill")
                                .font(.title2).frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(store.isNovelSearching ? "停止搜索" : "搜索")
                        .help(store.isNovelSearching ? "停止搜索" : "搜索")
                        .disabled(refreshing || (!store.isNovelSearching && keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty))
                    }
                    .padding(.leading, 14)
                    .background(AppTheme.surface, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 24)
                    .padding(.top, 12)

                    HStack {
                        if !store.novelResults.isEmpty {
                            Text("\(store.novelResults.count) 条结果").font(.caption)
                        } else if let connection = store.novelConnection {
                            Text(connection.name).font(.caption).lineLimit(1)
                        }
                        Spacer()
                        Menu {
                            Button("全部来源") { changeSite("") }
                            ForEach(store.novelSites) { site in
                                Button { changeSite(site.key) } label: {
                                    if store.novelSelectedSite == site.key { Label(site.displayName, systemImage: "checkmark") }
                                    else { Text("\(site.displayName) · \(site.key)") }
                                }
                            }
                        } label: {
                            Label(store.novelSites.first(where: { $0.key == store.novelSelectedSite })?.displayName ?? "全部来源", systemImage: "line.3.horizontal.decrease")
                                .font(.subheadline)
                        }
                        .frame(minHeight: 44)
                        .disabled(store.isNovelSearching || refreshing || store.novelSites.isEmpty)
                    }
                    .foregroundStyle(AppTheme.mutedInk)
                    .padding(.horizontal, 24)
                    if store.isNovelSearching {
                        ProgressView().progressViewStyle(.linear).tint(AppTheme.ink)
                            .padding(.horizontal, 24).accessibilityLabel("正在搜索")
                    }
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        searchFeedback
                        if store.novelConnection != nil {
                            if store.hasNovelSearched && !store.novelSearchWarnings.isEmpty {
                                DisclosureGroup("部分来源未返回结果") {
                                    ForEach(store.novelSearchWarnings, id: \.self) { Text($0).font(.caption).padding(.vertical, 4) }
                                }
                                .font(.caption).foregroundStyle(AppTheme.mutedInk).padding(.vertical, 12)
                            }
                            ForEach(store.novelResults) { group in
                                NovelSearchRow(group: group, read: { open($0, action: .read) }, add: { open($0, action: .add) }, download: { open($0, action: .download) })
                                Divider()
                            }
                            if store.novelHasNextPage && store.novelSearchError == nil {
                                Button { store.startNovelSearch(keyword: store.novelSearchKeyword, nextPage: true) } label: {
                                    Label("加载更多", systemImage: "arrow.down")
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                }
                                .disabled(store.isNovelSearching).padding(.vertical)
                            }
                        }
                    }
                    .padding(.horizontal, 24).padding(.bottom, 24)
                }
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                #endif
                .simultaneousGesture(DragGesture(minimumDistance: 18).onChanged { _ in keywordFocused = false })
            }
            .background(AppTheme.background)
            .navigationTitle("搜索")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { showSettings = true } label: { Image(systemName: "server.rack") }
                        .accessibilityLabel("阅读服务").help("阅读服务")
                }
                #if os(iOS)
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { keywordFocused = false }
                }
                #endif
            }
            .onChange(of: store.novelConnection) { _, _ in
                stopped = false
                refreshID = nil
            }
            .task(id: store.novelConnection) {
                if store.novelConnection != nil && store.novelSites.isEmpty && !store.hasNovelSearched {
                    await refreshSites()
                }
            }
            .sheet(isPresented: $showAdd) { NovelConnectionEditor() }
            .sheet(isPresented: $showSources) {
                LegacySourceSearchView(initialKeyword: keyword, presentedAsSheet: true)
                    #if os(macOS)
                    .frame(minWidth: 480, minHeight: 540)
                    #endif
            }
            .sheet(isPresented: $showSourceManager) {
                NavigationStack {
                    BookSourceManagementView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") { showSourceManager = false }
                            }
                        }
                }
                #if os(macOS)
                .frame(minWidth: 480, minHeight: 540)
                #endif
            }
            .sheet(isPresented: $showSettings) { NavigationStack { NovelServiceSettingsView() } }
            .sheet(item: $downloadBook) { NovelDownloadSheet(book: $0) }
            #if os(macOS)
            .sheet(item: $readerBook) { ReaderView(book: $0).frame(minWidth: 680, minHeight: 650) }
            #else
            .fullScreenCover(item: $readerBook) { ReaderView(book: $0) }
            #endif
            .alert("操作未完成", isPresented: Binding(get: { operationError != nil }, set: { if !$0 { operationError = nil } })) {
                Button("好") { operationError = nil }
            } message: { Text(operationError ?? "") }
        }
    }

    @ViewBuilder private var searchFeedback: some View {
        switch state {
        case .disconnected:
            ContentUnavailableView {
                Label("尚未连接搜索服务", systemImage: "books.vertical")
            } description: {
                Text(hasSources ? "可直接使用已启用的书源，也可以添加 go-novel-dl 服务。" : "添加 go-novel-dl 服务，或导入自己的书源后搜索。")
            } actions: {
                Button { showAdd = true } label: { Label("添加服务", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
                    .tint(AppTheme.accent)
                sourceButton
            }
            .frame(minHeight: 320)
        case .connecting:
            ProgressView("正在读取来源…")
                .frame(maxWidth: .infinity, minHeight: 180)
        case .failed(let error):
            VStack(alignment: .leading, spacing: 12) {
                Label(store.hasNovelSearched ? "搜索未完成" : "无法连接搜索服务", systemImage: "exclamationmark.circle")
                    .font(.headline)
                Text(error)
                    .font(.callout).foregroundStyle(AppTheme.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("重试", action: retry)
                        .buttonStyle(.borderedProminent)
                        .tint(AppTheme.accent)
                    Button("检查服务") { showSettings = true }
                        .buttonStyle(.bordered)
                }
                sourceButton
            }
            .padding(.vertical, 20)
        case .stopped:
            ContentUnavailableView {
                Label("搜索已停止", systemImage: "stop.circle")
            } actions: {
                Button("重新搜索", action: retry)
            }
            .frame(minHeight: 220)
        case .empty:
            ContentUnavailableView {
                Label("没有找到匹配的书", systemImage: "text.magnifyingglass")
            } description: {
                Text("可缩短书名，或改用作者姓名搜索。")
            } actions: {
                if !store.novelSelectedSite.isEmpty {
                    Button("搜索全部来源") { changeSite("") }
                } else {
                    Button("修改关键词") { keywordFocused = true }
                }
                sourceButton
            }
            .frame(minHeight: 280)
        case .ready:
            ContentUnavailableView {
                Label("查找一本书", systemImage: "book.closed")
            } description: {
                Text("输入书名、作者或作品链接。")
            } actions: {
                if hasSources { sourceButton }
            }
            .frame(minHeight: 250)
        case .searching, .results:
            EmptyView()
        }
    }

    private var sourceButton: some View {
        Button {
            keywordFocused = false
            if hasSources { showSources = true } else { showSourceManager = true }
        } label: {
            Label(hasSources ? "用已启用的书源搜索" : "管理备用书源", systemImage: "books.vertical")
                .frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(AppTheme.accent)
    }

    private func refreshSites() async {
        let request = UUID()
        refreshID = request
        await store.refreshNovelSites()
        if refreshID == request { refreshID = nil }
    }

    private func retry() {
        guard !refreshing else { return }
        if store.hasNovelSearched {
            stopped = false
            keyword = store.novelSearchKeyword
            store.startNovelSearch(keyword: keyword, nextPage: store.novelHasNextPage)
        } else {
            Task { await refreshSites() }
        }
    }

    private func search() {
        guard !refreshing else { return }
        stopped = false
        keywordFocused = false
        store.startNovelSearch(keyword: keyword)
    }
    private func changeSite(_ key: String) {
        store.novelSelectedSite = key
        if store.hasNovelSearched {
            if keyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { keyword = store.novelSearchKeyword }
            search()
        }
    }
    private enum Action { case read, add, download }
    private func open(_ variant: NovelVariant, action: Action) {
        Task {
            do {
                let book = try await store.novelBook(for: variant)
                switch action {
                case .read: readerBook = book
                case .download: downloadBook = book
                case .add: store.activityMessage = "已加入书架：\(book.title)"
                }
            } catch { operationError = error.localizedDescription }
        }
    }
}

private struct NovelSearchRow: View {
    @EnvironmentObject private var store: AppStore
    var group: NovelSearchGroup
    var read: (NovelVariant) -> Void
    var add: (NovelVariant) -> Void
    var download: (NovelVariant) -> Void
    @State private var selectedID: String?
    private var variant: NovelVariant { group.sources.first { $0.id == selectedID } ?? group.primary }
    private var busy: Bool { store.novelOpeningIDs.contains(variant.id) }
    private var onShelf: Bool {
        guard let connection = store.novelConnection,
              let url = try? GoNovelClient.normalizedURL(connection.baseURL) else { return false }
        return store.books.contains {
            $0.novelIdentity?.connectionID == connection.id && $0.novelIdentity?.serverURL == url &&
            $0.novelIdentity?.site == variant.site && $0.novelIdentity?.bookID == variant.bookId
        }
    }
    private var downloadable: Bool { store.novelSites.first(where: { $0.key == variant.site })?.capabilities.download ?? false }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            AsyncImage(url: store.novelConnection.flatMap { AppStore.coverURL(variant.coverUrl ?? group.coverUrl, base: $0.baseURL) }) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Rectangle().fill(AppTheme.surface).overlay { Image(systemName: "book.closed").foregroundStyle(AppTheme.mutedInk) }
            }
            .frame(width: 76, height: 114).clipped().clipShape(RoundedRectangle(cornerRadius: 4))
            VStack(alignment: .leading, spacing: 8) {
                Text(group.title).font(.headline).foregroundStyle(AppTheme.ink).lineLimit(2)
                Text(group.author.isEmpty ? "作者未知" : group.author).font(.caption).foregroundStyle(AppTheme.mutedInk)
                Menu {
                    ForEach(group.sources) { item in
                        Button { selectedID = item.id } label: {
                            Text(store.novelSites.first(where: { $0.key == item.site })?.displayName ?? item.site)
                        }
                    }
                } label: {
                    Label(store.novelSites.first(where: { $0.key == variant.site })?.displayName ?? variant.site, systemImage: "chevron.down")
                        .font(.caption)
                }
                if let summary = variant.description ?? group.description, !summary.isEmpty {
                    Text(summary).font(.caption).foregroundStyle(AppTheme.mutedInk).lineLimit(2)
                }
                HStack(spacing: 8) {
                    if busy {
                        ProgressView().controlSize(.small).frame(height: 44)
                    } else if downloadable {
                        Button { read(variant) } label: { Label("阅读", systemImage: "book") }
                            .buttonStyle(.borderedProminent)
                        Button { add(variant) } label: { Image(systemName: onShelf ? "checkmark" : "plus").frame(width: 44, height: 44) }
                            .disabled(onShelf).accessibilityLabel(onShelf ? "已在书架" : "加入书架").help("加入书架")
                        Button { download(variant) } label: { Image(systemName: "arrow.down.to.line").frame(width: 44, height: 44) }
                            .accessibilityLabel("下载").help("下载")
                    } else if let raw = variant.url, let url = URL(string: raw), ["http", "https"].contains(url.scheme ?? "") {
                        Link(destination: url) { Label("打开原站", systemImage: "arrow.up.right.square") }
                    }
                }
                .font(.subheadline).buttonStyle(.plain)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 20)
    }
}

struct NovelDownloadSheet: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    var book: Book
    @State private var target = NovelDownloadTarget.device
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(book.title).font(.headline)
                    LabeledContent("本机章节", value: "\(book.chapters.filter(\.isDownloaded).count) / \(book.chapters.count)")
                }
                Section("下载目标") {
                    Picker("保存到", selection: $target) {
                        ForEach(NovelDownloadTarget.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                }
                Section {
                    Button {
                        store.queueNovelDownload(book: book, target: target)
                        dismiss()
                    } label: { Label("开始下载", systemImage: "arrow.down.to.line") }
                        .buttonStyle(.borderedProminent)
                }
            }
            .navigationTitle("下载")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } } }
            #if os(macOS)
            .frame(width: 440, height: 430)
            #endif
        }
    }
}

struct NovelServiceSettingsView: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var showAdd = false
    @State private var edit: NASConnection?
    @State private var delete: NASConnection?
    var body: some View {
        List {
            Section("go-novel-dl") {
                ForEach(store.nasConnections.filter { $0.kind == .goNovel }) { connection in
                    HStack(spacing: 12) {
                        Button { store.selectNovelConnection(connection.id) } label: {
                            Image(systemName: store.novelConnection?.id == connection.id ? "checkmark.circle.fill" : "circle")
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain).accessibilityLabel("设为当前服务")
                        VStack(alignment: .leading, spacing: 5) {
                            Text(connection.name).font(.headline)
                            Text(connection.baseURL.absoluteString).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                        }
                        Spacer()
                        Button { edit = connection } label: { Image(systemName: "pencil").frame(width: 44, height: 44) }
                            .buttonStyle(.plain).accessibilityLabel("编辑服务").help("编辑服务")
                        Button(role: .destructive) { delete = connection } label: { Image(systemName: "trash").frame(width: 44, height: 44) }
                            .buttonStyle(.plain).accessibilityLabel("删除服务").help("删除服务")
                    }
                }
                Button { showAdd = true } label: { Label("添加服务", systemImage: "plus") }
            }
        }
        .navigationTitle("阅读服务")
        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } } }
        .sheet(isPresented: $showAdd) { NovelConnectionEditor() }
        .sheet(item: $edit) { NovelConnectionEditor(connection: $0) }
        .confirmationDialog("删除此服务？本机书架与已缓存正文会保留。", isPresented: Binding(get: { delete != nil }, set: { if !$0 { delete = nil } }), titleVisibility: .visible) {
            Button("删除", role: .destructive) {
                if let delete { store.deleteConnection(delete); store.selectNovelConnection(nil) }
                delete = nil
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, minHeight: 350)
        #endif
    }
}

struct NovelConnectionEditor: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    private var connection: NASConnection?
    @State private var name: String
    @State private var address: String
    @State private var username: String
    @State private var password: String
    @State private var testing = false
    @State private var error: String?

    init(connection: NASConnection? = nil) {
        self.connection = connection
        _name = State(initialValue: connection?.name ?? "家中 NAS")
        _address = State(initialValue: connection?.baseURL.absoluteString ?? "")
        _username = State(initialValue: connection?.username ?? "")
        _password = State(initialValue: connection?.password ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("服务") {
                    TextField("名称", text: $name)
                    TextField("地址", text: $address, prompt: Text("http://NAS-IP:4397/novel"))
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .keyboardType(.URL).textInputAutocapitalization(.never)
                        #endif
                }
                Section("反向代理认证（选填）") {
                    TextField("用户名", text: $username).autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    SecureField("密码", text: $password)
                }
                if let error { Section { Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.red) } }
                Section {
                    Button { Task { await verifyAndSave() } } label: {
                        HStack {
                            if testing { ProgressView().controlSize(.small) }
                            Label("验证并保存", systemImage: "checkmark.circle")
                        }
                    }
                    .disabled(testing || address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle(connection == nil ? "添加服务" : "编辑服务")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() }.disabled(testing) } }
            #if os(macOS)
            .frame(width: 480, height: 360)
            #endif
        }
    }

    @MainActor private func verifyAndSave() async {
        testing = true
        error = nil
        defer { testing = false }
        do {
            guard let url = NASAddress.resolve(kind: .goNovel, full: address) else {
                throw NovelAPIError.message("请检查 HTTP 或 HTTPS 地址和端口。账号和密码请单独填写。")
            }
            let normalized = try GoNovelClient.normalizedURL(url)
            let value = NASConnection(id: connection?.id ?? UUID(), name: name.isEmpty ? "go-novel-dl" : name, kind: .goNovel,
                                      baseURL: normalized, username: username, password: password, isEnabled: true)
            let meta = try await store.novelClient.connect(value)
            if connection == nil { store.addConnection(value) } else { store.updateConnection(value) }
            store.selectNovelConnection(value.id)
            store.novelSites = meta.allSources.filter(\.capabilities.search)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
