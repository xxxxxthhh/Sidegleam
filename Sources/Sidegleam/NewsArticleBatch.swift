import SwiftUI

struct NewsArticleBatch: Equatable, Sendable {
    struct Row: Identifiable, Equatable, Sendable {
        let target: NewsArticleFetch
        let title: String
        var id: String { target.itemID }
        var article: NewsArticle?
    }
    let rows: [Row]

    init(_ event: NewsRankedEvent, selection: NewsArticleSelection) {
        var seen = Set<String>()
        var ids = Set(selection.items.keys)
        func key(_ url: URL) -> String {
            var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
            parts?.scheme = "https"
            parts?.host = url.host?.lowercased()
            parts?.port = nil
            if url.path.isEmpty { parts?.path = "/" }
            return parts?.string ?? url.absoluteString
        }
        for member in event.members where ids.contains(member.itemID) {
            if let target = NewsArticleFetch(member) { seen.insert(key(target.url)) }
        }
        var targets = [Row]()
        let slots = min(3 - selection.items.count, (4000 - selection.count) / 200)
        for member in event.members.prefix(60) {
            guard targets.count < slots else { break }
            guard let target = NewsArticleFetch(member), ids.insert(target.itemID).inserted,
                  seen.insert(key(target.url)).inserted else { continue }
            targets.append(Row(target: target, title: member.title))
        }
        rows = targets
    }

    func read(client: WebClient) async throws -> [Row] {
        try Task.checkCancellation()
        return try await withThrowingTaskGroup(of: (Int, Row).self) { group in
            for (index, row) in rows.enumerated() {
                group.addTask {
                    var result = row
                    result.article = try? await row.target.read(client: client)
                    try Task.checkCancellation()
                    return (index, result)
                }
            }
            var ordered = rows
            for try await (index, result) in group { ordered[index] = result }
            try Task.checkCancellation()
            return ordered
        }
    }
}

struct NewsArticleBatchView: View {
    let event: NewsRankedEvent
    let chinese: Bool
    @Binding var selection: NewsArticleSelection
    let client: WebClient
    @Environment(\.dismiss) private var dismiss
    @State private var task: Task<Void, Never>?
    @State private var results: [NewsArticleBatch.Row]?
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func cancel() { task?.cancel(); task = nil }

    var body: some View {
        let batch = NewsArticleBatch(event, selection: selection)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(t("Review publisher websites", "核对发布方网站")).font(.title2.bold())
                Spacer()
                Button(t("Done", "完成")) { cancel(); dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(t("Each listed site will see a request and your IP address. Review excerpts individually before attaching. No model request is sent.", "下列网站将收到访问请求和你的 IP 地址。读取后逐篇核对并附加，此步骤不会调用模型。"))
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(results ?? batch.rows) { row in
                        Divider()
                        Text(verbatim: row.title).font(.headline)
                        Text(verbatim: row.target.url.absoluteString).font(.callout.monospaced()).textSelection(.enabled)
                        if results != nil { review(row) }
                    }
                }
            }
            if task != nil {
                Button(t("Cancel requests", "取消读取")) { cancel() }
            } else if results == nil {
                Button(t("Fetch listed pages once", "一次读取以上网页") + " · " + String(batch.rows.count)) {
                    guard task == nil else { return }
                    task = Task {
                        let output = try? await batch.read(client: client)
                        guard !Task.isCancelled else { return }
                        task = nil
                        if batch == NewsArticleBatch(event, selection: selection) { results = output }
                    }
                }.buttonStyle(.borderedProminent).disabled(batch.rows.isEmpty)
            } else {
                Text(t("Attached", "已附加") + " · \(selection.items.count) / 3 · \(selection.count) / 4000")
            }
        }.padding(20).frame(width: 555, height: 480).onDisappear { cancel() }
    }

    @ViewBuilder private func review(_ row: NewsArticleBatch.Row) -> some View {
        if selection.items[row.id] != nil {
            Button(t("Remove", "移除")) { selection.remove(row.id) }
        } else if let article = row.article {
            if selection.count > 3800 || selection.items.count >= 3 {
                Text(t("No space remaining", "剩余容量不足")).foregroundStyle(.secondary)
            } else {
                let text = String(article.text.prefix(4000 - selection.count))
                if article.basis == .description { Text(t("Page description only", "仅网页描述")).foregroundStyle(.orange) }
                Text(verbatim: text).textSelection(.enabled)
                Button(t("Attach to brief", "附加到简报") + " · " + String(text.count)) { _ = selection.attach(article, to: row.id) }
            }
        } else {
            Text(t("No usable text. Try pasting this story.", "未读取到可用文字，可单独粘贴此篇报道。" )).foregroundStyle(.secondary)
        }
    }
}
