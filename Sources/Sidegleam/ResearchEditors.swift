import SwiftUI

// Manual editors for the research workspace. Drafts hold text so a half-typed number or date is never
// silently coerced; `build()` validates and reports a bilingual message.

struct ResearchDraftError: Error, Equatable {
    let en: String
    let zh: String
    func text(chinese: Bool) -> String { chinese ? zh : en }
}

enum ResearchParse {
    /// Empty means "no value". Anything else must be a finite number.
    static func number(_ text: String, positive: Bool, field: (en: String, zh: String)) throws -> Double? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return nil }
        guard let v = Double(t.replacingOccurrences(of: ",", with: "")), v.isFinite, !positive || v > 0 else {
            throw ResearchDraftError(en: "\(field.en) must be \(positive ? "a positive " : "a ")number or empty.",
                                     zh: "\(field.zh)必须是\(positive ? "正" : "")数字或留空。")
        }
        return v
    }

    static func day(_ text: String, field: (en: String, zh: String), optional: Bool = false, allowMonth: Bool = false) throws -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty, optional { return nil }
        let ok = allowMonth ? ResearchDay.due(t) != nil : ResearchDay.isValid(t)
        guard ok else {
            throw ResearchDraftError(en: "\(field.en) must be a real date as \(allowMonth ? "yyyy-MM-dd or yyyy-MM" : "yyyy-MM-dd").",
                                     zh: "\(field.zh)必须是真实日期，格式为 \(allowMonth ? "yyyy-MM-dd 或 yyyy-MM" : "yyyy-MM-dd")。")
        }
        return t
    }
}

// MARK: - Drafts

struct ResearchVerdictDraft: Identifiable {
    let id = UUID()
    var oldID: String?
    var base: ResearchVerdict?
    var symbol = ""
    var company = ""
    var stance = ResearchStance.neutralWatch
    var conviction = ResearchConviction.medium
    var stanceDay = ""
    var priceAtStance = ""
    var lastPrice = ""
    var currency = "USD"
    var thesis = ""

    init(symbol: String, today: String) {
        self.symbol = symbol
        stanceDay = today
    }

    init(editing v: ResearchVerdict) {
        oldID = v.id; base = v
        symbol = v.symbol; company = v.company; stance = v.stance; conviction = v.conviction; stanceDay = v.stanceDay
        priceAtStance = v.priceAtStance.map { String($0) } ?? ""
        lastPrice = v.lastPrice.map { String($0) } ?? ""
        currency = v.currency; thesis = v.thesis
    }

    func build() throws -> ResearchVerdict {
        guard let sym = ResearchCodec.cleanSymbol(symbol) else {
            throw ResearchDraftError(en: "Enter a symbol using letters, digits and . - : ^ = _ (up to 24).", zh: "请输入代码，只能包含字母、数字和 . - : ^ = _（最多 24 位）。")
        }
        guard let cur = ResearchCodec.cleanCurrency(currency) else {
            throw ResearchDraftError(en: "Currency must be a three-letter code such as USD.", zh: "币种必须是三位字母代码，例如 USD。")
        }
        let day = try ResearchParse.day(stanceDay, field: ("Stance date", "立场日期"))!
        var v = base ?? ResearchVerdict(id: "", symbol: sym, company: "", stance: stance, conviction: conviction, stanceDay: day,
                                        priceAtStance: nil, lastPrice: nil, currency: cur, thesis: "", archived: false, sample: false,
                                        evidence: [], monitoring: [])
        if v.symbol != sym || v.stance != stance || v.stanceDay != day {
            for index in v.monitoring.indices { v.monitoring[index].sourceReading = nil }
        }
        v.symbol = sym; v.company = company; v.stance = stance; v.conviction = conviction; v.stanceDay = day
        v.priceAtStance = try ResearchParse.number(priceAtStance, positive: true, field: ("Price at stance", "立场时价格"))
        v.lastPrice = try ResearchParse.number(lastPrice, positive: true, field: ("Last price", "最新价格"))
        v.currency = cur; v.thesis = thesis
        if let old = oldID { v.id = old }
        return v
    }
}

struct ResearchEvidenceDraft: Identifiable {
    let id = UUID()
    var oldID: String?
    var day = ""
    var direction = ResearchDirection.supports
    var title = ""
    var detail = ""
    var source = ""

    init(today: String) { day = today }
    init(editing e: ResearchEvidence) {
        oldID = e.id; day = e.day; direction = e.direction; title = e.title; detail = e.detail; source = e.source
    }

