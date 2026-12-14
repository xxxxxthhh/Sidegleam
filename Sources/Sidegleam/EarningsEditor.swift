import SwiftUI

// Manual add/edit form for one earnings entry, plus the text-backed draft it edits.

enum EarningsDraftIssue: Error, Equatable {
    case symbol, number, currency, duplicate, timing, reportedTime
    /// An analyst or revision count is not a whole number from 0 to 100000.
    case count
    /// EPS trend values were entered without an EPS estimate to anchor "now".
    case trendWithoutEstimate

    func message(chinese: Bool) -> String {
        switch self {
        case .reportedTime: chinese ? "实际公布时刻需要已公布的每股收益或营收，且不能晚于当前时间。" : "Actual publication requires reported EPS or revenue and a time no later than now."
        case .timing: chinese ? "请检查日期、24 小时时间和时区。夏令时跳过或重复的分钟无法确定唯一时刻。" : "Check date, 24-hour time and zone. Skipped or repeated local minutes are ambiguous."
        case .symbol: chinese ? "代码只能包含字母、数字、“.”、“-”或“:”，最多 20 个字符。" : "Symbol may only use letters, digits, \".\", \"-\" or \":\", up to 20 characters."
        case .number: chinese ? "数值无法识别。留空表示没有数据。" : "A number could not be read. Leave a field empty when there is no value."
        case .currency: chinese ? "货币必须是三位字母代码，例如 USD。" : "Currency must be a three-letter code such as USD."
        case .duplicate: chinese ? "该代码在这一天已有条目。" : "An entry for this symbol on that date already exists."
        case .count: chinese ? "分析师数和修订家数必须是 0 到 100000 的整数。" : "Analyst and revision counts must be whole numbers from 0 to 100000."
        case .trendWithoutEstimate: chinese ? "填写 EPS 趋势前请先填写每股收益预期，它就是趋势的“当前”值。" : "Enter an EPS estimate before the EPS trend; it is the trend's current value."
        }
    }
}

struct EarningsDraft: Identifiable, Equatable {
    let id = UUID()
    var originalID: String?
    var symbol: String { didSet { if symbol != oldValue { dateStatus = .unknown; callStatus = .unknown } } }
    var date: Date { didSet { if date != oldValue { dateStatus = .unknown } } }
    var session = EarningsSession.unknown
    var fiscalPeriod = "" { didSet { if fiscalPeriod != oldValue { if dateStatus != .stale { dateStatus = .unknown }; callStatus = .unknown } } }
    var dateStatus = EarningsCertainty.unknown
    var callStatus = EarningsCertainty.unknown
    var releaseClock = ""
    var releaseZone = ""
    var callDay = "" { didSet { if callDay != oldValue { callStatus = .unknown } } }
    var callClock = "" { didSet { if callClock != oldValue { callStatus = .unknown } } }
    var callZone = "" { didSet { if callZone != oldValue { callStatus = .unknown } } }
    var reportedDay = ""
    var reportedClock = ""
    var reportedZone = ""
    var currency = "USD"
    var epsEstimate = ""
    var epsActual = ""
    /// Revenue fields are typed in millions of the currency.
    var revenueEstimate = ""
    var revenueActual = ""
    /// Per-metric currency codes; empty means the entry currency.
    var epsCurrency = ""
    var revenueCurrency = ""
    var epsAnalysts = ""
    var revenueAnalysts = ""
    var upLast7Days = ""
    var downLast7Days = ""
    var upLast30Days = ""
    var downLast30Days = ""
    /// Consensus EPS 7/30/60/90 days ago. "Now" is the EPS estimate.
    var trend7 = ""
    var trend30 = ""
    var trend60 = ""
    var trend90 = ""
    var snapshots: [EarningsSnapshotDraft] = []
    private var source = EarningsSource.manual
    private var revisions: [EarningsRevision] = []
    /// An untouched trend is saved exactly as loaded, so a trend that did not match the estimate is not silently re-anchored.
    private var originalTrend: EarningsEpsTrend?
    private var originalTrendText = ["", "", "", ""]

    var trendText: [String] { [trend7, trend30, trend60, trend90] }

    /// True when any consensus detail is filled in; the editor opens that section expanded.
    var hasConsensusDetail: Bool {
        !(epsCurrency + revenueCurrency + epsAnalysts + revenueAnalysts + upLast7Days + downLast7Days + upLast30Days + downLast30Days
          + trendText.joined()).isEmpty || !snapshots.isEmpty
    }

    init(symbol: String, today: String, zone: TimeZone = .current) {
        self.symbol = symbol
        date = Self.noon(today, zone: zone)
    }

