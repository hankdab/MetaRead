import SwiftUI

struct EmptyShelf: View {
    let onImport: () -> Void

    var body: some View {
        GeometryReader { geo in
            let layout = ReaderViewportLayout(size: geo.size, divisions: geo.readerDivisions, dualPage: false)
            ScrollView {
                VStack(spacing: 0) {
                    bindings.accessibilityHidden(true)
                    Text("从第一本书开始")
                        .font(.shelfSong(26, relativeTo: .title)).tracking(1.5)
                        .padding(.top, 30)
                    Text("支持 TXT、EPUB、PDF 和 CBZ / ZIP 漫画")
                        .font(.shelfSong(16, relativeTo: .body))
                        .foregroundStyle(Color(hex: "#635F58")).padding(.top, 10)
                    Button(action: onImport) {
                        Label("导入书籍", systemImage: "plus")
                            .font(.shelfSong(18, relativeTo: .headline))
                            .padding(.horizontal, 34).padding(.vertical, 12)
                            .frame(minHeight: 48).foregroundStyle(SpineShelf.paper)
                            .background(Color(hex: "#252421"), in: RoundedRectangle(cornerRadius: 16))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).padding(.top, 30)
                    NavigationLink { NASView() } label: {
                        Text("从网络书库导入").font(.shelfSong(16, relativeTo: .body))
                            .underline().frame(minHeight: 48)
                    }.buttonStyle(.plain).padding(.top, 5)
                }
                .multilineTextAlignment(.center).foregroundStyle(Color(hex: "#252421"))
                .padding(20)
                .frame(maxWidth: .infinity, minHeight: layout.left.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: layout.left.width, height: layout.left.height)
            .position(x: layout.left.midX, y: layout.left.midY)
        }
    }

    private var bindings: some View {
        VStack(spacing: 0) {
            HStack(alignment: .bottom, spacing: 3) {
                spine("#344D4A", 15, 80)
                spine("#A94C34", 22, 94)
                spine("#D7C49B", 12, 87)
                spine("#364262", 18, 76).rotationEffect(.degrees(-16), anchor: .bottom)
                    .padding(.leading, 20)
            }
            Capsule().fill(Color(hex: "#534E44")).frame(width: 144, height: 1.5)
        }
    }

    private func spine(_ hex: String, _ width: CGFloat, _ height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2)
            .fill(Color(hex: hex))
            .overlay {
                VStack(spacing: 3) {
                    Rectangle().frame(height: 1)
                    Rectangle().frame(height: 1)
                    Spacer()
                    Circle().frame(width: width * 0.47)
                }.padding(.vertical, 9).foregroundStyle(SpineShelf.paper.opacity(0.85))
            }
            .frame(width: width, height: height)
    }
}
