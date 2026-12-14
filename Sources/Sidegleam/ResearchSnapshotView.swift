import SwiftUI

struct ResearchSnapshotView: View {
    let chinese: Bool
    let store: ResearchStore
    let preview: Bool
    let applied: () -> Void
    let staleChanged: ((ResearchVerdict) -> Void)?
    @State private var selectedStatuses = Set<String>()
    @State private var selectedMonitors = Set<ResearchSnapshot.MonitorKey>()
    let polling: ResearchPolling?
    @State private var confirmChecks = false
    @State private var cadence = ResearchPolling.Cadence.hourly
    @State private var address = ""
    @State private var review: (ResearchSnapshot, ResearchSnapshot.Plan)?
    /// Normalized address that produced the current manual review.
    @State private var source: String?
    /// Session that produced the current automatic review. A stopped or restarted session never matches.
    @State private var bound: Bound?
    @State private var ticket: UUID?
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    init(chinese: Bool, store: ResearchStore, polling: ResearchPolling? = nil, fixture: ResearchSnapshot? = nil, staleChanged: ((ResearchVerdict) -> Void)? = nil, applied: @escaping () -> Void) {
        self.chinese = chinese
        self.store = store
        self.polling = polling
        self.applied = applied
        self.staleChanged = staleChanged
        preview = fixture != nil
        if let polling, let latest = polling.latest, let origin = polling.address {
            _address = State(initialValue: origin)
            _review = State(initialValue: (latest, latest.plan(for: store)))
            _bound = State(initialValue: Bound(address: origin, reviewID: polling.reviewID))
        } else if let fixture {
            let origin = "https://example.org/research.json"
            _address = State(initialValue: origin)
            _review = State(initialValue: (fixture, fixture.plan(for: store)))
            _source = State(initialValue: try? ResearchSnapshot.request(origin).url?.absoluteString)
        }
    }

