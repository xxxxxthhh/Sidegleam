import AppKit
import SwiftUI

struct NewsActions: View {
    let chinese: Bool
    let title: String
    let url: URL?
    let saved: Bool
    let bookmark: () -> Void
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        Button(saved ? t("Unsave…", "取消收藏…") : t("Save", "收藏"), action: bookmark)
        if let url { Button(t("Open source", "打开原文")) { NSWorkspace.shared.open(url) } }
        Self.copyButton(title, chinese: chinese)
    }

    static func copyButton(_ title: String, chinese: Bool) -> some View {
        Button(chinese ? "复制标题" : "Copy title") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(title, forType: .string)
        }
    }
}

extension View {
    func confirmUnsave(_ target: Binding<SavedNewsItem?>, store: NewsStore, chinese: Bool,
                       removed: @escaping (String) -> Void = { _ in }) -> some View {
        let title = chinese ? "取消收藏这条新闻？" : "Remove this saved story?"
        let isPresented = Binding<Bool>(get: { target.wrappedValue != nil },
                                        set: { if !$0 { target.wrappedValue = nil } })
        return confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible,
                                  presenting: target.wrappedValue) { (story: SavedNewsItem) in
            Button(chinese ? "取消收藏" : "Unsave", role: .destructive) {
                if store.removeSaved(story) { removed(story.id) }
            }
            Button(chinese ? "保留" : "Keep", role: .cancel) {}
        } message: { story in
            let link = story.link.map { $0 + "\n" } ?? ""
            let warning = chinese ? "若原文已移出订阅缓存，取消收藏后可能无法找回。" : "If the feed no longer contains this story, you may lose access to it."
            Text(verbatim: "\(story.title)\n\(link)\(warning)")
        }
    }
}
