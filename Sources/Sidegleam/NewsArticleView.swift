import SwiftUI

struct NewsArticleView: View {
    let event: NewsRankedEvent
    let chinese: Bool
    @Binding var selection: NewsArticleSelection
    @Environment(\.dismiss) private var dismiss
    var client: WebClient
    @State var selected = ""
    @State var publisher = false
    @State private var loading: Task<Void, Never>?
    @State private var html = false
    @State private var raw = ""
    @State private var preview: NewsArticle?
    @State private var failed = false
    @State private var showBatch = false
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private func reset() {
        loading?.cancel()
        loading = nil
        preview = nil
        failed = false
    }
    private var target: NewsArticleFetch? {
        event.members.first { $0.itemID == selected }.flatMap(NewsArticleFetch.init)
    }
    private var blocked: Bool {
        selected.isEmpty || selection.items[selected] != nil || selection.items.count >= 3 || selection.count > 3800
    }
    @ViewBuilder private var publisherControls: some View {
        if let target {
            Text(verbatim: target.url.absoluteString).textSelection(.enabled).font(.callout.monospaced())
            Text(t("This site receives a direct request and your IP address. No model request is sent.", "此网站将收到访问请求和你的 IP 地址。此步骤不会调用模型。")).font(.caption)
            if loading != nil {
                Button(t("Cancel", "取消")) { reset() }
            } else {
                Button(t("Fetch once", "读取一次")) {
                    reset()
                    loading = Task {
                        let result = try? await target.read(client: client)
                        guard !Task.isCancelled, self.target == target, publisher else { return }
                        loading = nil
                        preview = result
                        failed = result == nil
                    }
                }.disabled(blocked)
            }
        } else {
            Text(t("Select a story with a direct HTTPS link without query parameters. You can also paste text.", "请选择含直接 HTTPS 链接且无查询参数的报道，或改用粘贴。"))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(t("Article excerpts", "报道摘录")).font(.title2.bold())
                    Spacer()
                    Button(t("Done", "完成")) { dismiss() }.keyboardShortcut(.cancelAction)
                }
                Text(t("Use only trusted sources and text you may share. Attached text will appear in the next brief request for review.", "请只使用可信来源和获准分享的内容。附加后会纳入下一次简报请求供核对。"))
                Text("\(selection.items.count) / 3 · \(selection.count) / 4000").font(.caption.monospacedDigit())
                ForEach(event.members.prefix(60).filter { selection.items[$0.itemID] != nil }, id: \.itemID) { member in
                    HStack {
                        Text(member.title).lineLimit(1)
                        Spacer()
                        Button(t("Remove", "移除")) { selection.remove(member.itemID); reset() }
                    }
                }
                if NewsArticleBatch(event, selection: selection).rows.count > 1 {
                    Button(t("Review multiple websites…", "核对多个网站…")) { reset(); showBatch = true }
                }
                Picker(t("Story", "报道"), selection: $selected) {
                    Text(t("Select a story", "选择报道")).tag("")
                    ForEach(event.members.prefix(60), id: \.itemID) { member in
                        Text(member.sourceTitle + " · " + member.title).tag(member.itemID)
                    }
                }
                Picker(t("Input", "输入"), selection: $publisher) {
                    Text(t("Paste", "粘贴")).tag(false)
                    Text(t("Publisher website", "发布方网站")).tag(true)
                }.pickerStyle(.segmented)
                if publisher {
                    publisherControls
                } else {
                    Picker(t("Format", "格式"), selection: $html) {
                        Text(t("Plain text", "纯文本")).tag(false)
                        Text("HTML").tag(true)
                    }.pickerStyle(.segmented)
                    TextEditor(text: $raw).frame(height: 100).border(.secondary)
                    Button(t("Extract locally", "本机提取")) {
                        preview = NewsArticle.extract(raw, html: html)
                        failed = preview == nil
                    }.disabled(blocked || raw.isEmpty)
                }
                if failed && publisher { Text(t("Could not read usable text. Try pasting instead.", "未能读取可用正文，可改用粘贴。")).foregroundStyle(.orange) }
                if failed && !publisher { Text(t("No usable text. Check the format and size (80+ characters, up to 400 KB).", "未找到可用文字，请核对格式与长度（至少 80 字符，最多 400 KB）。")).foregroundStyle(.orange) }
                if let preview {
                    let text = String(preview.text.prefix(4000 - selection.count))
                    Text((preview.basis == .description ? t("Page description only", "仅网页描述") : t("Extracted text", "提取内容")) + " · " + String(text.count))
                    ScrollView { Text(verbatim: text).textSelection(.enabled) }.frame(height: 90)
                    Button(t("Attach to brief", "附加到简报")) {
                        if selection.attach(preview, to: selected) { raw = ""; selected = ""; reset() }
                    }
                }
                Spacer(minLength: 0)
            }.padding(20)
        }.frame(width: 570, height: 555)
        .sheet(isPresented: $showBatch) {
            NewsArticleBatchView(event: event, chinese: chinese, selection: $selection, client: client)
        }
        .onDisappear { reset() }.onChange(of: publisher) { reset() }
        .onChange(of: raw) { reset() }.onChange(of: html) { reset() }.onChange(of: selected) { reset() }
    }
}