    func build(newID: String) throws -> ResearchEvidence {
        let d = try ResearchParse.day(day, field: ("Date", "日期"))!
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ResearchDraftError(en: "Enter a title.", zh: "请输入标题。")
        }
        return ResearchEvidence(id: oldID ?? newID, day: d, direction: direction, title: title, detail: detail, source: source)
    }
}

struct ResearchMonitorDraft: Identifiable {
    let id = UUID()
    var oldID: String?
    var thesis = ResearchThesis.either
    var theme = ""
    var metric = ""
    var trigger = ""
    var latest = ""
    var nextCheck = ""
    var reading: ResearchReading?
    var readingAsOf = ""
    private var original: ResearchMonitorItem?

    init(today: String) { readingAsOf = today }
    init(editing m: ResearchMonitorItem) {
        original = m
        oldID = m.id; thesis = m.thesis; theme = m.theme; metric = m.metric; trigger = m.trigger; latest = m.latest
        nextCheck = m.nextCheck ?? ""; reading = m.reading; readingAsOf = m.readingAsOf ?? ""
    }

    func build(newID: String) throws -> ResearchMonitorItem {
        guard !metric.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ResearchDraftError(en: "Enter what to watch (the metric).", zh: "请输入要跟踪的指标。")
        }
        let next = try ResearchParse.day(nextCheck, field: ("Next check", "下次检查"), optional: true, allowMonth: true)
        var asOf: String?
        if reading != nil { asOf = try ResearchParse.day(readingAsOf, field: ("Reading date", "读数日期"), optional: true) }
        var result = ResearchMonitorItem(id: oldID ?? newID, thesis: thesis, theme: theme, metric: metric, trigger: trigger, latest: latest,
                                   nextCheck: next, reading: reading, readingAsOf: asOf)
        if let original, result.sameDefinition(as: original) { result.sourceReading = original.sourceReading }
        return result
    }
}

struct ResearchIndicatorDraft: Identifiable {
    let id = UUID()
    var oldID: String?
    var base: ResearchIndicator?
    var name = ""
    var symbol = ""
    var unit = ResearchUnit.pt
    var decimals = 2
    var note = ""

    init() {}
    init(editing i: ResearchIndicator) {
        oldID = i.id; base = i; name = i.name; symbol = i.symbol ?? ""; unit = i.unit; decimals = i.decimals; note = i.note
    }

    func build() throws -> ResearchIndicator {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ResearchDraftError(en: "Enter a name.", zh: "请输入名称。")
        }
        let sym = symbol.trimmingCharacters(in: .whitespacesAndNewlines)
        if !sym.isEmpty, ResearchCodec.cleanSymbol(sym) == nil {
            throw ResearchDraftError(en: "The linked symbol is not valid. Leave it empty for manual entry only.", zh: "关联代码无效。仅手动录入时请留空。")
        }
        var i = base ?? ResearchIndicator(id: "", name: name, symbol: nil, unit: unit, decimals: decimals, note: note, sample: false, observations: [])
        i.name = name; i.symbol = sym.isEmpty ? nil : sym; i.unit = unit; i.decimals = decimals; i.note = note
        if let old = oldID { i.id = old }
        return i
    }
}

// MARK: - Sheets

private struct ResearchSheetFrame<Content: View>: View {
    let chinese: Bool
    let title: String
    let error: String?
    let onSave: () -> Void
    let onCancel: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.system(size: 17, weight: .semibold))
            ScrollView { VStack(alignment: .leading, spacing: 10) { content }.frame(maxWidth: .infinity, alignment: .leading) }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button(chinese ? "取消" : "Cancel", role: .cancel, action: onCancel).keyboardShortcut(.cancelAction)
                Button(chinese ? "保存" : "Save", action: onSave).keyboardShortcut(.defaultAction)
            }
        }
        .padding(18)
        .frame(width: 480, height: 560)
    }
}

private func researchField<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 3) {
        Text(title).font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
        content()
    }
}

private struct ResearchTextArea: View {
    @Binding var text: String
    var height: CGFloat = 70
    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 12)).scrollContentBackground(.hidden)
            .padding(4).frame(height: height)
            .background(Color.primary.opacity(0.06), in: .rect(cornerRadius: 6))
    }
}