    init(event: EarningsEvent, zone: TimeZone = .current) {
        originalID = event.id
        symbol = event.symbol
        date = Self.noon(event.day, zone: zone)
        session = event.session
        releaseClock = event.releaseTime?.time ?? ""
        releaseZone = event.releaseTime?.zone ?? ""
        callDay = event.callTime?.day ?? ""
        callClock = event.callTime?.time ?? ""
        callZone = event.callTime?.zone ?? ""
        reportedDay = event.reportedTime?.day ?? ""
        reportedClock = event.reportedTime?.time ?? ""
        reportedZone = event.reportedTime?.zone ?? ""
        fiscalPeriod = event.fiscalPeriod ?? ""
        dateStatus = event.dateStatus ?? .unknown
        callStatus = event.callStatus ?? .unknown
        currency = event.currency
        epsEstimate = Self.text(event.epsEstimate, scale: 1)
        epsActual = Self.text(event.epsActual, scale: 1)
        revenueEstimate = Self.text(event.revenueEstimate, scale: 1e6)
        revenueActual = Self.text(event.revenueActual, scale: 1e6)
        source = event.source
        revisions = event.revisions
        epsCurrency = event.epsCurrency ?? ""
        revenueCurrency = event.revenueCurrency ?? ""
        epsAnalysts = event.epsAnalysts.map(String.init) ?? ""
        revenueAnalysts = event.revenueAnalysts.map(String.init) ?? ""
        let counts = event.revisionCounts
        upLast7Days = counts?.upLast7Days.map(String.init) ?? ""
        downLast7Days = counts?.downLast7Days.map(String.init) ?? ""
        upLast30Days = counts?.upLast30Days.map(String.init) ?? ""
        downLast30Days = counts?.downLast30Days.map(String.init) ?? ""
        let trend = event.epsTrend
        trend7 = Self.text(trend?.d7, scale: 1)
        trend30 = Self.text(trend?.d30, scale: 1)
        trend60 = Self.text(trend?.d60, scale: 1)
        trend90 = Self.text(trend?.d90, scale: 1)
        originalTrend = trend
        originalTrendText = [trend7, trend30, trend60, trend90]
        snapshots = event.consensus.map(EarningsSnapshotDraft.init(snapshot:))
    }

    private static func noon(_ day: String, zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let utc = EarningsDay.calendar.dateComponents([.year, .month, .day], from: EarningsDay.date(day) ?? Date())
        var parts = DateComponents()
        parts.year = utc.year
        parts.month = utc.month
        parts.day = utc.day
        parts.hour = 12
        return calendar.date(from: parts) ?? Date()
    }

    static func text(_ value: Double?, scale: Double) -> String {
        guard let value, value.isFinite else { return "" }
        return (value / scale).formatted(.number.grouping(.never).precision(.fractionLength(0...4)).locale(Locale(identifier: "en_US")))
    }

