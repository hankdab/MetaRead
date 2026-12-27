import SwiftUI

@main
struct NovelReaderApp: App {
    @StateObject private var store = AppStore()
    @State private var openError: String?

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .onOpenURL { url in
                    guard url.isFileURL, BookFormat.localFileFormat(for: url) != nil else { return }
                    Task { openError = await store.importSelectedFile(url) }
                }
                .alert("导入失败", isPresented: Binding(get: { openError != nil }, set: { if !$0 { openError = nil } })) {
                    Button("好", role: .cancel) { openError = nil }
                } message: {
                    Text(openError ?? "")
                }
        }
        #if os(macOS)
        .commands {
            CommandGroup(after: .newItem) {
                Button("Import Sample Library") {
                    store.bootstrapSampleData()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])
            }
        }
        #endif
    }
}
