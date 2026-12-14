import SwiftUI

struct NewsOverviewHistory: View {
    let archive: NewsOverviewArchive
    let chinese: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var target: NewsOverviewArchive.Entry?
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(archive.briefs ? t("Saved event briefs", "已保存的事件简报") : t("Saved AI overviews", "已保存的 AI 总览")).font(.title2.bold())
                Spacer()
                Button(t("Reload", "重新读取")) { archive.reload() }
                Button(t("Done", "完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(t("Local save time · AI output may contain errors", "按本地保存时间排列 · AI 生成内容可能有误")).font(.caption).foregroundStyle(.secondary)
            if archive.failure != nil {
                Text(t("Archive unavailable or changed. Reload before editing.", "归档不可用或已变化，请重新读取后再操作。"))
                    .foregroundStyle(.orange)
            }
            Divider()
            if archive.entries.isEmpty {
                ContentUnavailableView(archive.briefs ? t("No saved briefs", "暂无已保存简报") : t("No saved overviews", "暂无已保存总览"), systemImage: "archivebox")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(archive.entries) { entry in
                            HStack {
                                Text(entry.savedAt.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: Locale(identifier: chinese ? "zh_CN" : "en_US"))))
                                    .font(.headline.monospacedDigit())
                                Spacer()
                                Button(t("Delete…", "删除…"), role: .destructive) { target = entry }.controlSize(.small)
                            }
                            if let evidence = entry.evidence {
                                Text(evidence.label(chinese)).font(.caption).foregroundStyle(.secondary)
                            }
                            if archive.briefs {
                                SavedNewsBriefText(entry: entry, chinese: chinese)
                            } else {
                                Text(verbatim: entry.text).textSelection(.enabled).lineSpacing(3)
                            }
                            Divider()
                        }
                    }
                }
            }
        }
        .padding(22).frame(width: 570, height: 440)
        .onAppear { archive.reload() }
        .confirmationDialog(archive.briefs ? t("Delete saved brief?", "删除已保存的简报？") : t("Delete saved overview?", "删除已保存的总览？"), isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }), titleVisibility: .visible, presenting: target) { row in
            Button(t("Delete", "删除"), role: .destructive) { archive.remove(row) }
            Button(t("Cancel", "取消"), role: .cancel) {}
        } message: { row in Text(verbatim: String(row.text.prefix(160))) }
    }
}
