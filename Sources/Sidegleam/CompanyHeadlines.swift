import SwiftUI

struct CompanyHeadlines: View {
    let data: CompanySnapshot
    let chinese: Bool
    /// The workspace's own News store for saving ranked events; nil (demos, static previews) shows no star.
    var news: NewsStore? = nil
    @State var expanded: Int? = nil
    @State private var removing: NewsSavedEvents.Entry?
    @State private var notice: String?
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private func dateText(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: chinese ? "zh_CN" : "en_US")))
    }

    private func total(_ event: NewsRankedEvent) -> String {
        t(event.members.count == 1 ? "1 article in all" : "\(event.members.count) articles in all", "共 \(event.members.count) 篇报道")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if data.briefsUnavailable {
                Text(t("Saved briefs unavailable", "无法读取已保存简报")).foregroundStyle(.orange).font(.caption)
            }
            if let news, data.headlines.contains(where: { $0.event != nil }), let failure = news.savedEvents.failure {
                VStack(alignment: .leading, spacing: 4) {
                    Text(failure.label(chinese)).font(.caption).foregroundStyle(.orange)
                    Button(t("Reload saved events", "重新加载收藏事件")) { notice = nil; news.savedEvents.reload() }.controlSize(.small)
                }
            }
            if let notice { Text(notice).font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            ForEach(Array(data.headlines.enumerated()), id: \.offset) { index, group in
                if let first = group.items.first {
                    row(group, first: first, index: index)
                }
            }
        }
        .confirmationDialog(t("Remove saved event?", "移除整组收藏？"), isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible,
            presenting: removing) { entry in
                Button(t("Remove event", "移除事件"), role: .destructive) { remove(entry) }
                Button(t("Cancel", "取消"), role: .cancel) {}
            } message: { entry in
                Text(entry.event.title + " · " + total(entry.event) + t(" · Saved stories and briefs stay.", " · 单篇收藏和简报将保留。"))
            }
    }

    private func save(_ event: NewsRankedEvent) {
        guard let news else { return }
        switch news.saveCompanyEvent(event) {
        case .done: notice = nil
        case .changed: notice = t("This event was updated, expired or removed after the details opened. Reopen the company to save it.",
                                  "打开详情后该事件已更新、过期或删除，请重新打开公司详情后再收藏。")
        // A set failure already shows above with its reload button.
        case .refused: notice = news.savedEvents.failure != nil ? nil : t("Event not saved. Reopen the company and try again.", "事件未收藏，请重新打开公司详情后重试。")
        }
    }

    private func remove(_ entry: NewsSavedEvents.Entry) {
        guard let news else { return }
        switch news.removeCompanyEvent(entry) {
        case .done: notice = nil
        case .changed: notice = t("Saved events changed elsewhere. Reopen the company before removing.", "收藏事件已在别处更改，请重新打开公司详情后再移除。")
        case .refused: notice = news.savedEvents.failure != nil ? nil : t("Saved event not removed.", "收藏事件未移除。")
        }
    }

    @ViewBuilder private func source(_ item: NewsItem) -> some View {
        if let url = item.openableURL { Link(item.title, destination: url) } else { Text(item.title) }
        if data.archivedMembers.contains(NewsRankedMember(item: item)) {
            Label(t("Ranking snapshot · No matching cached article", "排序时快照 · 当前缓存无匹配稿件"), systemImage: "clock.arrow.circlepath")
                .font(.caption).foregroundStyle(.secondary)
        }
        Text(item.sourceTitle + " · " + (item.published.map(dateText) ?? "—"))
            .font(.caption).foregroundStyle(.secondary)
    }

    @ViewBuilder private func eventHeader(_ event: NewsRankedEvent, group: CompanySnapshot.HeadlineGroup, first: NewsItem) -> some View {
        let title = Text(event.title).font(.headline)
        let meta = Text([event.importance.label(chinese: chinese), first.published.map(dateText) ?? "—",
                         String(group.items.count) + t(group.items.count == 1 ? " article" : " articles", " 篇报道")].joined(separator: " · "))
            .font(.caption).foregroundStyle(.secondary)
        // An unreadable archive hides the star; the reload notice above replaces it.
        if let news, news.savedEvents.failure != .invalid {
            NewsEventActionRow(chinese: chinese, spacing: 6, selected: false,
                               saved: NewsEventQuickAction.saved(event, entry: news.savedEvents.entry(event.id)), source: nil,
                               saveLabel: t("Save the whole event · ", "收藏整个事件 · ") + total(event)
                                   + t(" with source titles and links, not only this company's", "的来源标题和链接，不只本公司相关"),
                               save: { save(event) }, remove: { removing = $0 }) { title } meta: { meta }
        } else {
            title
            meta
        }
    }

    private func row(_ group: CompanySnapshot.HeadlineGroup, first: NewsItem, index: Int) -> some View {
        let open = expanded == index
        let ranked = group.event != nil
        let prompt = group.brief != nil ? t("Saved brief and coverage", "已保存简报与报道")
            : ranked ? t("View coverage", "查看报道") : t("Feed excerpt", "订阅摘要")
        return VStack(alignment: .leading, spacing: 6) {
            if let event = group.event { eventHeader(event, group: group, first: first) } else { source(first) }
            if ranked || !first.snippet.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button { expanded = open ? nil : index } label: {
                    Label(open ? t("Collapse", "收起") : prompt, systemImage: open ? "chevron.up" : "chevron.down")
                }.buttonStyle(.link).accessibilityHint(group.event?.title ?? first.title)
                if open {
                    if let entry = group.brief {
                        Text(t("Saved · ", "保存于 · ") + dateText(entry.savedAt)).font(.caption).foregroundStyle(.secondary)
                        SavedNewsBriefText(entry: entry, chinese: chinese)
                    }
                    ForEach(Array(group.items.enumerated()), id: \.offset) { _, item in
                        if ranked { Divider(); source(item) }
                        let snippet = item.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
                        if group.brief == nil && !snippet.isEmpty { Text(verbatim: snippet).textSelection(.enabled) }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