    private struct Bound: Equatable {
        let address: String
        let reviewID: UUID
    }

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var valid: Bool { (try? ResearchSnapshot.request(address)) != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(t("Research snapshot", "研究快照")).font(.title2.bold())
            if let polling, let origin = polling.address {
                scheduled(polling, origin: origin)
            } else {
                Text(t("Enter a trusted HTTPS address for a Sidegleam research export. Preview sends one GET to that address. No keys, notes or symbols are attached. Avoid private links or tokens in the path.", "请输入可信的 Sidegleam 研究导出文件 HTTPS 地址。预览会向该地址发送一次 GET 请求，不附带密钥、笔记或自选代码。请勿在路径中放入私密链接或令牌。"))
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    TextField("https://example.org/research.json", text: $address).textFieldStyle(.roundedBorder)
                        .disabled(ticket != nil || preview)
                        .onChange(of: address) { review = nil; error = nil; source = nil; bound = nil }
                    Button(t("Fetch preview", "获取预览")) { review = nil; error = nil; source = nil; bound = nil; ticket = UUID() }
                        .disabled(!valid || ticket != nil || preview)
                }
                if !address.isEmpty && !valid { Text(t("Use an HTTPS domain without login, query or fragment.", "请使用 HTTPS 域名，去掉登录信息、查询参数和片段。")).foregroundStyle(.orange) }
            }
            if ticket != nil { ProgressView().controlSize(.small) }
            if let error { Text(error).foregroundStyle(.orange) }
            if let (snapshot, plan) = review {
                Divider()
                HStack {
                    Text(t("Exported", "导出时间")).foregroundStyle(.secondary)
                    Text(snapshot.exportedAt.formatted(.dateTime.year().month().day().hour().minute().timeZone().locale(Locale(identifier: chinese ? "zh_Hans_CN" : "en_US"))))
                }
                HStack {
                    metric(t("New verdicts", "新增判断"), plan.additions.verdicts.count)
                    metric(t("New indicators", "新增指标"), plan.newIndicators)
                    metric(t("New observations", "新增观测值"), plan.addedDays)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        if !plan.statusChanges.isEmpty {
                            Text(t("Optional status changes · ", "可选状态变更 · ") + "\(selectedStatuses.count)/\(plan.statusChanges.count)").bold()
                            ForEach(plan.statusChanges) { item in statusRow(item) }
                            Divider()
                        }
                        if !plan.monitorGroups.isEmpty {
                            Text(t("Monitoring items selected · ", "已选跟踪项 · ") + "\(selectedMonitors.count)/\(plan.monitorGroups.reduce(0) { $0 + $1.missing.count + $1.revisions.count })").bold()
                            Text(t("Updates keep personal readings separate. New items start unread.", "更新时单独保存来源读数，保留个人记录。新增项的个人读数留空。"))
                                .font(.caption).foregroundStyle(.secondary)
                            ForEach(plan.monitorGroups) { group in monitorGroup(group) }
                            Divider()
                        }
                        ForEach(plan.additions.verdicts) { item in
                            Text(item.symbol + " · " + item.company + " · " + item.stanceDay).lineLimit(1)
                        }
                        ForEach(plan.additions.indicators) { item in
                            Text(item.name + " · +" + String(item.observations.count)).lineLimit(1)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.frame(height: plan.monitorGroups.isEmpty ? 142 : 245)
                Text(t("Kept local verdicts ", "保留本地判断 ") + String(plan.keptVerdicts) + t(" · Conflicting values ", " · 同日冲突值 ") + String(plan.conflictingDays) + t(" · Skipped indicators ", " · 跳过指标 ") + String(plan.incompatible))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack {
                if polling?.address == nil && review != nil && polling != nil && bound == nil && source != nil {
                    Button(t("Check hourly…", "每小时检查…")) { cadence = .hourly; confirmChecks = true }.disabled(preview)
                    Button(t("Every 24 hours…", "每 24 小时检查…")) { cadence = .daily; confirmChecks = true }.disabled(preview)
                } else if bound != nil && polling?.address == nil {
                    Text(t("Checks stopped. Fetch a new preview.", "检查已停止，请重新获取预览。")).foregroundStyle(.orange)
                } else {
                    Text(t("Local notes and benchmark stay.", "保留本地笔记和基准。")).foregroundStyle(.secondary)
                }
                Spacer()
                Button(t("Close", "关闭")) { ticket = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button(importTitle) {
                    guard let (snapshot, plan) = review, !stale, !preview, bound != nil || source != nil, WorkspaceAccess.shared.enabled else { return }
                    do {
                        try store.apply(snapshot, reviewed: plan, selectedStatuses: selectedStatuses, selectedMonitors: selectedMonitors)
                        for change in plan.statusChanges where selectedStatuses.contains(change.id) { staleChanged?(change.local) }
                        applied()
                        dismiss()
                    }
                    catch { self.review = nil; self.error = t("Import failed. Check local storage and preview again.", "导入失败，请检查本地存储并重新预览。") }
                }.disabled(preview || stale || review == nil || (review?.1.hasChanges != true && selectedStatuses.isEmpty && selectedMonitors.isEmpty))
            }
        }.padding(22).frame(width: 610, height: (review?.1.monitorGroups.isEmpty == false ? 610 : 510) + (polling?.paused != nil ? 36 : 0))
        .onAppear {
            if let snapshot = review?.0, let bound, polling?.isCurrent(snapshot, address: bound.address, reviewID: bound.reviewID) == true {
                polling?.reviewed(snapshot)
            }
        }
        .alert(confirmTitle, isPresented: $confirmChecks) {
            Button(t("Start checks", "开始检查")) { begin(cadence) }
            Button(t("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(confirmMessage + "\n" + (source ?? address))
        }
        .task(id: ticket) {
            guard let id = ticket, !preview, WorkspaceAccess.shared.enabled else { return }
            defer { if ticket == id { ticket = nil } }
            let target = address
            do {
                let result = try await ResearchSnapshot.fetch(target, client: .live)
                guard !Task.isCancelled, ticket == id, address == target, WorkspaceAccess.shared.enabled else { return }
                selectedStatuses = []; selectedMonitors = []
                bound = nil
                source = try? ResearchSnapshot.request(target).url?.absoluteString
                review = (result, result.plan(for: store))
            } catch {
                if !Task.isCancelled && ticket == id { self.error = t("Fetch failed or invalid Sidegleam research export.", "获取失败或文件不是有效的 Sidegleam 研究导出。") }
            }
        }
    }

    private func monitorGroup(_ group: ResearchSnapshot.MonitorGroup) -> some View {
        let count = group.missing.count { selectedMonitors.contains(group.key($0)) }
        return VStack(alignment: .leading, spacing: 6) {
            Text(group.local.symbol + " · " + group.local.stanceDay + " · " + group.id).font(.callout.bold()).textSelection(.enabled)
            ForEach(group.revisions) { change in
                let key = group.key(change.local)
                Toggle(isOn: Binding(get: { selectedMonitors.contains(key) }, set: { on in
                    if on { selectedMonitors.insert(key) } else { selectedMonitors.remove(key) }
                })) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(t("Source update · ", "更新来源记录 · ") + change.local.metric + " · " + change.id).bold()
                        Text(t("Personal record · ", "个人记录 · ") + change.local.latest).foregroundStyle(.secondary)
                        if let old = change.local.sourceReading {
                            Text(t("Previous source · ", "原来源 · ") + old.day + " · " + old.reading.label(chinese: chinese))
                            Text(old.latest).foregroundStyle(.secondary)
                        }
                        Text(t("New source · ", "新来源 · ") + change.source.day + " · " + change.source.reading.label(chinese: chinese))
                        Text(change.source.latest)
                    }.fixedSize(horizontal: false, vertical: true)
                }.toggleStyle(.checkbox).disabled(stale)
            }
            if !group.missing.isEmpty {
                Text(t("New items / available slots · ", "已选新增项 / 剩余名额 · ") + "\(count)/\(group.remaining)").font(.caption)
            }
            ForEach(group.missing) { item in
                let key = group.key(item)
                Toggle(isOn: Binding(get: { selectedMonitors.contains(key) }, set: { on in
                    if on { selectedMonitors.insert(key) } else { selectedMonitors.remove(key) }
                })) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(item.metric).bold()
                        Text([item.thesis.label(chinese: chinese), item.theme, item.nextCheck ?? "", item.id].filter { !$0.isEmpty }.joined(separator: " · "))
                        if !item.trigger.isEmpty { Text(t("Trigger · ", "触发条件 · ") + item.trigger) }
                        if !item.latest.isEmpty { Text(t("Latest · ", "最新记录 · ") + item.latest) }
                        if let reading = item.reading {
                            Text(t("Source reading · ", "来源读数 · ") + reading.label(chinese: chinese) + "  " + (item.readingAsOf ?? ""))
                                .foregroundStyle(.secondary)
                        }
                    }.fixedSize(horizontal: false, vertical: true)
                }.toggleStyle(.checkbox).disabled(stale || (count >= group.remaining && !selectedMonitors.contains(key)))
            }
        }
    }

