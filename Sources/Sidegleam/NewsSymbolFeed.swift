import SwiftUI

/// One subscription built from a public RSS address the user supplies with a single `{symbol}` placeholder.
/// Sidegleam ships no provider template. Only the chosen code is substituted; no other watchlist data is read.
struct NewsSymbolFeed: Equatable {
    static let placeholder = "{symbol}"
    let symbol: String
    let url: URL
    var host: String { url.host ?? "" }

    /// Uppercased public code such as `ABC`, `0700.HK`, `BRK-B`, `^GSPC` or `GC=F`; nil otherwise.
    static func symbol(_ raw: String) -> String? {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return value.range(of: #"^\^?[A-Z0-9][A-Z0-9.=\-]{0,15}$"#, options: .regularExpression) == nil ? nil : value
    }

    /// Watchlist codes the template accepts, in watchlist order without duplicates. Units, costs and dates are never read.
    static func choices(_ positions: [Position]) -> [String] {
        var seen = Set<String>()
        return positions.compactMap { symbol($0.symbol) }.filter { seen.insert($0).inserted }
    }

    init(template: String, symbol raw: String) throws {
        let parts = template.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: Self.placeholder)
        // The placeholder must follow the host, so every code reaches the same recipient.
        guard parts.count == 2, parts[0].lowercased().hasPrefix("https://"),
              parts[0].dropFirst(8).contains(where: { $0 == "/" || $0 == "?" }) else { throw NewsFeedError.template }
        guard let symbol = Self.symbol(raw) else { throw NewsFeedError.symbol }
        let encoded = symbol.addingPercentEncoding(withAllowedCharacters: CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")) ?? symbol
        self.symbol = symbol
        url = try NewsSource.validatedFeedURL(parts[0] + encoded + parts[1])
    }

    /// One feed per distinct address for `codes` in order, split into new addresses and those already in `subscribed`.
    /// Throws the first template or code error, so a batch is offered only when every code is valid.
    static func batch(template: String, codes: [String], subscribed: Set<String>) throws -> (new: [NewsSymbolFeed], existing: [NewsSymbolFeed]) {
        var seen = Set<String>()
        let feeds = try codes.map { try NewsSymbolFeed(template: template, symbol: $0) }.filter { seen.insert($0.url.absoluteString).inserted }
        return (feeds.filter { !subscribed.contains($0.url.absoluteString) }, feeds.filter { subscribed.contains($0.url.absoluteString) })
    }
}

/// Builds symbol subscriptions from one template: a typed code and/or checked watchlist codes, reviewed together.
/// Subscribing stores every new address with one write through the store; nothing is fetched.
struct NewsSymbolFeedSheet: View {
    let chinese: Bool
    let choices: [String]
    /// Addresses already subscribed; only used to skip and label duplicates.
    let subscribed: Set<String>
    let autoRefresh: Bool
    /// Session memory owned by the News page; never written to disk and empty on first use.
    @Binding var template: String
    /// Saves all new addresses at once; throws when the batch was not saved.
    let subscribe: ([URL]) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var symbol = ""
    /// Checked watchlist codes; none on open.
    @State private var picked: Set<String> = []
    @State private var failure: String?

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    /// The typed code first, then checked watchlist codes in watchlist order.
    private var codes: [String] {
        let typed = symbol.trimmingCharacters(in: .whitespaces)
        return (typed.isEmpty ? [] : [typed]) + choices.filter(picked.contains)
    }

    private var draft: Result<(new: [NewsSymbolFeed], existing: [NewsSymbolFeed]), NewsFeedError>? {
        guard !template.trimmingCharacters(in: .whitespaces).isEmpty, !codes.isEmpty else { return nil }
        do { return .success(try NewsSymbolFeed.batch(template: template, codes: codes, subscribed: subscribed)) }
        catch { return .failure(error as? NewsFeedError ?? .invalidAddress) }
    }