struct ResearchVerdictEditor: View {
    let chinese: Bool
    @State var draft: ResearchVerdictDraft
    let onSave: (ResearchVerdict, String?) -> Void
    let onCancel: () -> Void
    @State private var error: String?

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        ResearchSheetFrame(chinese: chinese, title: draft.oldID == nil ? tr("Add verdict", "添加判断") : tr("Edit verdict", "编辑判断"),
                           error: error, onSave: save, onCancel: onCancel) {
            HStack(spacing: 10) {
                researchField(tr("Symbol", "代码")) { TextField("", text: $draft.symbol).textFieldStyle(.roundedBorder) }
                researchField(tr("Company or name", "公司或名称")) { TextField("", text: $draft.company).textFieldStyle(.roundedBorder) }
            }
            HStack(spacing: 10) {
                researchField(tr("Stance", "立场")) {
                    Picker("", selection: $draft.stance) {
                        ForEach(ResearchStance.allCases, id: \.self) { Text($0.label(chinese: chinese)).tag($0) }
                    }.labelsHidden()
                }
                researchField(tr("Conviction", "信心")) {
                    Picker("", selection: $draft.conviction) {
                        ForEach(ResearchConviction.allCases, id: \.self) { Text($0.label(chinese: chinese)).tag($0) }
                    }.labelsHidden()
                }
            }
            HStack(spacing: 10) {
                researchField(tr("Stance date (yyyy-MM-dd)", "立场日期（yyyy-MM-dd）")) { TextField("", text: $draft.stanceDay).textFieldStyle(.roundedBorder) }
                researchField(tr("Currency", "币种")) { TextField("", text: $draft.currency).textFieldStyle(.roundedBorder) }
            }
            HStack(spacing: 10) {
                researchField(tr("Price at stance (optional)", "立场时价格（可选）")) { TextField("", text: $draft.priceAtStance).textFieldStyle(.roundedBorder) }
                researchField(tr("Last price (optional)", "最新价格（可选）")) { TextField("", text: $draft.lastPrice).textFieldStyle(.roundedBorder) }
            }
            Text(tr("Both prices use the currency above. A supplied quote in the same currency replaces the last price. Nothing is converted.",
                    "两个价格都使用上方币种。同币种的行情会取代最新价格。不做任何换算。"))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            researchField(tr("Thesis", "论点")) { ResearchTextArea(text: $draft.thesis, height: 130) }
        }
    }

    private func save() {
        do {
            let v = try draft.build()
            onSave(v, draft.oldID)
        } catch let e as ResearchDraftError { error = e.text(chinese: chinese) } catch { self.error = error.localizedDescription }
    }
}

struct ResearchEvidenceEditor: View {
    let chinese: Bool
    @State var draft: ResearchEvidenceDraft
    let onSave: (ResearchEvidence) -> Void
    let onCancel: () -> Void
    @State private var error: String?

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        ResearchSheetFrame(chinese: chinese, title: draft.oldID == nil ? tr("Add evidence", "添加证据") : tr("Edit evidence", "编辑证据"),
                           error: error, onSave: save, onCancel: onCancel) {
            HStack(spacing: 10) {
                researchField(tr("Date (yyyy-MM-dd)", "日期（yyyy-MM-dd）")) { TextField("", text: $draft.day).textFieldStyle(.roundedBorder) }
                researchField(tr("Effect on the thesis", "对论点的作用")) {
                    Picker("", selection: $draft.direction) {
                        ForEach(ResearchDirection.allCases, id: \.self) { Text($0.label(chinese: chinese)).tag($0) }
                    }.labelsHidden()
                }
            }
            researchField(tr("Title", "标题")) { TextField("", text: $draft.title).textFieldStyle(.roundedBorder) }
            researchField(tr("Details", "详情")) { ResearchTextArea(text: $draft.detail, height: 110) }
            researchField(tr("Source note (text only, never opened)", "来源备注（仅文字，不会打开）")) { TextField("", text: $draft.source).textFieldStyle(.roundedBorder) }
        }
    }

    private func save() {
        do { onSave(try draft.build(newID: "e-" + UUID().uuidString.prefix(8).lowercased())) }
        catch let e as ResearchDraftError { error = e.text(chinese: chinese) } catch { self.error = error.localizedDescription }
    }
}