    private var importTitle: String {
        if !selectedMonitors.isEmpty || review?.1.monitorGroups.isEmpty == false && review?.1.hasChanges == false {
            return review?.1.hasChanges == true ? t("Import additions and selections", "导入新增及所选内容") : t("Apply selection", "应用所选内容")
        }
        if let plan = review?.1, !plan.hasChanges, !plan.statusChanges.isEmpty {
            return t("Apply selected flags", "应用所选状态")
        }
        return selectedStatuses.isEmpty ? t("Import additions", "导入新增内容") : t("Import additions and flags", "导入新增内容及所选状态")
    }

    private func statusRow(_ item: ResearchSnapshot.StatusChange) -> some View {
        Toggle(isOn: Binding(get: { selectedStatuses.contains(item.id) }, set: { on in
            if on { selectedStatuses.insert(item.id) } else { selectedStatuses.remove(item.id) }
        })) {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(item.local.symbol).bold()
                    Text(item.local.stanceDay).monospacedDigit()
                    Text(item.local.stance.label(chinese: chinese))
                    Spacer()
                    Text(item.stale ? t("Active → Stale", "进行中 → 已过期") : t("Stale → Active", "已过期 → 进行中"))
                }
                Text(item.local.company + " · " + item.id).font(.caption).foregroundStyle(.secondary).lineLimit(1).help(item.id)
            }
        }.toggleStyle(.checkbox).disabled(stale)
    }

    /// An automatic review must match the running session, its source, export time and content.
    private var stale: Bool {
        guard let bound else { return polling?.address != nil }
        guard let polling, let snapshot = review?.0 else { return true }
        return !polling.isCurrent(snapshot, address: bound.address, reviewID: bound.reviewID)
    }

    private var confirmTitle: String {
        cadence == .daily ? t("Check this source every 24 hours?", "每 24 小时检查此来源？") : t("Check this source hourly?", "每小时检查此来源？")
    }

    private var confirmMessage: String {
        guard cadence == .daily else {
            return t("Starting in one hour, send a GET to this address hourly across Personal tabs. Only the latest preview stays in memory. Import requires approval. Stop in Research or exit Personal.", "一小时后开始，在个人空间各页每小时向此地址发送一次 GET 请求。仅在内存保留最新预览，导入仍需确认。可在研究页停止或退出个人空间。")
        }
        return t("Starting 24 hours after approval, send a GET to this address every 24 hours across Personal tabs. Intervals count from approval, not calendar days. After sleep, one check runs and the next is due 24 hours after it. Failures and conflicts pause without automatic retry. Only the latest preview stays in memory. Import requires approval. Stop in Research or exit Personal.", "确认 24 小时后开始，在个人空间各页每 24 小时向此地址发送一次 GET 请求。按确认时刻计时，不按自然日。唤醒后至多检查一次，下次在该次检查 24 小时后。失败或冲突即暂停，不自动重试。仅在内存保留最新预览，导入仍需确认。可在研究页停止或退出个人空间。")
    }

    /// Approves checks only for the address that produced the reviewed manual preview.
    private func begin(_ cadence: ResearchPolling.Cadence) {
        guard let polling, let snapshot = review?.0, let source, !preview, bound == nil, polling.address == nil,
              (try? ResearchSnapshot.request(address).url?.absoluteString) == source else { return }
        polling.start(address: source, reviewed: snapshot, now: .now, cadence: cadence)
        if let active = polling.address { bound = Bound(address: active, reviewID: polling.reviewID) }
    }

    private func scheduled(_ session: ResearchPolling, origin: String) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(origin).lineLimit(1).truncationMode(.middle).help(origin)
            HStack {
                if let reason = session.paused {
                    Text(reason == .failed ? t("Paused · fetch failed", "已暂停 · 获取失败") : t("Paused · conflicting export", "已暂停 · 导出版本冲突")).foregroundStyle(.orange)
                    if session.busy { ProgressView().controlSize(.small) }
                } else if session.busy { ProgressView().controlSize(.small) }
                else if let next = session.next {
                    if session.cadence == .daily {
                        // Show the date so a check tomorrow is not mistaken for one later today.
                        Text(t("Every 24 hours · Next check", "每 24 小时 · 下次检查"))
                        Text(next.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: chinese ? "zh_Hans_CN" : "en_US"))))
                    } else {
                        Text(t("Hourly · Next check", "每小时 · 下次检查"))
                        Text(next.formatted(.dateTime.hour().minute().locale(Locale(identifier: chinese ? "zh_Hans_CN" : "en_US"))))
                    }
                }
                Spacer()
                if stale, let latest = session.latest, let active = session.address {
                    Button(t("Review latest", "查看最新版本")) {
                        selectedStatuses = []; selectedMonitors = []
                        review = (latest, latest.plan(for: store))
                        bound = Bound(address: active, reviewID: session.reviewID)
                        source = nil
                        error = nil
                        if session.isCurrent(latest, address: active, reviewID: session.reviewID) { session.reviewed(latest) }
                    }
                }
                if session.paused != nil {
                    // One GET to the approved address above through the session's own check. Stays paused until trusted.
                    Button(t("Retry and resume", "重试并恢复")) {
                        guard !preview, !session.busy else { return }
                        session.retry(at: .now)
                    }.disabled(preview || session.busy)
                }
                Button(t("Stop and clear", "停止并清除缓存")) { session.stop(); dismiss() }
            }
            if session.paused != nil {
                Text(retryNote(session)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Text(t("Select flags and monitoring items to include them.", "请勾选需要导入的状态变更和跟踪项。")).foregroundStyle(.secondary)
        }
    }

    private func retryNote(_ session: ResearchPolling) -> String {
        if session.busy {
            return t("Retrying once. Checks stay paused until a trusted result arrives.", "正在重试一次。收到可信结果前保持暂停。")
        }
        let cadence = session.cadence == .daily ? t("every 24 hours", "每 24 小时") : t("hourly", "每小时")
        return t("Retry sends one GET to the address above. Only the same or a newer export resumes checks \(cadence), counted from the retry. A newer export waits for Review latest. Failures and conflicts stay paused.",
                 "重试会向上方地址发送一次 GET。仅当导出与当前版本相同或更新时，才从重试时刻起恢复\(cadence)检查，新版本需点“查看最新版本”。失败或冲突仍保持暂停。")
    }

    private func metric(_ name: String, _ value: Int) -> some View {
        VStack(alignment: .leading) {
            Text(name).foregroundStyle(.secondary).font(.caption)
            Text(String(value)).font(.title2.bold().monospacedDigit())
        }.padding(10).frame(maxWidth: .infinity, alignment: .leading).background(.secondary.opacity(0.1), in: .rect(cornerRadius: 8))
    }
}
