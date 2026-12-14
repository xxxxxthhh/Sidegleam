import SwiftUI

struct EarningsAfterHoursHistoryView: View {
    let window: EarningsAfterHoursHistory
    let chinese: Bool
    let client: WebClient
    let archive: EarningsHistoryArchive
    let canFetch: Bool
    var retry: EarningsHistoryRetry? = nil
    var calendarStore: EarningsStore? = nil
    var now = Date()
    @State private var reviewed: EarningsHistoryArchive.Mismatch?
    @State private var confirmRetry = false
    @State private var confirming = false
    @State private var running = false
    @State private var pending: (EarningsHistoryArchive.Lookup, EarningsAfterHoursHistory.Observation)?
    private var outdated: String {
        t("The saved copy changed or has a later bar. Fetch again to review.", "本机快照已变化或包含更晚的行情，请重新查询核对。")
    }
    @State private var message: String?

    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            let saved = archive.reading(window)
            let result = pending.flatMap { lookup, value in
                archive.accepts(value, for: window, lookup: lookup, enabled: WorkspaceAccess.shared.enabled) ? value : nil
            }
            if pending != nil && result == nil {
                Text(outdated).font(.caption).fixedSize(horizontal: false, vertical: true)
            }
            if let mismatch = archive.mismatch(window) {
                Text(mismatch.changedClose
                     ? t("The regular close changed. The saved return is hidden.", "常规收盘价已变更，已隐藏原快照的涨跌幅。")
                     : t("The saved reading no longer matches this session.", "原快照与当前盘后时段不匹配。"))
                    .font(.caption).fixedSize(horizontal: false, vertical: true)
                Button(t("Remove outdated copy…", "移除失效快照…"), role: .destructive) { reviewed = mismatch }
                    .controlSize(.small).disabled(running)
                    .alert(t("Remove the outdated local copy?", "移除失效的本机快照？"),
                           isPresented: Binding(get: { reviewed != nil }, set: { if !$0 { reviewed = nil } }), presenting: reviewed) { snapshot in
                        Button(t("Cancel", "取消"), role: .cancel) {}
                        Button(t("Remove", "移除"), role: .destructive) {
                            archive.removeMismatch(snapshot, for: window)
                        }
                    } message: { _ in
                        Text(window.symbol + " · " + window.day + t(" ET. This cannot be undone. No new request will be sent.", " 美东时间。移除后无法撤销，不会自动请求行情。"))
                    }
            }
            if let reading = result ?? saved {
                if result != nil, saved != reading {
                    Text(t("Temporary lookup · save to update the list", "临时查询 · 保存后用于列表")).font(.caption).foregroundStyle(.secondary)
                }
                EarningsHistoryReading(window: window, observation: reading, chinese: chinese)
                HStack {
                    if saved == reading {
                        Label(t("Saved locally", "已保存到本机"), systemImage: "checkmark.circle").font(.caption)
                    } else if !archive.blocked, let (lookup, _) = pending {
                        Button(!archive.contains(window.eventID) ? t("Save on this Mac", "保存到本机") : t("Replace saved reading", "替换已存快照")) {
                            if archive.saveLookup(reading, for: window, lookup: lookup, enabled: WorkspaceAccess.shared.enabled) {
                                pending = nil
                                message = nil
                            } else {
                                message = archive.failed ? t("Could not save the local copy.", "本机快照保存失败。") : outdated
                            }
                        }.controlSize(.small)
                    }
                    if saved != nil {
                        Button(t("Remove saved copy", "移除本机快照"), role: .destructive) {
                            if retry?.window == window { retry?.stop() }
                            pending = nil
                            archive.remove(window.eventID)
                        }.controlSize(.small)
                    }
                }.disabled(running)
                if let retry, let calendarStore, retry.window == nil, saved == reading, !reading.complete,
                   now + 3600 <= window.end + 86400 {
                    Button(t("Retry missing late bars hourly…", "每小时尝试补齐末段…")) { confirmRetry = true }
                        .controlSize(.small).disabled(running)
                        .alert(t("Retry this saved session?", "自动补齐这场盘后行情？"), isPresented: $confirmRetry) {
                            Button(t("Cancel", "取消"), role: .cancel) {}
                            Button(t("Start", "开启")) {
                                pending = nil
                                retry.start(window, store: calendarStore)
                            }
                        } message: {
                            Text(window.symbol + " · " + window.day + t(" ET. Starting in one hour, send this session range, listing and saved key to Twelve Data up to 3 times across Personal tabs. Credits may apply. Only later bars replace the saved reading. Stops within 24 hours of session end or when you leave Personal.", " 美东时间。一小时后开始，跨个人空间标签页每小时向 Twelve Data 发送该时段、代码及已存密钥，最多 3 次，可能消耗额度。仅用更晚的行情更新本机快照。盘后结束满 24 小时或退出个人空间即停止。"))
                        }
                }
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            if canFetch, retry?.window != window {
                Button(running ? t("Fetching…", "获取中…") : t("Fetch 5-minute after-hours history…", "获取盘后五分钟历史…")) { confirming = true }
                    .controlSize(.small).disabled(running)
            }
        }
        .modifier(EarningsActivityHold(active: confirming || confirmRetry || running || reviewed != nil))
        .alert(t("Fetch one after-hours session?", "获取这一天的盘后行情？"), isPresented: $confirming) {
            Button(t("Cancel", "取消"), role: .cancel) {}
            Button(t("Fetch", "获取")) { running = true }
        } message: {
            Text(window.symbol + " · " + window.day + t(" ET. Sends the listing, session range and saved API key to Twelve Data. Requires extended-hours access and may consume credits. Temporary unless you choose to save it locally.", " 美东时间。将向 Twelve Data 发送代码、交易时段范围及已保存的密钥。需要延长时段权限，可能消耗额度。仅在选择保存后写入本机。"))
        }
        .task(id: running) {
            guard running else { return }
            defer { running = false }
            message = nil
            pending = nil
            let lookup = archive.beginLookup(window)
            do {
                guard canFetch, WorkspaceAccess.shared.enabled, let key = try Vault.read("twelveData"), !key.isEmpty else {
                    message = t("Save a Twelve Data key in Markets first.", "请先在行情中保存 Twelve Data 密钥。")
                    return
                }
                let value = try await window.fetch(key: key, client: client)
                guard !Task.isCancelled, WorkspaceAccess.shared.enabled else { return }
                guard archive.accepts(value, for: window, lookup: lookup, enabled: WorkspaceAccess.shared.enabled) else {
                    message = outdated
                    return
                }
                pending = (lookup, value)
            } catch EarningsAfterHoursHistory.TrackingError.basisMismatch {
                guard !Task.isCancelled, WorkspaceAccess.shared.enabled else { return }
                message = t("The last regular five-minute close differs from the daily close by more than 25%. Check price adjustments. No update saved.", "常规时段最后一根五分钟线与日线收盘价相差超过 25%，请核对复权口径。本次未保存。")
            } catch {
                guard !Task.isCancelled else { return }
                message = t("No verified update. Check extended-hours access, credits and coverage.", "未取得可核验的新数据，请检查延长时段权限、额度与覆盖范围。")
            }
        }
        .onDisappear { running = false; pending = nil; message = nil }
    }
}

