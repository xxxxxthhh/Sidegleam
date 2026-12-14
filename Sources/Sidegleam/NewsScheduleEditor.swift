import SwiftUI

/// Text being edited for the three session auto-refresh intervals. Each field maps to exactly one
/// `NewsScheduleSettings` property; nothing reaches the store until the editor applies `settings`.
struct NewsScheduleDraft: Equatable {
    static let range = 1...1440

    enum Field: CaseIterable, Hashable, Identifiable {
        /// `openMinutes`, default 30: any of New York, Hong Kong or Shanghai in its regular session (lunch counts).
        case open
        /// `closedMinutes`, default 120: all three markets closed.
        case closed
        /// `nightOpenMinutes`, default 60: a market open during 01:00–07:00 local time.
        case nightOpen
        var id: Self { self }

        var defaultMinutes: Int {
            let defaults = NewsScheduleSettings()
            switch self {
            case .open: return defaults.openMinutes
            case .closed: return defaults.closedMinutes
            case .nightOpen: return defaults.nightOpenMinutes
            }
        }
    }

    var open: String
    var closed: String
    var nightOpen: String

    init(_ settings: NewsScheduleSettings) {
        open = String(settings.openMinutes)
        closed = String(settings.closedMinutes)
        nightOpen = String(settings.nightOpenMinutes)
    }

    subscript(field: Field) -> String {
        get {
            switch field {
            case .open: open
            case .closed: closed
            case .nightOpen: nightOpen
            }
        }
        set {
            switch field {
            case .open: open = newValue
            case .closed: closed = newValue
            case .nightOpen: nightOpen = newValue
            }
        }
    }

    /// Whole minutes in 1...1440 written with ASCII digits only; surrounding whitespace is ignored. Signs, decimals,
    /// exponents, other digit scripts, blanks and overflow are nil.
    static func minutes(_ text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.allSatisfy({ $0.isASCII && $0.isNumber }),
              let value = Int(trimmed), range.contains(value) else { return nil }
        return value
    }

    func minutes(_ field: Field) -> Int? { Self.minutes(self[field]) }

    var invalidFields: [Field] { Field.allCases.filter { minutes($0) == nil } }

    /// Built only from the three edited values. Any invalid field yields nil and never falls back to a previous value.
    var settings: NewsScheduleSettings? {
        guard let open = minutes(.open), let closed = minutes(.closed), let night = minutes(.nightOpen) else { return nil }
        return NewsScheduleSettings(openMinutes: open, closedMinutes: closed, nightOpenMinutes: night)
    }

    mutating func restoreDefaults() { self = NewsScheduleDraft(NewsScheduleSettings()) }
}

/// Sheet for the session auto-refresh intervals. Edits stay in the draft; Cancel discards them and Apply hands the
/// validated settings to `onApply` once. Applying never starts auto-refresh, fetches feeds or authorizes AI ranking.
struct NewsScheduleEditor: View {
    let chinese: Bool
    let autoRefresh: Bool
    let onApply: (NewsScheduleSettings) -> Void
    @State private var draft: NewsScheduleDraft
    @Environment(\.dismiss) private var dismiss

    init(chinese: Bool, settings: NewsScheduleSettings, autoRefresh: Bool, draft: NewsScheduleDraft? = nil,
         onApply: @escaping (NewsScheduleSettings) -> Void) {
        self.chinese = chinese
        self.autoRefresh = autoRefresh
        self.onApply = onApply
        _draft = State(initialValue: draft ?? NewsScheduleDraft(settings))
    }

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private func title(_ field: NewsScheduleDraft.Field) -> String {
        switch field {
        case .open: t("Any market open", "任一市场开市")
        case .closed: t("All markets closed", "全部闭市")
        case .nightOpen: t("Open, 01:00–07:00", "夜间开市 01:00–07:00")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(t("Auto-refresh intervals", "自动刷新间隔")).font(.title3.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            Text(t("Whole minutes from 1 to 1440, paced by New York, Hong Kong and Shanghai regular hours.",
                   "整数分钟，1–1440，按纽约、香港、上海正常交易时段切换。"))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 10, verticalSpacing: 8) {
                ForEach(NewsScheduleDraft.Field.allCases) { field in
                    row(field)
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Label(t("From 01:00 to 07:00 local time, refresh only while a market is open.",
                        "当地时间 01:00–07:00，仅在有市场开市时刷新。"), systemImage: "moon.zzz")
                Label(autoRefresh
                      ? t("Changing intervals schedules the next refresh from now.", "修改间隔后，从现在起重新计算下次刷新时间。")
                      : t("Saving keeps auto-refresh off.", "保存后自动刷新仍保持关闭。"),
                      systemImage: "clock.arrow.circlepath")
            }
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(t("Restore defaults", "恢复默认")) { draft.restoreDefaults() }
                    .accessibilityHint(t("Sets 30, 120 and 60 minutes in the form. Nothing is saved until Apply.",
                                         "在表单中填入 30、120、60 分钟，点应用后才保存。"))
                Spacer()
                Button(t("Cancel", "取消")) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(t("Apply", "应用")) {
                    guard let settings = draft.settings else { return }
                    onApply(settings)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(draft.settings == nil)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    @ViewBuilder private func row(_ field: NewsScheduleDraft.Field) -> some View {
        let invalid = draft.minutes(field) == nil
        let error = t("Enter a whole number from 1 to 1440.", "请输入 1–1440 的整数。")
        let fallback = t("Default \(field.defaultMinutes)", "默认 \(field.defaultMinutes)")
        GridRow {
            Text(title(field))
            TextField("", text: Binding(get: { draft[field] }, set: { draft[field] = $0 }))
                .textFieldStyle(.roundedBorder).monospacedDigit().multilineTextAlignment(.trailing)
                .frame(width: 72)
                .accessibilityLabel(title(field))
                .accessibilityHint(invalid ? error : t("Minutes. ", "分钟。") + fallback)
            Text(invalid ? error : t("min · ", "分钟 · ") + fallback)
                .font(.caption).foregroundStyle(invalid ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
                .accessibilityHidden(!invalid)
        }
    }
}
