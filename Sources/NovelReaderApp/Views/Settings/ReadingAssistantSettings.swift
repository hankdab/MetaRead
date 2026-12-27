import SwiftUI

/// Only non-secret, device-local choices belong in defaults. The keys live in TranslationKeys.
enum AssistantPreferences {
    private static let providerKey = "readingAssistant.provider"
    private static let languageKey = "readingAssistant.language"
    static let languages = [
        "简体中文", "繁體中文", "英语", "日语", "韩语", "法语", "德语", "西班牙语",
        "意大利语", "葡萄牙语", "俄语", "阿拉伯语", "泰语", "越南语"
    ]

    static var provider: TranslationProvider {
        get {
            UserDefaults.standard.string(forKey: providerKey)
                .flatMap(TranslationProvider.init(rawValue:)) ?? .openAI
        }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: providerKey) }
    }

    static var targetLanguage: String {
        get {
            guard let language = UserDefaults.standard.string(forKey: languageKey),
                  languages.contains(language) else { return "简体中文" }
            return language
        }
        set {
            guard languages.contains(newValue) else { return }
            UserDefaults.standard.set(newValue, forKey: languageKey)
        }
    }

    static func endpoint(for provider: TranslationProvider) -> String? {
        guard provider.isLocal else { return nil }
        return UserDefaults.standard.string(forKey: "readingAssistant.endpoint.\(provider.rawValue)")
            ?? (provider == .ollama ? "http://127.0.0.1:11434/v1" : "http://127.0.0.1:8080/v1")
    }

    static func saveEndpoint(_ raw: String, for provider: TranslationProvider) throws -> String {
        guard provider.isLocal else { throw TranslationError.invalidLocalURL }
        let normalized = try TranslationClient.validatedLocalBaseURL(raw).absoluteString
        if normalized != endpoint(for: provider) {
            UserDefaults.standard.set(normalized, forKey: "readingAssistant.endpoint.\(provider.rawValue)")
            UserDefaults.standard.removeObject(forKey: modelKey(provider))
        }
        return normalized
    }

    static func recipient(_ provider: TranslationProvider, endpoint: String?) -> String {
        guard provider.isLocal else { return provider.title }
        let address = endpoint.flatMap { try? TranslationClient.validatedLocalBaseURL($0) }
        return "\(provider.title) · \(address?.absoluteString ?? "未设置地址")"
    }

    private static func modelKey(_ provider: TranslationProvider) -> String {
        "readingAssistant.model.\(provider.rawValue)"
    }

    #if os(macOS) && MAC_APP_STORE
    static func consentKey(_ provider: TranslationProvider) -> String {
        consentKey(provider, endpoint: endpoint(for: provider))
    }

    static func consentKey(_ provider: TranslationProvider, endpoint: String?) -> String {
        "readingAssistant.shareSelection.v1.\(provider.rawValue)" + (endpoint.map { "@" + $0 } ?? "")
    }
    #endif

    static func model(for provider: TranslationProvider) -> String {
        UserDefaults.standard.string(forKey: modelKey(provider)) ?? provider.defaultModel
    }

    @discardableResult
    static func setModel(_ name: String, for provider: TranslationProvider) -> Bool {
        let value = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty || value == provider.defaultModel {
            UserDefaults.standard.removeObject(forKey: modelKey(provider))
            return true
        }
        // Avoid persisting an API key accidentally pasted into the model field.
        guard !value.lowercased().hasPrefix("sk-"), value.utf8.count <= 256,
              value.utf8.allSatisfy({ (33...126).contains($0) }) else { return false }
        UserDefaults.standard.set(value, forKey: modelKey(provider))
        return true
    }
}

struct ReadingAssistantSettings: View {
    @State private var provider = AssistantPreferences.provider
    @State private var language = AssistantPreferences.targetLanguage

