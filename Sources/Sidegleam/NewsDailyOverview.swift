import SwiftUI

struct DailyOverviewPlan: Equatable {
    let settings: NewsAISettings
    let hour: Int
    let chinese: Bool
    var includeSnippets = false

    var valid: Bool {
        settings.enabled && (0...23).contains(hour) && !settings.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (try? NewsAISettings.validatedEndpoint(settings.endpoint)) != nil
    }
}

enum DailyOverviewStatus {
    case off, waiting, running, saved, skipped, attempted, failed
    func label(_ zh: Bool) -> String {
        switch self {
        case .off: zh ? "关闭" : "Off"
        case .waiting: zh ? "等待时间或合格事件" : "Waiting for time or events"
        case .running: zh ? "正在生成" : "Generating"
        case .saved: zh ? "今日已自动保存" : "Saved today"
        case .skipped: zh ? "今天已有总览，已跳过" : "Already saved today"
        case .attempted: zh ? "今日已尝试，等待下一天" : "Already attempted today"
        case .failed: zh ? "已停止，请检查服务、密钥和归档" : "Stopped. Check provider, key and archive."
        }
    }
}

struct DailyOverviewSheet: View {
    let store: NewsStore
    let chinese: Bool
    @State private var hour = 8
    @State private var includeSnippets = false
    @Environment(\.dismiss) private var dismiss
    private func t(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        let plan = store.dailyPlan ?? DailyOverviewPlan(settings: store.aiSettings, hour: hour, chinese: chinese, includeSnippets: includeSnippets)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(t("Daily news overview", "每日新闻总览")).font(.title2.bold())
                Spacer()
                Button(t("Done", "完成")) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Text(store.dailyStatus.label(chinese)).foregroundStyle(.secondary)
            Divider()
            Stepper(value: $hour, in: 0...23) {
                Text(t("Local time · ", "本地时间 · ") + String(format: "%02d:00", plan.hour) + " · " + TimeZone.current.identifier)
            }.disabled(store.dailyPlan != nil)
            Text(plan.settings.endpoint).textSelection(.enabled)
            Text(plan.settings.model + " · " + (plan.chinese ? "中文" : "English")).font(.callout.monospaced())
            Text(t("While Personal is open, after the selected hour, send up to 40 high and medium ranked event titles and source names from the past 24 hours. This runs across tabs without another preview and can start today. No automatic ranking.", "个人模式打开期间，到点后跨标签页自动发送近 24 小时内最多 40 条重要和一般事件的标题及来源名。无需逐次预览，今天就可能运行。不自动排序。"))
            Toggle(t("Include high-priority feed excerpts", "附带重要事件的订阅摘要"), isOn: Binding(
                get: { plan.includeSnippets }, set: { includeSnippets = $0 }
            )).disabled(store.dailyPlan != nil)
            if plan.includeSnippets {
                Text(t("Each run may also send up to 400 characters from the first matching cached report per high-priority event, including future arrivals. No publisher fetches.", "每次运行还可能发送每条重要事件首篇报道的匹配缓存摘要，最多 400 字符，包含后续新入流事件。不会访问发布方网站。"))
                    .font(.callout).foregroundStyle(.orange)
            } else {
                Text(t("Titles and source names only. No feed excerpts.", "仅标题和来源名，不附订阅摘要。")).font(.callout).foregroundStyle(.secondary)
            }
            Text(t("One attempt per local day in this app session. Provider fees may apply. Results are saved locally in plain text. An existing overview today skips the day. Leaving Personal stops this session’s authorization.", "本次应用运行期间每个本地日最多尝试一次，服务商可能收费。结果以明文自动存入本机。当天已有总览则跳过，退出个人模式后授权失效。"))
            if store.dailyPlan != nil {
                Button(t("Stop daily overview", "停止每日总览")) { includeSnippets = false; store.stopDailyOverview() }
            } else if plan.valid {
                Button(t("Authorize automatic sending and saving this session", "授权本次会话自动发送并保存")) {
                    store.startDailyOverview(plan)
                    includeSnippets = false
                }.buttonStyle(.borderedProminent)
            } else {
                Text(t("Enable News AI and configure a valid endpoint and model first.", "请先开启新闻 AI 并设置有效的服务地址和模型。"))
            }
        }.padding(22).frame(width: 500).fixedSize(horizontal: false, vertical: true)
    }
}
