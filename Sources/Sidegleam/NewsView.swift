import AppKit
import SwiftUI

/// Personal-mode news reader for user-added HTTPS RSS/Atom feeds.
/// Mounted only after the user switches to Personal. Nothing is fetched until the user clicks Refresh.
struct NewsView: View {
    let chinese: Bool
    @State private var store: NewsStore
    @State private var selection: NewsSidebarSelection = .all
    @State private var selectedItemID: String?
    @State private var newSourceURL = ""
    @State private var addError: String?
    @State private var showingAISettings = false
    @State private var summary = NewsSummaryController()

    init(chinese: Bool) {
        self.chinese = chinese
        _store = State(initialValue: NewsStore.live())
    }

    init(chinese: Bool, store: NewsStore) {
        self.chinese = chinese
        _store = State(initialValue: store)
    }

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 220, idealWidth: 250, maxWidth: 320)
            storyList
                .frame(minWidth: 320, idealWidth: 380, maxWidth: 520)
            reader
                .frame(minWidth: 460, maxWidth: .infinity)
        }
        .frame(minWidth: 1100, minHeight: 585)
        .onAppear { store.loadIfNeeded() }
        .onDisappear {
            store.cancelAll()
            summary.cancel()
        }
        .onChange(of: selectedItemID) { _, _ in summary.reset() }
        .sheet(isPresented: $showingAISettings) {
            NewsAISettingsSheet(chinese: chinese, settings: store.aiSettings) { store.updateAISettings($0) }
        }
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text(t("News", "新闻")).font(.title2.weight(.semibold))
                Spacer()
                Button {
                    store.refresh()
                } label: {
                    if store.isRefreshing { ProgressView().controlSize(.small) }
                    else { Label(t("Refresh", "刷新"), systemImage: "arrow.clockwise") }
                }
                .disabled(store.isRefreshing || store.sources.isEmpty)
                .help(t("Fetch all sources now", "立即获取所有订阅"))
            }
            .padding(12)

            List(selection: Binding(get: { selection }, set: { selection = $0 ?? .all })) {
                Section(t("Library", "资料库")) {
                    Label(t("All stories", "全部新闻"), systemImage: "newspaper").tag(NewsSidebarSelection.all)
                    Label(t("Saved", "已收藏") + " (\(store.saved.count))", systemImage: "star").tag(NewsSidebarSelection.saved)
                }
                Section(t("Sources", "订阅源")) {
                    if store.sources.isEmpty {
                        Text(t("No sources yet. Add an HTTPS RSS or Atom address below.", "还没有订阅源。请在下方添加 HTTPS RSS 或 Atom 地址。"))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(store.sources) { source in
                        sourceRow(source).tag(NewsSidebarSelection.source(source.id))
                            .contextMenu {
                                Button(t("Refresh this source", "刷新此订阅")) { store.refresh(only: source.id) }
                                    .disabled(store.isRefreshing)
                                Button(t("Copy address", "复制地址")) {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(source.url, forType: .string)
                                }
                                Divider()
                                Button(t("Remove source", "移除订阅"), role: .destructive) {
                                    if selection == .source(source.id) { selection = .all }
                                    store.removeSource(source.id)
                                }
                            }
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    TextField("https://example.com/feed.xml", text: $newSourceURL)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit(addSource)
                    Button(t("Add", "添加"), action: addSource)
                        .disabled(newSourceURL.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Text(t("Public feeds only. Addresses are stored locally in plain text. No tokens or query strings.", "仅限公开订阅，地址在本地明文保存。请勿填写令牌或查询参数。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let addError {
                    Text(addError).font(.caption).foregroundStyle(.red)
                }
                if let storageError = store.storageError {
                    Text(t("Storage error: ", "存储错误：") + storageError).font(.caption).foregroundStyle(.red)
                }
                Button {
                    showingAISettings = true
                } label: {
                    Label(store.aiSettings.enabled ? t("AI summary: on", "AI 摘要：已开启") : t("AI summary: off", "AI 摘要：已关闭"),
                          systemImage: "sparkles")
                }
                .buttonStyle(.link)
            }
            .padding(12)
        }
    }

    private func sourceRow(_ source: NewsSource) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(source.title ?? URL(string: source.url)?.host ?? source.url).lineLimit(1)
            Group {
                switch store.status[source.id] ?? .idle {
                case .idle:
                    Text(store.state.cache[source.id] == nil ? t("Not fetched", "尚未获取") : t("Cached", "已缓存"))
                case .loading:
                    Text(t("Fetching…", "获取中…"))
                case .ok(let date):
                    Text(t("Updated ", "更新于 ") + date.formatted(date: .omitted, time: .shortened))
                case .failed(let error):
                    Text(error.message(chinese: chinese)).foregroundStyle(.red)
                        .help(error.message(chinese: chinese) + (store.state.cache[source.id] != nil ? t(" Showing cached stories.", " 正在显示缓存内容。") : ""))
                }
            }
            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func addSource() {
        do {
            let source = try store.addSource(newSourceURL)
            newSourceURL = ""
            addError = nil
            selection = .source(source.id)
        } catch let error as NewsFeedError {
            addError = error.message(chinese: chinese)
        } catch {
            addError = error.localizedDescription
        }
    }

    // MARK: Story list

    private var listedItems: [NewsItem] {
        switch selection {
        case .all: return store.items(for: nil)
        case .source(let id): return store.items(for: id)
        case .saved, .savedEvents, .ranked: return []
        }
    }

    private var storyList: some View {
        VStack(spacing: 0) {
            HStack {
                Text(listTitle).font(.headline).lineLimit(1)
                Spacer()
                Text(selection == .saved ? "\(store.saved.count)" : "\(listedItems.count)")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).frame(height: 44)
            Divider()
            if selection == .saved {
                if store.saved.isEmpty {
                    emptyState(t("Nothing saved", "暂无收藏"), t("Save a story with the star button to keep it here.", "点击星标即可收藏新闻。"), "star")
                } else {
                    List(store.saved, selection: $selectedItemID) { saved in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(saved.title).font(.body.weight(.medium)).lineLimit(2)
                            Text(metaLine(source: saved.sourceTitle, date: saved.published))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 3).tag(saved.id)
                    }
                }
            } else if listedItems.isEmpty {
                emptyState(t("No stories", "暂无新闻"),
                           store.sources.isEmpty ? t("Add a source, then click Refresh.", "添加订阅源后点击刷新。")
                                                 : t("Click Refresh to fetch stories.", "点击刷新以获取新闻。"),
                           "newspaper")
            } else {
                List(listedItems, selection: $selectedItemID) { item in
                    HStack(alignment: .top, spacing: 8) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.title).font(.body.weight(.medium)).lineLimit(2)
                            Text(metaLine(source: item.sourceTitle, date: item.published))
                                .font(.caption).foregroundStyle(.secondary)
                            if !item.snippet.isEmpty {
                                Text(item.snippet).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                        if store.isSaved(item.id) {
                            Image(systemName: "star.fill").foregroundStyle(.yellow).font(.caption)
                        }
                    }
                    .padding(.vertical, 3).tag(item.id)
                }
            }
        }
    }

    private var listTitle: String {
        switch selection {
        case .all: return t("All stories", "全部新闻")
        case .saved: return t("Saved", "已收藏")
        case .savedEvents: return t("Saved events", "已收藏事件")
        case .ranked: return t("Ranked events", "已排序事件")
        case .source(let id):
            let source = store.sources.first { $0.id == id }
            return source?.title ?? source?.url ?? t("Source", "订阅源")
        }
    }

    private func metaLine(source: String, date: Date?) -> String {
        guard let date else { return source + " · " + t("No date", "无日期") }
        return source + " · " + date.formatted(date: .abbreviated, time: .shortened)
    }

    private func emptyState(_ title: String, _ detail: String, _ symbol: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(.tertiary)
            Text(title).font(.headline)
            Text(detail).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Reader

    @ViewBuilder
    private var reader: some View {
        if let id = selectedItemID, let item = store.item(id: id) {
            storyReader(item)
        } else if let id = selectedItemID, let saved = store.saved.first(where: { $0.id == id }) {
            savedReader(saved)
        } else {
            emptyState(t("Select a story", "选择一条新闻"), t("Stories are shown from the feed snippet. Open the source for the full article.", "这里显示订阅提供的摘要，完整内容请打开原文。"), "doc.text")
        }
    }

    private func storyReader(_ item: NewsItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(item.sourceTitle.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(item.title).font(.system(size: 26, weight: .bold, design: .serif)).textSelection(.enabled)
                Text(item.published.map { $0.formatted(date: .complete, time: .shortened) } ?? t("No publication date", "无发布日期"))
                    .font(.callout).foregroundStyle(.secondary)
                readerActions(link: item.openableURL, saved: store.isSaved(item.id)) { store.toggleSaved(item) }
                Divider()
                Text(item.snippet.isEmpty ? t("This feed provides no text for the story.", "该订阅没有提供正文摘要。") : item.snippet)
                    .font(.system(size: 16, design: .serif)).lineSpacing(5).textSelection(.enabled)
                    .foregroundStyle(item.snippet.isEmpty ? .secondary : .primary)
                if store.aiSettings.enabled {
                    Divider()
                    NewsSummaryPanel(chinese: chinese, item: item, settings: store.aiSettings, controller: summary, store: store,
                                     isSelected: { selectedItemID == item.id })
                        .onChange(of: item) { summary.reset() }
                }
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    private func savedReader(_ saved: SavedNewsItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(saved.sourceTitle.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(saved.title).font(.system(size: 26, weight: .bold, design: .serif)).textSelection(.enabled)
                Text(t("Saved ", "收藏于 ") + saved.savedAt.formatted(date: .abbreviated, time: .shortened))
                    .font(.callout).foregroundStyle(.secondary)
                readerActions(link: saved.link.flatMap { URL(string: $0) }.flatMap(Self.webURL), saved: true) {
                    guard store.removeSaved(saved) else { return }
                    selectedItemID = nil
                }
                Divider()
                Text(t("Saved items keep only the title, source, date and link. The story text is not copied. Refresh the source or open the original article to read it.",
                       "收藏只保留标题、来源、日期和链接，不复制正文。请刷新订阅或打开原文阅读。"))
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 720, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .top)
        }
    }

    static func webURL(_ url: URL) -> URL? {
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host, !host.isEmpty else { return nil }
        return url
    }

    private func readerActions(link: URL?, saved: Bool, toggle: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button {
                if let link { NSWorkspace.shared.open(link) }
            } label: {
                Label(t("Open source", "打开原文"), systemImage: "safari")
            }
            .disabled(link == nil)
            .help(link?.absoluteString ?? t("No web link in the feed", "订阅中没有网页链接"))
            Button(action: toggle) {
                Label(saved ? t("Unsave", "取消收藏") : t("Save", "收藏"), systemImage: saved ? "star.fill" : "star")
            }
            if let host = link?.host {
                Text(host).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }
}

enum NewsSidebarSelection: Hashable {
    case all
    case savedEvents
    case ranked
    case saved
    case source(String)
}

/// Holds the two-step summary flow: prepare (shows exact payload), then explicit send.
@MainActor
@Observable
final class NewsSummaryController {
    enum Phase: Equatable {
        case idle
        case preview(NewsSummaryRequest)
        case sending(NewsSummaryRequest)
        case done(itemID: String, text: String)
        case failed(String)
    }

    var phase: Phase = .idle
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored let client: WebClient
    @ObservationIgnored let readKey: @Sendable (URL) throws -> String?

    init(client: WebClient = .live, readKey: @escaping @Sendable (URL) throws -> String? = { try Vault.read(NewsAISettings.account(for: $0)) }) {
        self.client = client
        self.readKey = readKey
    }

    func prepare(item: NewsItem, settings: NewsAISettings, chinese: Bool) {
        reset()
        guard settings.enabled else { return }
        do {
            phase = .preview(try NewsSummaryRequest.make(item: item, settings: settings, chinese: chinese))
        } catch let error as NewsSummaryError {
            phase = .failed(error.message(chinese: chinese))
        } catch let error as NewsFeedError {
            phase = .failed(error.message(chinese: chinese))
        } catch {
            phase = .failed(error.localizedDescription)
        }
    }

    /// Called only from the explicit Send button. Reads the key from the Vault at that moment.
    func send(_ request: NewsSummaryRequest, chinese: Bool) {
        guard phase == .preview(request) else { return }
        task?.cancel()
        phase = .sending(request)
        let client = client
        let readKey = readKey
        task = Task { [weak self] in
            guard !Task.isCancelled else { return }
            do {
                guard let key = try readKey(request.endpoint), !key.isEmpty else { throw NewsSummaryError.missingKey }
                let text = try await request.send(apiKey: key, client: client)
                guard !Task.isCancelled else { return }
                self?.phase = .done(itemID: request.itemID, text: text)
            } catch is CancellationError {
                guard !Task.isCancelled else { return }
                self?.phase = .idle
            } catch let error as NewsSummaryError {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(error.message(chinese: chinese))
            } catch {
                guard !Task.isCancelled else { return }
                self?.phase = .failed(error.localizedDescription)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        if case .sending = phase { phase = .idle }
    }

    func reset() {
        cancel()
        phase = .idle
    }
}

private struct NewsSummaryPanel: View {
    let chinese: Bool
    let item: NewsItem
    let settings: NewsAISettings
    let controller: NewsSummaryController
    let store: NewsStore
    /// Read at click time: the reader's current selection still shows this row.
    let isSelected: () -> Bool

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(t("Optional AI summary", "可选 AI 摘要"), systemImage: "sparkles").font(.headline)
            switch controller.phase {
            case .idle:
                Text(t("Nothing is sent until you review the request and click Send.", "在你检查请求并点击发送之前，不会发送任何内容。"))
                    .font(.callout).foregroundStyle(.secondary)
                Button(t("Prepare summary request…", "准备摘要请求…")) {
                    controller.prepare(item: item, settings: settings, chinese: chinese)
                }
            case .preview(let request), .sending(let request):
                preview(request)
            case .done(let itemID, let text) where itemID == item.id:
                Text(text).textSelection(.enabled).padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                Text(t("Generated by \(settings.model) from the feed snippet only. It may be inaccurate. The summary is not saved.",
                       "由 \(settings.model) 仅根据订阅摘要生成，可能不准确。摘要不会被保存。"))
                    .font(.caption).foregroundStyle(.secondary)
                Button(t("Clear", "清除")) { controller.reset() }
            case .done:
                Button(t("Prepare summary request…", "准备摘要请求…")) {
                    controller.prepare(item: item, settings: settings, chinese: chinese)
                }
            case .failed(let message):
                Text(message).font(.callout).foregroundStyle(.red)
                Button(t("Back", "返回")) { controller.reset() }
            }
        }
    }

    private func preview(_ request: NewsSummaryRequest) -> some View {
        let sending: Bool = { if case .sending = controller.phase { return true } else { return false } }()
        return VStack(alignment: .leading, spacing: 8) {
            Text(t("This exact request will be sent:", "将发送以下完整请求："))
                .font(.callout.weight(.medium))
            Text("POST \(request.endpoint.absoluteString)\nContent-Type: application/json\nAuthorization: Bearer •••• " + t("(key from Keychain)", "（钥匙串中的密钥）"))
                .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            ScrollView {
                Text(request.bodyPreview)
                    .font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(8)
            }
            .frame(minHeight: 120, maxHeight: 240)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Button(sending ? t("Sending…", "发送中…") : t("Send to \(request.endpoint.host ?? "")", "发送到 \(request.endpoint.host ?? "")")) {
                    guard controller.phase == .preview(request) else { return }
                    guard request.itemID == item.id, isSelected() else { controller.reset(); return }
                    store.sendStorySummary(request, controller: controller, chinese: chinese)
                }
                .buttonStyle(.borderedProminent)
                .disabled(sending)
                Button(t("Cancel", "取消")) { controller.reset() }
            }
        }
    }
}

private struct NewsAISettingsSheet: View {
    let chinese: Bool
    @State var settings: NewsAISettings
    let onSave: (NewsAISettings) -> Void
    @State private var apiKey = ""
    @State private var keyMessage: String?
    @Environment(\.dismiss) private var dismiss

    init(chinese: Bool, settings: NewsAISettings, onSave: @escaping (NewsAISettings) -> Void) {
        self.chinese = chinese
        _settings = State(initialValue: settings)
        self.onSave = onSave
    }

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("AI summary settings", "AI 摘要设置")).font(.title3.weight(.semibold))
            Toggle(t("Enable optional AI summary", "启用可选 AI 摘要"), isOn: $settings.enabled)
            Text(t("Uses an OpenAI-compatible chat/completions HTTPS endpoint with your own API key. Only the selected story's title, source, date and feed snippet are sent, after you review and click Send. There is no automatic fallback.",
                   "使用兼容 OpenAI 的 chat/completions HTTPS 接口和你自己的 API 密钥。只有在你检查并点击发送后，才会发送所选新闻的标题、来源、日期和订阅摘要。不会自动切换到其他服务。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Form {
                TextField(t("Endpoint", "接口地址"), text: $settings.endpoint)
                TextField(t("Model", "模型"), text: $settings.model)
                SecureField(t("API key", "API 密钥"), text: $apiKey)
            }
            HStack {
                Button(t("Save key to Keychain", "保存密钥到钥匙串")) {
                    do {
                        try Vault.save(apiKey.trimmingCharacters(in: .whitespacesAndNewlines), for: NewsAISettings.account(for: NewsAISettings.validatedEndpoint(settings.endpoint)))
                        apiKey = ""
                        keyMessage = t("Key saved.", "密钥已保存。")
                    } catch {
                        keyMessage = error.localizedDescription
                    }
                }
                .disabled(apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                Button(t("Remove saved key", "删除已保存密钥"), role: .destructive) {
                    do {
                        try Vault.save(nil, for: NewsAISettings.account(for: NewsAISettings.validatedEndpoint(settings.endpoint)))
                        keyMessage = t("Key removed.", "密钥已删除。")
                    } catch {
                        keyMessage = error.localizedDescription
                    }
                }
            }
            if let keyMessage { Text(keyMessage).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Spacer()
                Button(t("Cancel", "取消")) { dismiss() }
                Button(t("Done", "完成")) {
                    guard !settings.enabled || (try? NewsAISettings.validatedEndpoint(settings.endpoint)) != nil else {
                        keyMessage = t("Use HTTPS without query parameters or embedded credentials.", "请使用无查询参数和凭据的 HTTPS 地址。")
                        return
                    }
                    if !settings.enabled, (try? NewsAISettings.validatedEndpoint(settings.endpoint)) == nil {
                        settings.endpoint = NewsAISettings().endpoint
                    }
                    onSave(settings)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 520)
    }
}