    var body: some View {
        Form {
            Section {
                Picker("服务商", selection: $provider) {
                    ForEach(TranslationProvider.allCases) { service in
                        Text(service == .openAI ? "OpenAI（ChatGPT API）" : service.title).tag(service)
                    }
                }
                .pickerStyle(.menu)
                .onChange(of: provider) { _, value in AssistantPreferences.provider = value }

                Picker("翻译成", selection: $language) {
                    ForEach(AssistantPreferences.languages, id: \.self) { Text($0) }
                }
                .onChange(of: language) { _, value in AssistantPreferences.targetLanguage = value }
            } header: {
                Text("阅读时使用")
            } footer: {
                Text("划词和整页翻译使用 \(provider.title)。扫描识别在本机完成。长按公式后，只有确认发送才会提交预览中的局部图片或校对后的文字。")
            }

            // Each provider owns its own transient fields, even during a switch while editing.
            if provider.isLocal {
                LocalModelSettings(provider: provider).id(provider)
            } else {
                AssistantProviderFields(provider: provider).id(provider)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("翻译与联网搜索")
        .platformInlineNavigationTitle()
    }
}

private struct AssistantProviderFields: View {
    let provider: TranslationProvider
    @Environment(\.scenePhase) private var scenePhase
    @State private var draftKey = ""
    @State private var hasKey: Bool?
    @State private var keyError: String?
    @State private var keyUpdated = false
    @State private var confirmRemoval = false
    @State private var model: String
    @State private var savedModel: String
    @State private var invalidModel = false
    #if os(macOS) && MAC_APP_STORE
    @AppStorage private var sharingAllowed: Bool
    #endif

    init(provider: TranslationProvider) {
        self.provider = provider
        #if os(macOS) && MAC_APP_STORE
        _sharingAllowed = AppStorage(wrappedValue: false, AssistantPreferences.consentKey(provider))
        #endif
        let value = AssistantPreferences.model(for: provider)
        _model = State(initialValue: value)
        _savedModel = State(initialValue: value)
    }

    var body: some View {
        keySection
            .onAppear { if hasKey == nil { checkKey() } }
            .onDisappear { draftKey = "" }
            .onChange(of: scenePhase) { _, phase in
                if phase == .background { draftKey = "" }
            }
        modelSection
        #if os(macOS) && MAC_APP_STORE
        Section("划词授权") {
            if sharingAllowed {
                Button("撤销向 \(provider.title) 发送选中文字的授权") { sharingAllowed = false }
            } else {
                Text("首次向 \(provider.title) 发送选中文字前，元阅会征求你的同意。")
                    .foregroundStyle(.secondary)
            }
        }
        #endif
    }

    private var keySection: some View {
        Section {
            if let hasKey {
                Label(hasKey ? (keyUpdated ? "已更新本机密钥" : "已存入本机钥匙串") : "尚未设置 API Key",
                      systemImage: hasKey ? "lock.fill" : "key")
                    .font(.subheadline)
                SecureField(hasKey ? "输入新密钥以替换" : "输入 \(provider.title) API Key", text: $draftKey)
                    .privacySensitive()
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onChange(of: draftKey) { _, value in
                        if !value.isEmpty { keyUpdated = false }
                        keyError = nil
                    }
                Button(hasKey ? "更新密钥" : "保存密钥") { storeKey(removing: false) }
                    .disabled(draftKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                if hasKey {
                    Button("清除本机密钥", role: .destructive) { confirmRemoval = true }
                        .confirmationDialog("清除 \(provider.title) 的密钥？",
                                            isPresented: $confirmRemoval, titleVisibility: .visible) {
                            Button("清除密钥", role: .destructive) { storeKey(removing: true) }
                            Button("取消", role: .cancel) {}
                        } message: {
                            Text("再次使用 \(provider.title) 时需要重新输入密钥。其他服务商的设置不受影响。")
                        }
                }
            } else if keyError != nil {
                Button("重试读取钥匙串", action: checkKey)
            } else {
                ProgressView("正在检查本机钥匙串")
            }

            if let keyError {
                Text(keyError).foregroundStyle(.red).font(.callout)
            }
            if let url = URL(string: provider == .openAI
                             ? "https://platform.openai.com/api-keys"
                             : "https://platform.deepseek.com/api_keys") {
                Link(destination: url) {
                    Label("前往 \(provider.title) 管理密钥", systemImage: "arrow.up.right.square")
                }
            }
        } header: {
            Text("\(provider.title) API Key").textCase(nil)
        } footer: {
            if provider == .openAI {
                Text("ChatGPT 订阅不含 OpenAI API 用量。翻译和联网搜索按 API 规则计费，搜索可能产生额外费用。")
            } else {
                Text("DeepSeek 的翻译和联网搜索可能产生费用。搜索直接调用独立的检索接口，不经过下方的对话模型。")
            }
        }
    }

    private var modelSection: some View {
        Section {
            TextField("模型名称", text: $model)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .onChange(of: model) { _, _ in invalidModel = false }
                .onSubmit { applyModel(model) }
            if invalidModel {
                Text("请仅填写模型名称，不含空格或密钥。").font(.callout).foregroundStyle(.red)
            }
            if model != savedModel {
                Button("应用模型") { applyModel(model) }
            }
            if model != provider.defaultModel || savedModel != provider.defaultModel {
                Button("恢复默认模型") { applyModel(provider.defaultModel) }
            }
        } header: {
            Text(provider == .openAI ? "翻译与联网搜索模型" : "翻译模型")
        } footer: {
            Text("当前使用 \(savedModel)。请选用账号有权调用的模型。")
        }
    }

    private func applyModel(_ value: String) {
        guard AssistantPreferences.setModel(value, for: provider) else {
            invalidModel = true
            return
        }
        savedModel = AssistantPreferences.model(for: provider)
        model = savedModel
        invalidModel = false
    }

    private func checkKey() {
        do {
            hasKey = try !TranslationKeys.read(provider).isEmpty
            keyError = nil
        } catch {
            hasKey = nil
            keyError = "无法读取钥匙串。请解锁设备，检查访问权限后重试。"
        }
    }

    private func storeKey(removing: Bool) {
        let value = draftKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard removing || !value.isEmpty else { return }
        do {
            try TranslationKeys.save(removing ? "" : value, for: provider)
            #if os(macOS) && MAC_APP_STORE
            sharingAllowed = false
            #endif
            draftKey = ""
            keyError = nil
            keyUpdated = hasKey == true && !removing
            hasKey = !removing
        } catch TranslationError.invalidKey {
            keyError = "密钥格式有误。请重新复制完整的 API Key，去掉空格和换行。"
        } catch {
            keyError = "无法更改钥匙串。请解锁设备，检查访问权限后重试。"
        }
    }
}