    var body: some View {
        let draft = self.draft
        let ready = (try? draft?.get())?.new ?? []
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(t("Symbol news feed", "个股新闻订阅")).font(.headline)
                    Text(t("Use a public RSS or Atom feed you have permission to read. Replace the code in its address with {symbol}.",
                           "请使用获准阅读的公开 RSS 或 Atom 订阅，将地址中的代码替换为 {symbol}。"))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    TextField("https://news.example/rss?s={symbol}", text: $template)
                        .textFieldStyle(.roundedBorder)
                    TextField(t("Code, e.g. ABC", "代码，例如 ABC"), text: $symbol)
                        .textFieldStyle(.roundedBorder)
                    if !choices.isEmpty { watchlist }
                    if case .success(let batch) = draft {
                        preview(new: batch.new, existing: batch.existing)
                    } else if draft == nil {
                        Text(t("Type a code or check watchlist codes. Nothing is sent until you refresh.", "请输入代码或勾选自选代码。刷新前不会发送任何内容。"))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .padding(20).frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            // Pinned so the recipient, refresh state and errors stay visible above a long list of codes and addresses.
            HStack(spacing: 8) {
                Group {
                    if let failure {
                        Text(failure).foregroundStyle(.red).lineLimit(2).help(failure)
                    } else if case .failure(let error) = draft {
                        let message = error.message(chinese: chinese)
                        Text(message).foregroundStyle(.red).lineLimit(2).help(message)
                    } else if let host = ready.first?.host {
                        let line = t("Recipient: ", "接收方：") + host + " · "
                            + (autoRefresh ? t("Auto-refresh on", "定时刷新已开启") : t("Auto-refresh off", "定时刷新未开启"))
                        Text(line).lineLimit(1).truncationMode(.middle).help(line)
                    }
                }
                .font(.caption)
                Spacer(minLength: 8)
                Button(t("Cancel", "取消"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction).fixedSize()
                Button(ready.count > 1 ? t("Subscribe \(ready.count)", "订阅 \(ready.count) 个") : t("Subscribe", "订阅")) {
                    do { try subscribe(ready.map(\.url)); dismiss() }
                    catch { failure = (error as? NewsFeedError)?.message(chinese: chinese) ?? t("Not saved: ", "未保存：") + error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction).disabled(ready.isEmpty).fixedSize()
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
        }
        .onChange(of: codes + [template]) { failure = nil }
        .frame(minWidth: 360, idealWidth: 480, maxWidth: 560, minHeight: 300, idealHeight: 520)
    }

    private var watchlist: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(t("From watchlist", "从自选选择") + " \(picked.count)/\(choices.count)").foregroundStyle(.secondary)
                Spacer()
                Button(t("Select all", "全选")) { picked = Set(choices) }.disabled(picked.count == choices.count)
                Button(t("Deselect all", "取消全选")) { picked = [] }.disabled(picked.isEmpty)
            }
            .font(.caption).buttonStyle(.link)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 100), alignment: .leading)], alignment: .leading, spacing: 4) {
                ForEach(choices, id: \.self) { code in
                    Toggle(isOn: Binding(get: { picked.contains(code) },
                                         set: { if $0 { picked.insert(code) } else { picked.remove(code) } })) {
                        Text(verbatim: code).lineLimit(1)
                    }
                    .toggleStyle(.checkbox)
                }
            }
        }
    }

    private func preview(new: [NewsSymbolFeed], existing: [NewsSymbolFeed]) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Text(t("Recipient: ", "接收方：") + ((new + existing).first?.host ?? "")).bold()
                if new.isEmpty {
                    Text(t("All selected addresses are already subscribed.", "所选地址均已订阅。"))
                } else {
                    Text(t("To subscribe (\(new.count)): ", "即将订阅（\(new.count) 个）：") + new.map(\.symbol).joined(separator: ", "))
                }
                if !existing.isEmpty {
                    Text(t("Already subscribed, skipped (\(existing.count)): ", "已订阅，将跳过（\(existing.count) 个）：") + existing.map(\.symbol).joined(separator: ", "))
                        .foregroundStyle(.secondary)
                }
                if !new.isEmpty {
                    Text(verbatim: new.map(\.url.absoluteString).joined(separator: "\n")).font(.caption.monospaced()).textSelection(.enabled)
                    Text(t("Each refresh requests every address above, \(new.count) more in total. Only the chosen codes are added from your watchlist.",
                           "每次刷新会请求上方每个地址，共新增 \(new.count) 个请求。只从自选中填入你选的代码。"))
                    Text(autoRefresh
                         ? t("Scheduled refreshes this session will include these feeds. Automatic ranking stays unchanged.",
                             "本次会话的定时刷新将包含这些订阅。自动排序范围保持不变。")
                         : t("Refresh to fetch stories after subscribing.", "订阅后点击刷新获取报道。"))
                    Text(t("Full addresses are saved locally in plain text. Never include credentials.",
                           "完整地址以明文保存在本机。请勿填写密钥或账号信息。"))
                }
            }
            .font(.caption).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