    /// Empty text is a deliberate "no value". Returns nil when the text is not a number.
    static func number(_ text: String) -> Double?? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "，", with: "").replacingOccurrences(of: "−", with: "-")
        if cleaned.isEmpty { return .some(nil) }
        guard let value = Double(cleaned), value.isFinite else { return nil }
        return .some(value)
    }

    /// Empty text is "unknown". Returns nil when the text is not a whole number from 0 to 100000.
    static func count(_ text: String) -> Int?? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return .some(nil) }
        guard let value = Int(cleaned), (0...100_000).contains(value) else { return nil }
        return .some(value)
    }

    /// Empty text means the entry currency. Returns nil for an invalid code.
    private static func metricCurrency(_ text: String) -> String?? {
        let cleaned = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty { return .some(nil) }
        guard let code = EarningsCodec.cleanCurrency(cleaned) else { return nil }
        return .some(code)
    }

    func standaloneCall(now: Date) -> EarningsEvent? {
        let moment = EarningsMoment(day: callDay, time: callClock, zone: callZone)
        return EarningsCodec.normalized(EarningsEvent(symbol: symbol, day: callDay, callOnly: true,
            fiscalPeriod: fiscalPeriod, callStatus: callStatus == .unknown ? nil : callStatus,
            callTime: moment, source: source, updatedAt: now))
    }

    func build(now: Date, zone: TimeZone = .current) -> Result<EarningsEvent, EarningsDraftIssue> {
        guard let symbol = EarningsCodec.cleanSymbol(symbol) else { return .failure(.symbol) }
        guard let currency = EarningsCodec.cleanCurrency(currency) else { return .failure(.currency) }
        guard let epsCode = Self.metricCurrency(epsCurrency), let revenueCode = Self.metricCurrency(revenueCurrency) else { return .failure(.currency) }
        guard let epsEst = Self.number(epsEstimate), let epsAct = Self.number(epsActual),
              let revEst = Self.number(revenueEstimate), let revAct = Self.number(revenueActual) else { return .failure(.number) }
        guard let epsN = Self.count(epsAnalysts), let revenueN = Self.count(revenueAnalysts),
              let up7 = Self.count(upLast7Days), let down7 = Self.count(downLast7Days),
              let up30 = Self.count(upLast30Days), let down30 = Self.count(downLast30Days) else { return .failure(.count) }
        let trend: EarningsEpsTrend?
        if trendText == originalTrendText {
            trend = originalTrend
        } else {
            guard let t7 = Self.number(trend7), let t30 = Self.number(trend30), let t60 = Self.number(trend60), let t90 = Self.number(trend90) else {
                return .failure(.number)
            }
            if t7 == nil, t30 == nil, t60 == nil, t90 == nil {
                trend = nil
            } else {
                guard let current = epsEst else { return .failure(.trendWithoutEstimate) }
                trend = EarningsEpsTrend(current: current, d7: t7, d30: t30, d60: t60, d90: t90, currency: nil)
            }
        }
        var consensus: [EarningsConsensusSnapshot] = []
        for row in snapshots {
            switch row.build(epsCurrency: epsCode ?? currency, revenueCurrency: revenueCode ?? currency) {
            case .failure(let problem): return .failure(problem)
            case .success(let snapshot?): consensus.append(snapshot)
            case .success(nil): break
            }
        }
        let counts = EarningsRevisionCounts(upLast7Days: up7, downLast7Days: down7, upLast30Days: up30, downLast30Days: down30)
        let day = EarningsDay.string(date, in: zone)
        let release = releaseClock.isEmpty && releaseZone.isEmpty ? nil : EarningsMoment(day: day, time: releaseClock, zone: releaseZone)
        let call = callClock.isEmpty && callDay.isEmpty && callZone.isEmpty ? nil : EarningsMoment(day: callDay, time: callClock, zone: callZone)
        if let release, release.instant == nil { return .failure(.timing) }
        if let call, call.instant == nil { return .failure(.timing) }
        let reported = reportedDay.isEmpty && reportedClock.isEmpty && reportedZone.isEmpty ? nil : EarningsMoment(day: reportedDay, time: reportedClock, zone: reportedZone)
        if let reported {
            guard let at = reported.instant else { return .failure(.timing) }
            guard at <= now, epsAct != nil || revAct != nil else { return .failure(.reportedTime) }
        }
        let event = EarningsEvent(symbol: symbol, day: day, session: session, fiscalPeriod: fiscalPeriod,
                                  dateStatus: dateStatus == .unknown ? nil : dateStatus,
                                  callStatus: call == nil || callStatus == .unknown ? nil : callStatus,
                                  releaseTime: release, callTime: call, reportedTime: reported,
                                  currency: currency, epsEstimate: epsEst, epsActual: epsAct,
                                  revenueEstimate: revEst.map { $0 * 1e6 }, revenueActual: revAct.map { $0 * 1e6 },
                                  revisions: revisions, source: source, updatedAt: now,
                                  epsCurrency: epsCode, revenueCurrency: revenueCode, epsTrend: trend,
                                  epsAnalysts: epsN == 0 ? nil : epsN, revenueAnalysts: revenueN == 0 ? nil : revenueN,
                                  revisionCounts: counts.isEmpty ? nil : counts, consensus: consensus)
        guard let clean = EarningsCodec.normalized(event) else { return .failure(.symbol) }
        return .success(clean)
    }
}

