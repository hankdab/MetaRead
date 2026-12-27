import SwiftUI

struct LocalModelSettings: View {
    let provider: TranslationProvider
    @State private var endpoint: String
    @State private var saved: String
    @State private var name: String
    @State private var current: String
    @State private var secret = ""
    @State private var hasKey = false
    @State private var models: [String] = []
    @State private var problem: String?
    @State private var feedback: String?
    @State private var loading = false
    @State private var request: Task<Void, Never>?
    @State private var confirmDelete = false
    @Environment(\.scenePhase) private var scenePhase

    init(provider: TranslationProvider) {
        self.provider = provider
        let value = AssistantPreferences.endpoint(for: provider) ?? ""
        _endpoint = State(initialValue: value)
        _saved = State(initialValue: value)
        let model = AssistantPreferences.model(for: provider)
        _name = State(initialValue: model)
        _current = State(initialValue: model)
    }

    private var pending: Bool { endpoint != saved || saved.isEmpty }
    private var acceptsKey: Bool {
        (try? TranslationClient.validatedLocalBaseURL(saved, apiKey: "probe")) != nil
    }

    var body: some View {
        Section {
            TextField("服务地址（含端口）", text: $endpoint)
                .autocorrectionDisabled().textContentType(nil)
                #if os(iOS)
                .textInputAutocapitalization(.never).keyboardType(.URL)
                #endif
                .onChange(of: endpoint) { _, _ in cancel(); secret = ""; problem = nil; feedback = nil }
                .onSubmit { if pending { saveAddress() } }
            if pending {
                Button("保存地址", action: saveAddress).disabled(endpoint.isEmpty)
                if !saved.isEmpty { Button("放弃地址修改") { endpoint = saved } }
            }
        } header: {
            Text("\(provider.title) · OpenAI 兼容服务").textCase(nil)
        } footer: {
            VStack(alignment: .leading, spacing: 5) {
                Text(provider == .ollama ? "Mac 本机默认为 http://127.0.0.1:11434/v1。" :
                     "Strata Terminal 本机默认使用 http://127.0.0.1:8080/v1。请以运行时显示的端口为准。")
                Text("手机上的 127.0.0.1 指向手机本身。连接电脑时，请填已授权的局域网地址。HTTP 会明文传输内容，仅在可信网络使用。")
                Text("请确认服务使用本地模型。模型服务可能记录或转发请求。划词菜单提供翻译和 AI 解释，不联网搜索，也不会自动切换至云端。")
            }
        }
        .onAppear(perform: checkKey)
        .onDisappear { cancel(); secret = "" }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { cancel(); secret = "" }
        }
        if !pending {
            if acceptsKey {
                Section {
                    SecureField(hasKey ? "输入新密钥以替换" : "API Key（可选）", text: $secret)
                        .privacySensitive().autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    if !secret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { Button("保存此地址的密钥") { store(secret) } }
                    if hasKey {
                        Button("清除此地址的密钥", role: .destructive) { confirmDelete = true }
                            .confirmationDialog("清除这个地址的密钥？", isPresented: $confirmDelete) {
                                Button("清除密钥", role: .destructive) { store("") }
                            }
                    }
                } header: { Text("服务验证") }
                footer: { Text("密钥仅用于当前服务地址，单独保存在钥匙串中。无验证的服务可留空。") }
            } else {
                Text("局域网 HTTP 连接不发送密钥。如服务要求密钥，请改用受信任的 HTTPS 地址。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section {
                TextField("已部署的模型名称", text: $name)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit { apply(name) }
                if name != current { Button("应用模型") { apply(name) } }
                if loading {
                    HStack { ProgressView().controlSize(.small); Button("取消读取", action: cancel) }
                } else {
                    Button("读取可用模型", action: fetch).disabled(!secret.isEmpty)
                }
                ForEach(models, id: \.self) { item in
                    Button { apply(item) } label: {
                        HStack {
                            Text(verbatim: item).multilineTextAlignment(.leading)
                            Spacer()
                            if item == current { Image(systemName: "checkmark") }
                        }
                    }
                }
            } header: { Text(current.isEmpty ? "选择模型" : "当前模型 · \(current)").textCase(nil) }
            footer: {
                Text("读取列表只访问已保存地址的 /v1/models，不发送书籍内容。公式截图需要视觉模型。纯文字模型可用校对后的表达式。")
            }
            #if os(macOS) && MAC_APP_STORE
            LocalSelectionPermission(provider: provider).id(saved)
            #endif
        }
        if let problem { Section { Text(problem).foregroundStyle(.red) } }
        if let feedback { Section { Text(feedback).foregroundStyle(.secondary) } }
    }

    private func saveAddress() {
        cancel()
        do {
            saved = try AssistantPreferences.saveEndpoint(endpoint, for: provider)
            endpoint = saved
            current = AssistantPreferences.model(for: provider)
            name = current
            secret = ""
            models = []
            problem = nil
            checkKey()
        } catch { problem = error.localizedDescription }
    }

    private func checkKey() {
        hasKey = false
        guard acceptsKey else { return }
        do { hasKey = try !TranslationKeys.read(provider, endpoint: saved).isEmpty }
        catch { problem = error.localizedDescription }
    }

    private func store(_ value: String) {
        guard value.isEmpty || !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        cancel()
        do {
            try TranslationKeys.save(value, for: provider, endpoint: saved)
            secret = ""
            hasKey = !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            problem = nil
            feedback = hasKey ? "已保存密钥" : "已清除密钥"
        } catch { problem = error.localizedDescription }
    }

    private func apply(_ value: String) {
        guard !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              AssistantPreferences.setModel(value, for: provider) else {
            problem = "请填写有效的模型名称，不含空格或密钥。"
            return
        }
        current = AssistantPreferences.model(for: provider)
        name = current
        feedback = "已应用 \(current)"
        problem = nil
    }

    private func cancel() { request?.cancel(); request = nil; loading = false }

    private func fetch() {
        cancel()
        loading = true
        problem = nil
        feedback = nil
        models = []
        request = Task { @MainActor [saved] in
            defer { if !Task.isCancelled { loading = false } }
            do {
                try Task.checkCancellation()
                let key = try TranslationKeys.read(provider, endpoint: saved)
                let results = try await TranslationClient(localBaseURL: saved)
                    .localModels(provider: provider, apiKey: key)
                guard !Task.isCancelled else { return }
                models = Array(Set(results)).sorted()
                if models.isEmpty { feedback = "服务未列出模型，请确认已加载模型，或手动填写名称。" }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}

#if os(macOS) && MAC_APP_STORE
private struct LocalSelectionPermission: View {
    let provider: TranslationProvider
    @AppStorage private var granted: Bool
    init(provider: TranslationProvider) {
        self.provider = provider
        _granted = AppStorage(wrappedValue: false, AssistantPreferences.consentKey(provider))
    }
    var body: some View {
        Section("划词授权") {
            if granted { Button("撤销此地址的划词授权") { granted = false } }
            else { Text("首次向此地址发送选中文字前，元阅会征求你的同意。") }
        }
    }
}
#endif
