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
}

/// Builds one symbol subscription. Subscribing only stores the address through the ordinary Add path; nothing is fetched.
struct NewsSymbolFeedSheet: View {
    let chinese: Bool
    let choices: [String]
    let autoRefresh: Bool
    /// Session memory owned by the News page; never written to disk and empty on first use.
    @Binding var template: String
    let subscribe: (URL) throws -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var symbol = ""
    @State private var failure: String?

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private var draft: Result<NewsSymbolFeed, NewsFeedError>? {
        guard !template.trimmingCharacters(in: .whitespaces).isEmpty, !symbol.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        do { return .success(try NewsSymbolFeed(template: template, symbol: symbol)) }
        catch { return .failure(error as? NewsFeedError ?? .invalidAddress) }
    }

    var body: some View {
        let feed = try? draft?.get()
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Symbol news feed", "个股新闻订阅")).font(.headline)
            Text(t("Use a public RSS or Atom feed you have permission to read. Replace the code in its address with {symbol}.",
                   "请使用获准阅读的公开 RSS 或 Atom 订阅，将地址中的代码替换为 {symbol}。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("https://news.example/rss?s={symbol}", text: $template)
                .textFieldStyle(.roundedBorder)
            HStack(spacing: 6) {
                TextField(t("Code, e.g. ABC", "代码，例如 ABC"), text: $symbol)
                    .textFieldStyle(.roundedBorder)
                if !choices.isEmpty {
                    Menu(t("From watchlist", "从自选选择")) {
                        ForEach(choices, id: \.self) { code in Button(code) { symbol = code } }
                    }.fixedSize()
                }
            }
            switch draft {
            case .success(let feed): preview(feed)
            case .failure(let error): Text(error.message(chinese: chinese)).font(.caption).foregroundStyle(.red)
            case nil: Text(t("Choose one code. Nothing is sent until you refresh.", "请选择一个代码。刷新前不会发送任何内容。"))
                .font(.caption).foregroundStyle(.secondary)
            }
            if let failure { Text(failure).font(.caption).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button(t("Cancel", "取消"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(t("Subscribe", "订阅")) {
                    guard let feed else { return }
                    do { try subscribe(feed.url); dismiss() }
                    catch { failure = (error as? NewsFeedError)?.message(chinese: chinese) ?? error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction).disabled(feed == nil)
            }
        }
        .padding(20).frame(width: 480)
    }

    private func preview(_ feed: NewsSymbolFeed) -> some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                Text(t("Recipient: ", "接收方：") + feed.host).bold()
                Text(verbatim: feed.url.absoluteString).font(.caption.monospaced()).textSelection(.enabled)
                Text(t("Each refresh requests the address above. Only the selected code is added from your watchlist.",
                       "每次刷新会请求上方地址。只从自选中填入你选的代码。"))
                Text(autoRefresh
                     ? t("Scheduled refreshes will include this feed. Automatic ranking stays unchanged.",
                         "本次会话的定时刷新将包含此订阅。自动排序范围保持不变。")
                     : t("Refresh to fetch stories after subscribing.", "订阅后点击刷新获取报道。"))
                Text(t("The full address is saved locally in plain text. Never include credentials.",
                       "完整地址以明文保存在本机。请勿填写密钥或账号信息。"))
            }
            .font(.caption).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