struct ResearchMonitorEditor: View {
    let chinese: Bool
    @State var draft: ResearchMonitorDraft
    let onSave: (ResearchMonitorItem) -> Void
    let onCancel: () -> Void
    @State private var error: String?

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        ResearchSheetFrame(chinese: chinese, title: draft.oldID == nil ? tr("Add monitored item", "添加跟踪项") : tr("Edit monitored item", "编辑跟踪项"),
                           error: error, onSave: save, onCancel: onCancel) {
            researchField(tr("What to watch", "跟踪什么")) { TextField("", text: $draft.metric).textFieldStyle(.roundedBorder) }
            HStack(spacing: 10) {
                researchField(tr("Thesis side", "论点方向")) {
                    Picker("", selection: $draft.thesis) {
                        ForEach(ResearchThesis.allCases, id: \.self) { Text($0.label(chinese: chinese)).tag($0) }
                    }.labelsHidden()
                }
                researchField(tr("Theme (optional)", "主题（可选）")) { TextField("", text: $draft.theme).textFieldStyle(.roundedBorder) }
            }
            researchField(tr("Trigger: what would change your mind", "触发条件：什么会改变你的看法")) { ResearchTextArea(text: $draft.trigger, height: 60) }
            researchField(tr("Latest record", "当前记录")) { ResearchTextArea(text: $draft.latest, height: 60) }
            researchField(tr("Next check (yyyy-MM-dd or yyyy-MM, optional)", "下次检查（yyyy-MM-dd 或 yyyy-MM，可选）")) {
                TextField("", text: $draft.nextCheck).textFieldStyle(.roundedBorder)
            }
            HStack(spacing: 10) {
                researchField(tr("Your reading", "你的读数")) {
                    Picker("", selection: $draft.reading) {
                        Text(tr("None", "无")).tag(ResearchReading?.none)
                        ForEach(ResearchReading.allCases, id: \.self) { Text($0.label(chinese: chinese)).tag(ResearchReading?.some($0)) }
                    }.labelsHidden()
                }
                researchField(tr("Reading date", "读数日期")) { TextField("", text: $draft.readingAsOf).textFieldStyle(.roundedBorder).disabled(draft.reading == nil) }
            }
            Text(tr("Sidegleam does not judge whether a trigger was met. An item is overdue when its check date has passed and no reading was recorded on or after it.",
                    "Sidegleam 不判断触发条件是否达成。检查日已过且此后没有记录读数，该项即为逾期。"))
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    private func save() {
        do { onSave(try draft.build(newID: "m-" + UUID().uuidString.prefix(8).lowercased())) }
        catch let e as ResearchDraftError { error = e.text(chinese: chinese) } catch { self.error = error.localizedDescription }
    }
}

struct ResearchIndicatorEditor: View {
    let chinese: Bool
    @State var draft: ResearchIndicatorDraft
    let onSave: (ResearchIndicator, String?) -> Void
    let onCancel: () -> Void
    @State private var error: String?

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        ResearchSheetFrame(chinese: chinese, title: draft.oldID == nil ? tr("Add macro indicator", "添加宏观指标") : tr("Edit macro indicator", "编辑宏观指标"),
                           error: error, onSave: save, onCancel: onCancel) {
            researchField(tr("Name", "名称")) { TextField("", text: $draft.name).textFieldStyle(.roundedBorder) }
            researchField(tr("How changes are measured", "变化的计量方式")) {
                Picker("", selection: $draft.unit) {
                    ForEach(ResearchUnit.allCases, id: \.self) { Text($0.label(chinese: chinese)).tag($0) }
                }.labelsHidden()
            }
            Text(draft.unit == .bp ? tr("Enter rates in percent (4.25 means 4.25%). Changes are shown in basis points.", "利率请以百分数录入（4.25 表示 4.25%）。变化以基点显示。")
                 : draft.unit == .pct ? tr("Changes are relative, in percent. Suited to prices and exchange rates.", "变化为相对百分比，适合价格和汇率。")
                 : tr("Changes are absolute, in the indicator's own points.", "变化为绝对值，单位与指标本身一致。"))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            Stepper(value: $draft.decimals, in: 0...6) { Text(tr("Decimals shown: \(draft.decimals)", "显示小数位：\(draft.decimals)")).font(.system(size: 12)) }
            researchField(tr("Linked quote symbol (optional)", "关联行情代码（可选）")) { TextField("", text: $draft.symbol).textFieldStyle(.roundedBorder) }
            Text(tr("If the app already has daily prices for this symbol, they extend the series. Days you enter by hand win. Nothing is requested.",
                    "如果应用已有该代码的日线价格，会用来补充序列；手动录入的日期优先。不会发起任何请求。"))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            researchField(tr("Note (source, definition)", "备注（来源、口径）")) { ResearchTextArea(text: $draft.note, height: 90) }
        }
    }

    private func save() {
        do { onSave(try draft.build(), draft.oldID) }
        catch let e as ResearchDraftError { error = e.text(chinese: chinese) } catch { self.error = error.localizedDescription }
    }
}
