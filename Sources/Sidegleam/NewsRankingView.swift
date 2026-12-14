import SwiftUI

/// Batch AI ranking column: explicit prepare → review exact request → Send, then ranked events and the journal.
/// Manual requests use exact previews. A separate scoped session can rank new arrivals.
struct NewsRankingPanel: View {
    let chinese: Bool
    let store: NewsStore
    @Binding var selectedID: String?
    let openCompany: ((String) -> Void)?
    let bookmark: (NewsRankedMember) -> Void
    let removeEvent: (NewsSavedEvents.Entry) -> Void
    let overview: NewsSummaryController
    @State private var includeSnippets = false
    @State private var windowed = false
    @State private var confirming: NewsRankRequest?
    @State private var unavailable = false
    @State private var alternateEntry: String?
    @State private var alternateModel = ""
    let days: [NewsSelection.Day]
    let market: NewsMarket
    let headingDate: Date
    let now: Date
    @Binding var expandedDays: Set<Date>
    let filter: NewsSelection
    var chart: NewsChartLinks? = nil

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let input = NewsOverview(events: store.rankedEvents, settings: store.aiSettings, chinese: chinese, now: now,
                                 includeSnippets: includeSnippets, cached: { store.item(id: $0) })
        VStack(alignment: .leading, spacing: 0) {
            controls.padding(12)
            if !filter.filtering, !days.isEmpty {
                let count = NewsSelection.recentCount(days, at: now)
                Label(t("Ranked in 24h · high + medium · \(count)", "近 24 小时新入流 · 重要及一般 · \(count)"), systemImage: "clock")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.bottom, 8)
            }
            Divider()
            List(selection: $selectedID) {
                if !filter.filtering, !input.events.isEmpty || store.overviewArchive.entries.contains(where: { Calendar.current.isDate($0.savedAt, inSameDayAs: now) }) {
                    NewsOverviewPanel(input: input, store: store, selectedID: $selectedID, controller: overview, includeSnippets: $includeSnippets, now: now)
                }
                if days.isEmpty {
                    Text(store.rankedEvents.isEmpty ? t("No ranked events yet.", "还没有排序事件。") : t("No matching events", "暂无匹配事件"))
                        .font(.callout).foregroundStyle(.secondary)
                }
                ForEach(days) { day in
                    Section {
                        ForEach(day.visible) { event in eventRow(event) }
                        if day.lowCount > 0 {
                            Button {
                                if day.expanded { expandedDays.remove(day.id) }
                                else { expandedDays.insert(day.id) }
                            } label: {
                                Label((day.expanded ? t("Hide low priority", "收起低优先级") : t("Show low priority", "展开低优先级")) + " · " + String(day.lowCount),
                                      systemImage: day.expanded ? "chevron.up" : "chevron.down")
                            }.buttonStyle(.plain).foregroundStyle(.secondary).font(.callout)
                        }
                    } header: {
                        Text(t("Ranked · ", "入流 · ") + day.label(chinese: chinese, now: headingDate) + " · " + String(day.visible.count) + " / " + String(day.total))
                    }
                }
                if !store.rankJournal.isEmpty {
                    Section(t("Journal", "日志")) {
                        let scope = store.retryScope
                        ForEach(store.rankJournal) { entry in journalRow(entry, scope: scope) }
                    }
                }
            }
        }
        .onChange(of: input) { overview.reset() }
        .onChange(of: store.aiSettings) { includeSnippets = false }
    }

    private func eventRow(_ event: NewsRankedEvent) -> some View {
        let sources = NewsEventSources(event, chinese: chinese)
        return NewsEventActionRow(chinese: chinese, spacing: 3, selected: selectedID == event.id,
                                  saved: NewsEventQuickAction.saved(event, entry: store.savedEvents.entry(event.id)),
                                  source: NewsEventQuickAction.firstSource(event),
                                  save: { store.saveEvent(event) }, remove: removeEvent) {
            NewsEventHeader(event: event, sources: sources, filter: filter, market: market, now: now, chinese: chinese, openCompany: openCompany)
        } meta: {
            HStack(spacing: 6) {
                if NewsSelection.fresh(event, at: now) {
                    Text(t("Newly ranked", "新入流")).fontWeight(.semibold).foregroundStyle(Color.accentColor)
                }
                let count = event.members.count
                Text(t(count == 1 ? "1 story" : "\(count) stories", "\(count) 条新闻"))
                let publication = event.publication
                let sameDay = Calendar.current.isDate(event.time, inSameDayAs: event.rankedAt)
                let clock = event.time.formatted(Date.FormatStyle(date: sameDay ? .omitted : .numeric, time: .shortened, locale: Locale(identifier: chinese ? "zh_CN" : "en_US")))
                if publication.inconsistent {
                    Label(t("After ranking", "晚于入流"), systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).help(publication.label(chinese: chinese))
                } else {
                    Text((publication.latest != nil ? t("Latest ", "最新发布 ") : t("Ranked ", "入流 ")) + clock)
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            .help(t("Ranked at ", "入流时间 ") + event.rankedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: chinese ? "zh_CN" : "en_US"))))
        }
        .padding(.vertical, 2).tag(event.id)
        .help(sources.headlines)
        .contextMenu {
            NewsCompanyLinks(chinese: chinese, symbols: NewsCompany.symbols(event), open: openCompany, names: filter.names, menu: true, chart: chart)
            if let entry = store.savedEvents.entry(event.id) {
                if entry.matches(event) {
                    Button(t("Remove saved event…", "移除收藏事件…")) { removeEvent(entry) }
                }
            } else {
                Button(t("Save event", "收藏事件")) { store.saveEvent(event) }
            }
            NewsActions.copyButton(event.title, chinese: chinese)
            ForEach(event.members, id: \.itemID) { member in
                Menu(member.sourceTitle + " · " + String(member.title.prefix(60))) {
                    NewsActions(chinese: chinese, title: member.title,
                                url: member.link.flatMap { URL(string: $0) }.flatMap(NewsView.webURL),
                                saved: store.savedItem(member) != nil) { bookmark(member) }
                }
            }
        }
        .opacity(event.importance == .low ? 0.75 : 1)
    }

    @ViewBuilder
    private var controls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t("\(store.pendingRankCount) stories not ranked yet", "\(store.pendingRankCount) 条新闻尚未排序"))
                .font(.callout.weight(.medium))
            if !store.aiSettings.enabled {
                Text(t("Turn on News AI to rank stories in batches.", "请先开启新闻 AI 再批量排序。"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if store.rankingSession != nil {
                Button(t("Stop automatic ranking", "停止自动排序")) { store.stopRankingSession() }
            } else if store.aiSettings.enabled {
                Toggle(t("Preview after refresh · local only", "刷新后准备预览 · 仅本机"), isOn: Binding(
                    get: { store.previewLanguage != nil },
                    set: { store.setRefreshPreview($0, chinese: chinese) }
                ))
                .help(t("This session only. Uses per-feed windows for successfully refreshed feeds. You still review and send.",
                        "仅本次会话。按来源时间窗口筛选本轮刷新成功的订阅，发送仍需确认。"))
            }
            switch store.rankPhase {
            case .idle, .done, .failed:
                if case .failed(let message) = store.rankPhase {
                    Text(message).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
                    Button(t("Dismiss", "关闭提示")) { store.dismissRanking() }.buttonStyle(.link)
                }
                if case .done(let events, let stories) = store.rankPhase {
                    Text(t("Applied \(events) events from \(stories) stories.", "已从 \(stories) 条新闻生成 \(events) 个事件。"))
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text(t("Up to 60 stories (15 per source) are sent: title, source, date and up to 300 characters of snippet. Links and saved items are never sent.",
                       "最多发送 60 条（每个订阅源 15 条）：标题、来源、日期和最多 300 字摘要。不会发送链接和收藏。"))
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Toggle(t("Use per-feed windows", "按来源时间窗口筛选"), isOn: $windowed)
                    .help(t("First fetch 6h, late arrivals 2h, recovery up to 24h. Keep eligible stories for 7 days.", "首次回看 6 小时，迟到宽限 2 小时，恢复最多回看 24 小时。符合条件的稿件保留 7 天。"))
                let count = store.rankingBatch(windowed: windowed).count
                Button(t("Prepare ranking · \(count) stories…", "准备排序 · \(count) 条…")) {
                    store.prepareRanking(chinese: chinese, windowed: windowed)
                }
                .disabled(!store.aiSettings.enabled || count == 0 || store.rankingSession != nil)
            case .preview(let request), .sending(let request):
                preview(request)
            }
        }
    }

    private func preview(_ request: NewsRankRequest) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t("This exact request with \(request.members.count) stories will be sent:", "将发送以下包含 \(request.members.count) 条新闻的完整请求："))
                .font(.caption.weight(.medium))
            if request.model != store.aiSettings.model.trimmingCharacters(in: .whitespacesAndNewlines) {
                Text(t("This batch only · \(request.model) · A retry may incur another charge.", "仅本批 · \(request.model) · 重试可能再次计费。"))
                    .font(.caption.bold()).foregroundStyle(.orange)
            }
            Text("POST \(request.endpoint.absoluteString)\nAuthorization: Bearer •••• " + t("(key from Keychain)", "（钥匙串中的密钥）"))
                .font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
            ScrollView {
                Text(request.bodyPreview)
                    .font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(6)
            }
            .frame(minHeight: 100, maxHeight: 200)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
            HStack {
                Button(store.isRanking ? t("Sending…", "发送中…") : t("Send to \(request.endpoint.host ?? "")", "发送到 \(request.endpoint.host ?? "")")) {
                    store.sendRanking(request, chinese: chinese)
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.isRanking || store.deferredRanking != nil)
                Button(t("Cancel", "取消")) { store.cancelRanking() }
            }
            if let plan = store.deferredRanking {
                Text(t("Waiting for next refresh · expires ", "等待下一次刷新 · 到期时间 ") + plan.deadline.formatted(date: .omitted, time: .standard))
                    .font(.caption).foregroundStyle(.orange)
            } else if !store.isRanking, request.model == store.aiSettings.model.trimmingCharacters(in: .whitespacesAndNewlines) {
                Button(t("Send once after next refresh…", "下次刷新后发送一次…")) { confirming = request }
                    .disabled(store.isRefreshing)
                    .confirmationDialog(t("Authorize one model request?", "授权一次模型请求？"), isPresented: Binding(
                        get: { confirming != nil }, set: { if !$0 { confirming = nil } }
                    ), titleVisibility: .visible, presenting: confirming) { reviewed in
                        Button(t("Authorize once", "仅授权一次")) { unavailable = !store.deferRanking(reviewed, chinese: chinese) }
                        Button(t("Cancel", "取消"), role: .cancel) {}
                    } message: { reviewed in
                        Text(t("Within 1 hour, the next manual or scheduled refresh must verify every story. Only this reviewed request may be sent to ", "一小时内，下次手动或定时刷新须核实全部报道。仅发送已预览的请求至 ") + reviewed.endpoint.absoluteString + t(". Fees may apply. Leaving News cancels.", "。可能产生费用。离开新闻页即撤销。"))
                    }
                if unavailable { Text(t("Only current, unchanged feed stories qualify. Preview again.", "仅限仍在订阅中且未变化的报道，请重新预览。")).font(.caption).foregroundStyle(.red) }
            }
        }
    }

    private func journalRow(_ entry: NewsRankJournalEntry, scope: NewsStore.RetryScope) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(entry.createdAt.formatted(date: .abbreviated, time: .shortened) + " · \(entry.model) · " + t("\(entry.members.count) stories", "\(entry.members.count) 条"))
                .font(.caption)
            if !entry.endpointHost.isEmpty {
                Text(verbatim: entry.endpointHost).font(.caption.monospaced()).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if statusIsProblem(entry.status) {
                switch entry.delivery {
                case .unsent:
                    Text(t("Not sent to the model.", "未向模型发送。"))
                        .font(.caption).foregroundStyle(.secondary)
                case .attempted:
                    Text(t("Send attempted. Check usage before retrying to avoid duplicate charges.", "已尝试发送，重试前请核对用量，避免重复计费。"))
                        .font(.caption).foregroundStyle(.orange)
                case .unknown:
                    Text(t("Delivery unknown. Check usage before retrying.", "发送状态未知，重试前请核对用量。"))
                        .font(.caption).foregroundStyle(.orange)
                case .replied:
                    Text(t("Reply saved. Replay is local. Sending again may incur another charge.", "回复已保存，可在本机重放。重新发送可能再次计费。"))
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            HStack(spacing: 8) {
                Text(statusText(entry.status)).font(.caption2).foregroundStyle(statusIsProblem(entry.status) ? .red : .secondary)
                    .lineLimit(2)
                Spacer(minLength: 0)
                if entry.reply != nil, !isApplied(entry.status) {
                    Button(t("Replay", "重放")) { store.replay(entry.id, chinese: chinese) }
                        .disabled(store.isRanking)
                        .buttonStyle(.link).font(.caption)
                        .help(t("Validate the stored reply again without sending anything.", "重新校验已保存的回复，不发送任何内容。"))
                }
                if statusIsProblem(entry.status) {
                    let count = scope.matching(entry.members).count
                    Button(t("Retry \(count)/\(entry.members.count)…", "重试 \(count)/\(entry.members.count)…")) { store.prepareRetry(entry.id, chinese: chinese) }
                        .buttonStyle(.link).font(.caption).disabled(count == 0 || store.isRanking || !store.aiSettings.enabled || store.rankingSession != nil)
                        .help(t("Preview matching pending stories only. Changed, missing and processed stories are excluded.", "仅预览仍匹配的待处理报道。已变化、缺失或已处理的报道会跳过。"))
                }
            }
            if statusIsProblem(entry.status), !scope.matching(entry.members).isEmpty,
               store.aiSettings.enabled, store.rankingSession == nil, store.deferredRanking == nil, !store.isRanking {
                if alternateEntry == entry.id {
                    let model = alternateModel.trimmingCharacters(in: .whitespacesAndNewlines)
                    Text(t("One batch at the current endpoint. Review fees before sending.", "仅本批使用当前端点，发送前请确认费用。"))
                        .font(.caption).foregroundStyle(.secondary)
                    Text(verbatim: store.aiSettings.endpoint).font(.caption.monospaced()).textSelection(.enabled)
                    HStack {
                        TextField(t("Other model ID", "其他模型 ID"), text: $alternateModel)
                        Button(t("Preview", "预览")) {
                            store.prepareAlternateRetry(entry.id, model: model, chinese: chinese)
                            alternateEntry = nil
                        }.disabled(model.isEmpty || model == entry.model || model.utf8.count > 256 || model.rangeOfCharacter(from: .controlCharacters) != nil)
                        Button(t("Cancel", "取消")) { alternateEntry = nil }
                    }
                } else {
                    Button(t("Retry with another model…", "换模型重试…")) {
                        alternateEntry = entry.id
                        alternateModel = ""
                    }.buttonStyle(.link).font(.caption)
                }
            }
        }
    }

    private func isApplied(_ status: NewsRankStatus) -> Bool {
        if case .applied = status { return true } else { return false }
    }

    private func statusIsProblem(_ status: NewsRankStatus) -> Bool {
        switch status {
        case .rejected, .failed: true
        default: false
        }
    }

    private func statusText(_ status: NewsRankStatus) -> String {
        switch status {
        case .sending: t("Sending", "发送中")
        case .received: t("Reply stored, not applied", "已保存回复，未应用")
        case .applied(let events): t("Applied: \(events) events", "已应用：\(events) 个事件")
        case .rejected(let reason): t("Rejected, stories kept pending: ", "已拒绝，新闻保持待排序：") + reason
        case .failed(let reason): t("Failed, stories kept pending: ", "失败，新闻保持待排序：") + reason
        }
    }

}