struct EarningsLiveHistoryView: View {
    let window: EarningsAfterHoursHistory
    let retry: EarningsHistoryRetry
    let store: EarningsStore
    let now: Date
    let chinese: Bool
    @State private var confirm = false
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        if retry.window == window {
            VStack(alignment: .leading, spacing: 4) {
                Text(now >= window.end ? t("Waiting for closing confirmation", "待收市复核") : t("Tracking · preliminary", "追踪中 · 临时观察"))
                    .foregroundStyle(.secondary)
                if let value = retry.provisional {
                    Text(t("5-minute bars · ", "五分钟线 · ") + EarningsImpact.percent(value.change) + " · " + EarningsFormat.eps(value.price, currency: "USD")).bold()
                    Text(t("Last bar ended locally at ", "末根结束于本地 ") + value.ended.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: chinese ? "zh_CN" : "en_US"))))
                    if now.timeIntervalSince(value.ended) > 1800 { Text(t("Delayed observation", "行情滞后")).foregroundStyle(.orange) }
                }
            }.font(.caption).monospacedDigit()
        } else {
            Button(t("Track this after-hours session…", "追踪本场盘后行情…")) { confirm = true }
                .controlSize(.small)
                .modifier(EarningsActivityHold(active: confirm))
                .alert(t("Track and save after confirmation?", "追踪并在收市复核后保存？"), isPresented: $confirm) {
                    Button(t("Cancel", "取消"), role: .cancel) {}
                    Button(t("Start tracking", "开始追踪")) { retry.track(window, store: store) }
                } message: {
                    Text(window.symbol + " · " + window.day + t(" ET. Send this listing, time range and saved key to Twelve Data now and every 15 minutes across Personal tabs. Up to 16 requests including a check 10 minutes after extended close. Credits may apply. Only the closing check saves a reading locally. Stop in Earnings or leave Personal.", " 美东时间。现在及其后每 15 分钟跨个人空间标签页向 Twelve Data 发送代码、时段和已存密钥。最多 16 次，含盘后结束 10 分钟后的复核，可能消耗额度。仅复核通过后保存到本机。可在财报页停止或退出个人空间。"))
                }
        }
    }
}

struct EarningsHistoryReading: View {
    let window: EarningsAfterHoursHistory
    let observation: EarningsAfterHoursHistory.Observation
    let chinese: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text((observation.complete ? (chinese ? "盘后历史 · " : "After-hours history · ") : (chinese ? "盘后历史（末段缺失）· " : "After-hours (partial) · ")) + EarningsImpact.percent(observation.change)).bold()
            Text(window.symbol + " · " + window.day + " ET · " + EarningsFormat.eps(window.base, currency: "USD") + " → " + EarningsFormat.eps(observation.price, currency: "USD"))
            Text((chinese ? "末根五分钟线结束于本地 " : "Last 5-minute bar ended locally at ") + observation.ended.formatted(.dateTime.month().day().hour().minute().locale(Locale(identifier: chinese ? "zh_CN" : "en_US"))))
            if !observation.complete {
                Text(chinese ? "末段缺数据，非最终盘后价" : "Late data missing. This is a partial observation.").foregroundStyle(.orange)
            }
        }.font(.system(size: 11)).monospacedDigit().fixedSize(horizontal: false, vertical: true)
    }
}