struct EarningsEditor: View {
    let chinese: Bool
    let palette: EarningsPalette
    let takenIDs: Set<String>
    @State var draft: EarningsDraft
    let onSave: (EarningsEvent, String?) -> Void
    let onCancel: () -> Void
    @State private var issue: EarningsDraftIssue?

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private func field(_ title: String, _ text: Binding<String>, prompt: String = "") -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
            TextField(prompt, text: text).textFieldStyle(.roundedBorder)
        }
    }

    private func save() {
        switch draft.build(now: Date()) {
        case .failure(let problem): issue = problem
        case .success(let event):
            if takenIDs.contains(event.id), event.id != draft.originalID {
                issue = .duplicate
            } else {
                onSave(event, draft.originalID)
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView { form.padding(22) }
            Divider()
            footer.padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 600, height: 680)
        .onChange(of: draft) { issue = nil }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let issue {
                Label(issue.message(chinese: chinese), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(palette.negative).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(tr("Cancel", "取消"), role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button(tr("Save", "保存"), action: save).keyboardShortcut(.defaultAction)
            }
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.originalID == nil ? tr("Add earnings entry", "添加财报条目") : tr("Edit earnings entry", "编辑财报条目"))
                .font(.system(size: 17, weight: .semibold))
            HStack(alignment: .bottom, spacing: 12) {
                field(tr("Symbol", "代码"), $draft.symbol, prompt: "SMPL.A")
                field(tr("Fiscal period", "财报期"), $draft.fiscalPeriod, prompt: tr("e.g. Q1 FY2027", "例如 2027 财年 Q1"))
                field(tr("Currency", "货币"), $draft.currency, prompt: "USD").frame(width: 80)
            }
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Report date (exchange local)", "发布日期（交易所当地）")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    DatePicker("", selection: $draft.date, displayedComponents: .date).labelsHidden()
                        .environment(\.locale, Locale(identifier: chinese ? "zh_Hans_CN" : "en_US"))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Timing", "发布时段")).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    Picker("", selection: $draft.session) {
                        ForEach(EarningsSession.allCases, id: \.self) { Text($0.label(chinese: chinese)).tag($0) }
                    }.labelsHidden().frame(width: 150)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Release date status", "发布日期状态")).font(.caption).foregroundStyle(.secondary)
                    Picker(tr("Release date status", "发布日期状态"), selection: $draft.dateStatus) {
                        ForEach(EarningsCertainty.allCases, id: \.self) { Text($0.label(chinese)).tag($0) }
                    }.labelsHidden().frame(width: 162)
                }
                Spacer()
            }
            DisclosureGroup(tr("Schedule, call and actual publication (optional)", "计划发布、电话会议与实际公布时间（可选）")) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("Use the report date above for the release. Specify each time zone separately. Clear the whole row to remove a time.", "发布时刻使用上方财报日期。请分别填写时区，清空整行即可移除该时刻。"))
                        .font(.caption).foregroundStyle(.secondary)
                    HStack {
                        field(tr("Release", "发布时间"), $draft.releaseClock, prompt: "16:05").frame(width: 105)
                        field(tr("Exchange zone", "交易所时区"), $draft.releaseZone, prompt: "America/New_York")
                    }
                    HStack {
                        field(tr("Call date", "会议日期"), $draft.callDay, prompt: "YYYY-MM-DD").frame(width: 128)
                        field(tr("Call time", "会议时间"), $draft.callClock, prompt: "17:00").frame(width: 90)
                        field(tr("Call zone", "会议时区"), $draft.callZone, prompt: "America/New_York")
                    }
                    Picker(tr("Call status", "会议状态"), selection: $draft.callStatus) {
                        ForEach(EarningsCertainty.allCases.filter { $0 != .stale }, id: \.self) { Text($0.label(chinese)).tag($0) }
                    }.fixedSize().disabled(draft.callDay.isEmpty || draft.callClock.isEmpty || draft.callZone.isEmpty)
                    HStack {
                        field(tr("Published on", "实际公布日期"), $draft.reportedDay, prompt: "YYYY-MM-DD").frame(width: 128)
                        field(tr("At", "公布时刻"), $draft.reportedClock, prompt: "16:07").frame(width: 90)
                        field(tr("Source zone", "公布时区"), $draft.reportedZone, prompt: "America/New_York")
                    }
                    Text(tr("Use the actual publication time for the 48-hour review. Leave blank if unknown.", "过去 48 小时复盘仅依据实际公布时刻。未知请留空。"))
                        .font(.caption).foregroundStyle(.secondary)
                }.padding(.top, 5)
            }
            Divider()
            HStack(alignment: .bottom, spacing: 12) {
                field(tr("EPS estimate", "每股收益预期"), $draft.epsEstimate, prompt: "—")
                field(tr("EPS actual", "每股收益实际"), $draft.epsActual, prompt: "—")
                field(tr("EPS currency", "每股收益币种"), $draft.epsCurrency, prompt: draft.currency).frame(width: 96)
            }
            HStack(alignment: .bottom, spacing: 12) {
                field(tr("Revenue estimate (millions)", "营收预期（百万）"), $draft.revenueEstimate, prompt: "—")
                field(tr("Revenue actual (millions)", "营收实际（百万）"), $draft.revenueActual, prompt: "—")
                field(tr("Revenue currency", "营收币种"), $draft.revenueCurrency, prompt: draft.currency).frame(width: 96)
            }
            Text(tr("Leave a field empty when the value is unknown. Changing an estimate keeps the previous one in the revision history. Leave a metric currency empty to use the entry currency; values are never converted.",
                    "数值未知时请留空。修改预期后，原预期会保留在修订记录中。指标币种留空表示使用条目货币；数值不做换算。"))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider()
            EarningsConsensusEditorSection(chinese: chinese, draft: $draft)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
