import SwiftUI

struct CompanyEarnings: View {
    let chinese: Bool
    let data: CompanySnapshot.EarningsState
    /// Opens Earnings on this exact `EarningsEvent.id`. Nil keeps every date static (the calendar's own drawer).
    var open: ((String) -> Void)? = nil
    /// Edits one tracking item: the group's own verdict ID (`Monitoring.verdict`), then the item ID. Nil stays read-only.
    var edit: ((String, String) -> Void)? = nil

    init(chinese: Bool, data: CompanySnapshot, open: ((String) -> Void)? = nil, edit: ((String, String) -> Void)? = nil) {
        self.init(chinese: chinese, state: data.earningsState, open: open, edit: edit)
    }

    init(chinese: Bool, state: CompanySnapshot.EarningsState, open: ((String) -> Void)? = nil, edit: ((String, String) -> Void)? = nil) {
        self.chinese = chinese
        data = state
        self.open = open
        self.edit = edit
    }
    @Environment(\.colorScheme) private var scheme
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let next = data.next {
                LabeledContent(t("Next release", "下次发布")) { link(next.day, event: next) }
            } else if data.forecast == nil && !data.trackedWithoutMonth {
                LabeledContent(t("Next release", "下次发布"), value: "—")
            }
            if let forecast = data.forecast, data.next == nil { monthRow(forecast) }
            if let event = data.next {
                Text([event.fiscalPeriod, (event.dateStatus ?? .unknown).label(chinese)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
                if let release = event.releaseTime, data.call?.id != event.id {
                    Text(release.day + " " + release.time + " · " + release.zone).font(.caption)
                    if let local = release.local(in: .current) {
                        Text(local + " · " + TimeZone.current.identifier).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if data.call?.id != event.id, let note = event.callDateNote(chinese: chinese) {
                    Label(note, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
                }
                revisionSummary(event)
                estimates(event)
                research(data.nextMonitoring, unavailable: data.nextLinkUnavailable, event: event, upcoming: true)
            }
            if let forecast = data.forecast, data.next != nil { monthRow(forecast) }
            if data.trackedWithoutMonth {
                LabeledContent(t("Tracked release", "跟踪中的财报"), value: t("Month unknown", "月份未知"))
                Text(data.next == nil ? t("No release date or reminder yet.", "发布日期未定，暂不触发发布提醒。")
                     : t("Separate forecast · No reminder for this entry", "独立预测 · 此条记录不触发发布提醒"))
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let review = data.releaseReview {
                VStack(alignment: .leading, spacing: 4) {
                    Label(t("Release date no longer valid", "原发布日期已失效"), systemImage: "calendar.badge.exclamationmark")
                        .foregroundStyle(.orange)
                    Text([review.previous.fiscalPeriod, review.previous.day].compactMap { $0 }.joined(separator: " · "))
                        .monospacedDigit()
                    if review.additional > 0 {
                        Text(t("Other stale dates in Earnings · ", "日历中其他待更新日期 · ") + String(review.additional))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if let event = data.call {
                link([t("Next call", "下次电话会"), event.fiscalPeriod].compactMap { $0 }.joined(separator: " · "), event: event).bold()
                if data.releaseReview?.linkedToCall == true {
                    Text(t("Only the release date is stale. The call has its own status.", "原发布日期已失效，会议状态单独记录。"))
                        .font(.caption).foregroundStyle(.secondary)
                } else if !event.hasReleaseDay {
                    Text(t("No valid release day attached", "未关联有效发布日期")).font(.caption).foregroundStyle(.secondary)
                } else if event.id != data.next?.id {
                    Text(t("Linked release · ", "对应发布日 · ") + event.day).font(.caption)
                }
                EarningsTiming(event: event, now: data.now, chinese: chinese, showCountdown: false)
            }
            if let gap = data.awaiting {
                VStack(alignment: .leading, spacing: 4) {
                    Label(t("Scheduled date passed · No result saved here", "计划已过 · 本机未录入结果"), systemImage: "calendar.badge.clock")
                        .foregroundStyle(.orange)
                    link(title(gap), event: gap).monospacedDigit()
                }
            }
            if let last = data.last {
                Divider()
                Text(data.awaiting == nil ? t("Last report", "最近发布") : t("Earlier recorded result", "较早已录入结果")).bold()
                link(title(last), event: last).font(.callout)
                actuals(last)
                revisionSummary(last)
                estimates(last)
                research(data.monitoring, unavailable: data.lastLinkUnavailable, event: last, upcoming: false)
                ForEach(data.recent.dropFirst()) { event in
                    DisclosureGroup(title(event)) {
                        VStack(alignment: .leading, spacing: 8) {
                            actuals(event)
                            estimates(event)
                        }.padding(.vertical, 6)
                    }
                }
            } else if data.awaiting == nil {
                Text(t("No reported results", "暂无已发布业绩")).foregroundStyle(.secondary)
            }
        }
    }

    private func monthRow(_ forecast: CompanySnapshot.MonthForecast) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            LabeledContent(t("Expected month", "预计发布月份"), value: forecast.month)
            if forecast.passed {
                Label(t("Month passed · Review in Earnings", "月份已过 · 请在财报日历中核对"), systemImage: "clock.badge.exclamationmark")
                    .font(.caption).foregroundStyle(.orange)
            } else {
                Text(data.next == nil ? t("Release day unknown", "具体发布日期未定")
                     : t("Separate forecast · Not linked to the dated release", "单独记录的月份 · 未与具体发布日期关联"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func title(_ e: EarningsEvent) -> String {
        [e.fiscalPeriod, e.day].compactMap { $0 }.joined(separator: " · ")
    }

    /// One block for both reports: the group's tracking items, editable on its own verdict, or why a chosen link shows none.
    @ViewBuilder private func research(_ monitoring: CompanyContext.Monitoring?, unavailable: Bool, event: EarningsEvent, upcoming: Bool) -> some View {
        if let monitoring {
            EarningsResearchSection(chinese: chinese, monitoring: monitoring, upcoming: upcoming,
                                    edit: edit.map { open in { open(monitoring.verdict, $0) } })
                .id(event.id + "/" + monitoring.verdict)
        } else if unavailable {
            Label(t("Linked verdict unavailable. Check the link in Earnings.", "关联判断已不可用，请在财报日历中核对。"), systemImage: "exclamationmark.triangle")
                .font(.caption).foregroundStyle(.orange)
        } else if event.researchID != nil {
            Text(t("No tracking items in the linked verdict.", "关联判断中暂无跟踪项。"))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    /// Same native link look as Research report dates; static text when this drawer has no destination.
    @ViewBuilder private func link(_ text: String, event: EarningsEvent) -> some View {
        if let open {
            Button { open(event.id) } label: {
                Text(verbatim: text).foregroundStyle(.tint).underline()
            }
            .buttonStyle(.plain)
            .help(t("Open this entry in Earnings", "在财报中打开这一条"))
            .accessibilityHint(t("Opens Earnings and selects this entry", "打开财报并选中这一条"))
        } else {
            Text(verbatim: text)
        }
    }

    @ViewBuilder private func actuals(_ e: EarningsEvent) -> some View {
        if let eps = e.epsActual { LabeledContent(t("Actual EPS", "实际每股收益"), value: EarningsFormat.eps(eps, currency: e.epsCurrencyCode)) }
        if let revenue = e.revenueActual { LabeledContent(t("Revenue", "营收"), value: EarningsFormat.amount(revenue, currency: e.revenueCurrencyCode, chinese: chinese)) }
    }

    @ViewBuilder private func revisionSummary(_ event: EarningsEvent) -> some View {
        let rows = EarningsConsensus.companyRevisions(event, now: data.now)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(t("Pre-report estimate changes", "发布前预期修订")).font(.caption.bold())
                ForEach(rows, id: \.metric) { row in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(row.metric.label(chinese: chinese))
                            Text(EarningsConsensusText.direction(row.changes.first?.direction, chinese: chinese)).bold()
                            Spacer()
                            Text(EarningsDay.string(row.asOf, in: EarningsDay.utc) + " UTC").foregroundStyle(.secondary)
                        }
                        Text(EarningsConsensusText.line(row.changes.map(EarningsConsensusLine.change), row.metric, chinese: chinese))
                            .monospacedDigit().fixedSize(horizontal: false, vertical: true)
                    }
                }
            }.font(.caption)
        }
    }

    @ViewBuilder private func estimates(_ e: EarningsEvent) -> some View {
        let rows = e.estimateHistory()
        if !rows.isEmpty {
            DisclosureGroup(t("Estimates & revisions", "预期及修订") + " · " + String(rows.count)) {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(rows.enumerated().reversed()), id: \.offset) { index, row in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(index == rows.count - 1 ? t("On file", "现有记录") : row.asOf).foregroundStyle(.secondary)
                            Text("EPS " + EarningsFormat.eps(row.epsEstimate, currency: e.epsCurrencyCode) + " · " + t("Revenue ", "营收 ") + EarningsFormat.amount(row.revenueEstimate, currency: e.revenueCurrencyCode, chinese: chinese))
                        }
                    }
                }.font(.caption).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
            }
        }
        if EarningsConsensus.summary(for: e, now: data.now) != nil {
            DisclosureGroup(t("Consensus history", "一致预期历史")) {
                EarningsConsensusSection(chinese: chinese, palette: EarningsPalette(dark: scheme == .dark), event: e, now: data.now, onRecord: nil)
            }
        }
    }
}