struct NewsEventHeader: View {
    let event: NewsRankedEvent
    let sources: NewsEventSources
    let filter: NewsSelection
    let market: NewsMarket
    let now: Date
    let chinese: Bool
    let openCompany: ((String) -> Void)?

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    @ViewBuilder var body: some View {
        HStack(spacing: 6) {
            if filter.held(event) {
                Image(systemName: "briefcase.fill").foregroundStyle(Color.accentColor)
                    .accessibilityLabel(t("Holding", "涉及持仓"))
            }
            Text(event.importance.label(chinese: chinese))
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(importanceColor(event.importance).opacity(0.18), in: Capsule())
            Text(event.title).font(.body.weight(.medium)).lineLimit(2)
        }
        NewsTickerLine(symbols: NewsCompany.symbols(event), market: market, now: now, chinese: chinese, open: openCompany, names: filter.names)
        if !sources.names.isEmpty {
            HStack(spacing: 5) {
                Text(sources.compact).lineLimit(1)
                if sources.remaining > 0 { Text("+\(sources.remaining)").fixedSize() }
            }
            .font(.caption).foregroundStyle(.secondary)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(t("Sources: ", "来源：") + sources.names.joined(separator: chinese ? "、" : ", "))
        }
    }

    private func importanceColor(_ importance: NewsImportance) -> Color {
        switch importance {
        case .high: .red
        case .medium: .orange
        case .low: .gray
        }
    }
}
