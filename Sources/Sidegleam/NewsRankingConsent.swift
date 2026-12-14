import SwiftUI

struct NewsRankingConsent: View {
    struct Draft: Identifiable {
        let id = UUID()
        let sources: [NewsSource]
        let initialID: String
        let settings: NewsAISettings
        let chinese: Bool
    }

    let draft: Draft
    let store: NewsStore?
    @State private var showingKey = false
    @State private var savedEndpoint: String?
    let authorize: (NewsStore.RankingScope) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<String>
    @State private var fallback = ""
    @State private var backupEndpoint = ""
    @State private var pending: NewsStore.RankingScope?

    init(draft: Draft, store: NewsStore? = nil, authorize: @escaping (NewsStore.RankingScope) -> Void) {
        self.store = store
        self.draft = draft
        self.authorize = authorize
        _selected = State(initialValue: [draft.initialID])
    }

    private func t(_ en: String, _ zh: String) -> String { draft.chinese ? zh : en }

    var body: some View {
        let feeds = draft.sources.filter { selected.contains($0.id) }
        let scope = NewsStore.RankingScope(sources: feeds, settings: draft.settings, chinese: draft.chinese,
                                           fallback: fallback.isEmpty ? nil : fallback,
                                           backupEndpoint: backupEndpoint.isEmpty ? nil : backupEndpoint)
        VStack(alignment: .leading, spacing: 14) {
            Label(t("Automatic news ranking", "新稿自动排序"), systemImage: "newspaper")
                .font(.title2.bold())
            Text(t("Scheduled refreshes can send stories first found after authorization, including unranked ones moved to pending, across Personal tabs without further review. Provider fees may apply.",
                   "个人会话内，定时刷新可跨页面发送授权后新发现的稿件（含已移入待处理的未排稿），无需逐批确认。服务商可能收费。"))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: draft.settings.model).font(.headline)
                Text(verbatim: draft.settings.endpoint).font(.callout.monospaced()).textSelection(.enabled)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(12)
                .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Text(t("Cached feeds", "已有缓存的订阅源")).bold()
                Spacer()
                Text(t("\(feeds.count) of 4 selected", "已选 \(feeds.count) / 4")).foregroundStyle(.secondary)
            }
            List(draft.sources) { source in
                Toggle(isOn: Binding(get: { selected.contains(source.id) }, set: { enabled in
                    if enabled { selected.insert(source.id) } else { selected.remove(source.id) }
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(verbatim: source.title ?? URL(string: source.url)?.host ?? source.id).bold()
                        Text(verbatim: source.url).font(.caption.monospaced()).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }.padding(.vertical, 4)
                }.disabled(selected.count >= 4 && !selected.contains(source.id))
            }.listStyle(.bordered).frame(height: fallback.isEmpty ? 172 : 130)
            Text(t("3 hours · 3 requests total · up to \(feeds.count * 15) stories per request", "3 小时 · 共用 3 次请求 · 每次最多 \(feeds.count * 15) 条"))
                .font(.headline)
            Text(t("Up to 15 per feed, including tracked revisions. Sends titles, source names, dates and up to 300 snippet characters each. A selected feed failure stops the session. Stop anytime in News.",
                   "每源最多 15 条，含已开启追踪的修订稿。发送标题、来源、日期和每条最多 300 字摘要。任一已选来源刷新失败即停止，也可在新闻页停止。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 4) {
                TextField(t("Optional backup model ID", "备用模型 ID（可选）"), text: $fallback)
                if !fallback.isEmpty || !backupEndpoint.isEmpty {
                    HStack {
                        TextField(t("Backup HTTPS endpoint · blank uses primary", "备用 HTTPS 端点 · 留空沿用主端点"), text: $backupEndpoint)
                        if let store, scope.validFallback, let backup = scope.backupSettings,
                           backup.endpoint != (try? NewsAISettings.validatedEndpoint(draft.settings.endpoint))?.absoluteString {
                            Button(savedEndpoint == backup.endpoint ? t("Key saved · edit…", "密钥已保存 · 修改…") : t("Save backup key…", "保存备用密钥…")) {
                                showingKey = true
                            }
                            .popover(isPresented: $showingKey) {
                                BackupKeyEditor(store: store, reviewed: scope, endpoint: backup.endpoint) {
                                    savedEndpoint = backup.endpoint
                                }.id(backup.endpoint)
                            }
                        }
                    }
                }
                Text(t("Only on HTTP 503, retry once using the backup model and the key saved for its endpoint. Uses one of the 3 requests and may cost extra.",
                       "仅主模型返回 HTTP 503 时，使用备用模型和对应端点已保存的密钥重试一次。占用 3 次额度中的 1 次，可能额外收费。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if !scope.validFallback { Text(t("Check the backup model and HTTPS endpoint.", "请检查备用模型和 HTTPS 端点。")).foregroundStyle(.red) }
            }
            Divider()
            HStack {
                Spacer()
                Button(t("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("Authorize selected feeds", "授权所选来源")) {
                    if let backup = scope.backupSettings, backup.endpoint != draft.settings.endpoint {
                        pending = scope
                    } else {
                        authorize(scope)
                        dismiss()
                    }
                }.buttonStyle(.borderedProminent).disabled(feeds.isEmpty || !scope.validFallback)
            }
        }.padding(24).frame(width: 600)
        .confirmationDialog(t("Share stories with another endpoint?", "允许向另一端点发送报道？"), isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { reviewed in
            Button(t("Authorize both endpoints", "授权两个端点")) { authorize(reviewed); dismiss() }
            Button(t("Cancel", "取消"), role: .cancel) {}
        } message: { reviewed in
            if let backup = reviewed.backupSettings {
                Text(verbatim: backup.endpoint + "\n" + backup.model + "\n" +
                     t("On HTTP 503 the same titles, sources, dates and excerpts may be sent here. This endpoint needs its own saved key. Fees may apply.",
                       "主端点返回 HTTP 503 时，会向此处重发相同标题、来源、日期及摘要。需要为此端点单独保存密钥，可能额外收费。"))
            }
        }
    }
}

private struct BackupKeyEditor: View {
    let store: NewsStore
    let reviewed: NewsStore.RankingScope
    let endpoint: String
    let saved: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var key = ""
    @State private var failed = false

    private func t(_ en: String, _ zh: String) -> String { reviewed.chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Backup endpoint key", "备用端点密钥")).font(.headline)
            Text(verbatim: endpoint).font(.callout.monospaced()).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Text(t("Saving replaces the Keychain entry for this address even if you later cancel ranking. No request is sent.",
                   "保存会替换该地址的钥匙串条目。之后取消排序授权也会保留密钥。保存不会发出请求。"))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            SecureField(t("API key", "API 密钥"), text: $key)
            if failed {
                Text(t("Could not save. Check the session, address and Keychain access.", "保存失败，请检查会话、地址和钥匙串权限。"))
                    .foregroundStyle(.red).font(.caption)
            }
            HStack {
                Spacer()
                Button(t("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("Save to Keychain", "保存到钥匙串")) {
                    do {
                        try store.saveBackupKey(key, reviewed: reviewed)
                        key = ""
                        saved()
                        dismiss()
                    } catch { failed = true }
                }.disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(18).frame(width: 410).onDisappear { key = "" }
    }
}
