import SwiftUI

// Manual add/edit form for one earnings entry, plus the text-backed draft it edits.

enum EarningsDraftIssue: Error, Equatable {
    case symbol, number, currency, duplicate

    func message(chinese: Bool) -> String {
        switch self {
        case .symbol: chinese ? "代码只能包含字母、数字、“.”、“-”或“:”，最多 20 个字符。" : "Symbol may only use letters, digits, \".\", \"-\" or \":\", up to 20 characters."
        case .number: chinese ? "数值无法识别。留空表示没有数据。" : "A number could not be read. Leave a field empty when there is no value."
        case .currency: chinese ? "货币必须是三位字母代码，例如 USD。" : "Currency must be a three-letter code such as USD."
        case .duplicate: chinese ? "该代码在这一天已有条目。" : "An entry for this symbol on that date already exists."
        }
    }
}

struct EarningsDraft: Identifiable, Equatable {
    let id = UUID()
    var originalID: String?
    var symbol: String
    var date: Date
    var session = EarningsSession.unknown
    var fiscalPeriod = ""
    var currency = "USD"
    var epsEstimate = ""
    var epsActual = ""
    /// Revenue fields are typed in millions of the currency.
    var revenueEstimate = ""
    var revenueActual = ""
    private var source = EarningsSource.manual
    private var revisions: [EarningsRevision] = []

    init(symbol: String, today: String, zone: TimeZone = .current) {
        self.symbol = symbol
        date = Self.noon(today, zone: zone)
    }

    init(event: EarningsEvent, zone: TimeZone = .current) {
        originalID = event.id
        symbol = event.symbol
        date = Self.noon(event.day, zone: zone)
        session = event.session
        fiscalPeriod = event.fiscalPeriod ?? ""
        currency = event.currency
        epsEstimate = Self.text(event.epsEstimate, scale: 1)
        epsActual = Self.text(event.epsActual, scale: 1)
        revenueEstimate = Self.text(event.revenueEstimate, scale: 1e6)
        revenueActual = Self.text(event.revenueActual, scale: 1e6)
        source = event.source
        revisions = event.revisions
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

    private static func text(_ value: Double?, scale: Double) -> String {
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

    func build(now: Date, zone: TimeZone = .current) -> Result<EarningsEvent, EarningsDraftIssue> {
        guard let symbol = EarningsCodec.cleanSymbol(symbol) else { return .failure(.symbol) }
        guard let currency = EarningsCodec.cleanCurrency(currency) else { return .failure(.currency) }
        guard let epsEst = Self.number(epsEstimate), let epsAct = Self.number(epsActual),
              let revEst = Self.number(revenueEstimate), let revAct = Self.number(revenueActual) else { return .failure(.number) }
        let event = EarningsEvent(symbol: symbol, day: EarningsDay.string(date, in: zone), session: session, fiscalPeriod: fiscalPeriod,
                                  currency: currency, epsEstimate: epsEst, epsActual: epsAct,
                                  revenueEstimate: revEst.map { $0 * 1e6 }, revenueActual: revAct.map { $0 * 1e6 },
                                  revisions: revisions, source: source, updatedAt: now)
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
                    }.labelsHidden().frame(width: 170)
                }
                Spacer()
            }
            Divider()
            HStack(alignment: .bottom, spacing: 12) {
                field(tr("EPS estimate", "每股收益预期"), $draft.epsEstimate, prompt: "—")
                field(tr("EPS actual", "每股收益实际"), $draft.epsActual, prompt: "—")
            }
            HStack(alignment: .bottom, spacing: 12) {
                field(tr("Revenue estimate (millions)", "营收预期（百万）"), $draft.revenueEstimate, prompt: "—")
                field(tr("Revenue actual (millions)", "营收实际（百万）"), $draft.revenueActual, prompt: "—")
            }
            Text(tr("Leave a field empty when the value is unknown. Changing an estimate keeps the previous one in the revision history.",
                    "数值未知时请留空。修改预期后，原预期会保留在修订记录中。"))
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
        .padding(22)
        .frame(width: 520)
        .onChange(of: draft) { issue = nil }
    }
}
