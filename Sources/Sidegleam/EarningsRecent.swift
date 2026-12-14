import SwiftUI

enum EarningsResultSummary {
    static func lines(_ event: EarningsEvent, chinese: Bool, now: Date = .now) -> [String] {
        let e = EarningsConsensus.attached(event, now: now)
        func line(_ name: String, _ value: String, _ verdict: EarningsVerdict?, _ percent: Double?, _ snapshot: Bool) -> String {
            let outcome: EarningsOutcome = switch verdict {
            case .beat: .beat
            case .miss: .miss
            case .inline: .inline
            case nil: .noEstimate
            }
            var text = name + " " + value + " · " + outcome.label(chinese: chinese)
            if let percent, percent.isFinite { text += " " + EarningsFormat.percent(percent) }
            if snapshot { text += chinese ? "（快照）" : " (snapshot)" }
            return text
        }
        var result: [String] = []
        if let eps = e.epsActual {
            let verdict = EarningsMath.verdict(actual: eps, estimate: e.epsEstimate, tolerance: EarningsMath.epsTolerance)
            result.append(line(chinese ? "每股收益" : "EPS", EarningsFormat.eps(eps, currency: e.epsCurrencyCode),
                               verdict, e.epsSurprisePercent, e.epsEstimate != event.epsEstimate))
        }
        if let revenue = e.revenueActual {
            let value = EarningsFormat.amount(revenue, currency: e.revenueCurrencyCode, chinese: chinese)
            result.append(line(chinese ? "营收" : "Revenue", value, e.revenueVerdict, e.revenueSurprisePercent,
                               e.revenueEstimate != event.revenueEstimate))
        }
        return result
    }
}

struct RecentEarnings: Identifiable {
    let event: EarningsEvent
    let published: Date
    var id: String { event.id }
    let pendingCall: EarningsMoment?

    static func within48Hours(_ pool: [EarningsEvent], now: Date) -> [Self] {
        pool.compactMap { event -> Self? in
            guard event.source != .sample, event.isReported, let at = event.reportedTime?.instant,
                  at <= now, now.timeIntervalSince(at) < 48 * 3600 else { return nil }
            let pending = event.scheduledCall.flatMap { call -> EarningsMoment? in
                guard let instant = call.instant, instant > now else { return nil }
                return call
            }
            return Self(event: event, published: at, pendingCall: pending)
        }.sorted { $0.published == $1.published ? $0.id < $1.id : $0.published > $1.published }
    }
}

struct EarningsRecentBar: View {
    let items: [RecentEarnings]
    let names: EarningsNames
    let company: CompanyContext
    let impact: (EarningsEvent) -> (text: String, tint: Color)?
    let chinese: Bool
    let open: (String) -> Void
    @State private var expanded = false
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        if let first = items.first {
            HStack(spacing: 10) {
                Label(t("Published · 48h", "近 48 小时公布"), systemImage: "clock").fontWeight(.medium)
                Button { open(first.id) } label: { summary(first) }.buttonStyle(.plain)
                if items.count > 1 {
                    Button(t("All ", "全部 ") + String(items.count)) { expanded = true }
                        .controlSize(.small)
                        .popover(isPresented: $expanded) {
                            VStack(alignment: .leading, spacing: 10) {
                                Text(t("Published in the past 48 hours", "过去 48 小时公布的财报")).font(.headline)
                                Text(t("Local publication time · select a result to open it", "本地公布时间 · 选择一条查看详情")).font(.caption).foregroundStyle(.secondary)
                                ScrollView {
                                    LazyVStack(spacing: 10) {
                                        ForEach(items) { item in
                                            Button { expanded = false; open(item.id) } label: { summary(item) }.buttonStyle(.plain)
                                            Divider()
                                        }
                                    }
                                }.frame(height: CGFloat(min(items.count, 4)) * 100)
                            }.padding(16).frame(width: 425)
                        }
                }
            }.font(.system(size: 12)).padding(9).background(.secondary.opacity(0.08), in: .rect(cornerRadius: 8))
                .padding(.horizontal, 12).padding(.bottom, 8)
                .modifier(EarningsActivityHold(active: expanded))
        }
    }

    private func summary(_ item: RecentEarnings) -> some View {
        let e = item.event
        let lines = EarningsResultSummary.lines(e, chinese: chinese, now: item.published)
        let local = item.published.formatted(Date.FormatStyle(date: .numeric, time: .shortened)
            .locale(Locale(identifier: chinese ? "zh_CN" : "en_US")))
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(e.symbol).bold().layoutPriority(1)
                if let name = names[e] {
                    Text(verbatim: name).truncationMode(.middle).help(name).layoutPriority(-1)
                }
                Text(local).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                if let price = impact(e) {
                    Text(price.text).foregroundStyle(price.tint).layoutPriority(1)
                        .help(t("Observed change, not an attribution of cause", "仅显示观察到的价格变化，不代表因果关系"))
                }
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }.lineLimit(1)
            ViewThatFits(in: .horizontal) {
                Text(lines.joined(separator: "   ·   ")).fixedSize()
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(lines, id: \.self) { line in Text(line).fixedSize(horizontal: false, vertical: true) }
                }
            }.font(.system(size: 11, weight: .medium))
            if let stance = company.earningsStance(e, chinese: chinese) {
                Label(stance, systemImage: "doc.text.magnifyingglass").font(.caption).foregroundStyle(.primary)
            }
            if let call = item.pendingCall, let stamp = call.local(in: .current) {
                let status = (e.callStatus ?? .unknown).label(chinese)
                Label(t("Call · Local ", "电话会 · 本地 ") + stamp + " · " + status, systemImage: "phone")
                    .font(.caption).help(call.day + " " + call.time + " · " + call.zone)
            }
        }.monospacedDigit().contentShape(Rectangle())
    }
}
