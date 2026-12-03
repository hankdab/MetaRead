import SwiftUI

@main
struct NovelReaderApp: App {
    @StateObject private var store = AppStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .onOpenURL { url in
                    guard url.isFileURL, ["pdf", "txt", "epub"].contains(url.pathExtension.lowercased()) else { return }
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    store.importLocalFile(url)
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
