import AppKit
import SwiftUI

/// Tasks feature root. Local tasks are the default mode; Apple Reminders is a separate mode that does
/// nothing (no store, no permission request) until the user clicks Connect inside it.
struct TasksView: View {
    let chinese: Bool

    private enum Mode: Hashable { case local, reminders }

    @State private var mode: Mode = .local
    @State private var board = TaskBoardModel()
    @State private var reminders: RemindersModel?

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("", selection: $mode) {
                    Text(tr("Local tasks", "本地任务")).tag(Mode.local)
                    Text(tr("Apple Reminders", "Apple 提醒事项")).tag(Mode.reminders)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 320)
                Spacer()
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            Divider()
            switch mode {
            case .local:
                LocalTasksPane(chinese: chinese, board: board)
            case .reminders:
                if let reminders {
                    RemindersPane(chinese: chinese, model: reminders, board: board)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { board.loadIfNeeded() }
        .onChange(of: mode) { _, new in
            if new == .reminders, reminders == nil {
                reminders = RemindersModel(provider: EventKitRemindersProvider())
            }
        }
    }
}

private func dayLabel(_ day: String?, chinese: Bool) -> String? {
    guard let day, let date = DayStamp.date(from: day) else { return nil }
    return date.formatted(.dateTime.month(.abbreviated).day().year().locale(Locale(identifier: chinese ? "zh-Hans" : "en_US")))
}

private struct PriorityBadge: View {
    let priority: TaskPriority
    let chinese: Bool
    var body: some View {
        if priority != .none {
            Text(priority.title(chinese: chinese))
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(priority == .high ? Color.red.opacity(0.18) : Color.secondary.opacity(0.16), in: Capsule())
                .foregroundStyle(priority == .high ? Color.red : Color.secondary)
        }
    }
}

private struct GroupHeader: View {
    let group: DueGroup
    let count: Int
    let chinese: Bool
    var body: some View {
        HStack {
            Text(group.title(chinese: chinese)).font(.headline)
                .foregroundStyle(group == .overdue ? Color.red : Color.primary)
            Text("\(count)").font(.caption).foregroundStyle(.secondary)
            Spacer()
        }
        .padding(.top, 6)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Local tasks

private struct LocalTasksPane: View {
    let chinese: Bool
    let board: TaskBoardModel

    @State private var title = ""
    @State private var hasDue = false
    @State private var due = Date()
    @State private var priority: TaskPriority = .none
    @State private var filter = TaskFilter()
    @State private var editing: LocalTask?
    @State private var today = DayStamp.string(from: Date())

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    private var visible: [LocalTask] { filter.apply(board.list.tasks, notes: { $0.notes }) }

    var body: some View {
        VStack(spacing: 0) {
            addBar
            filterBar
            Divider()
            if let notice = board.notice { noticeBar(notice) }
            content
            if board.list.undo != nil { undoBar }
        }
        .sheet(item: $editing) { task in
            TaskEditor(chinese: chinese, task: task) { t, n, d, p in
                _ = board.update(id: task.id, title: t, notes: n, due: d, priority: p)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            today = DayStamp.string(from: Date())
        }
        .onAppear { today = DayStamp.string(from: Date()) }
    }

    private var addBar: some View {
        HStack(spacing: 10) {
            TextField(tr("New task", "新任务"), text: $title)
                .textFieldStyle(.roundedBorder)
                .onSubmit(add)
            Toggle(tr("Due", "截止"), isOn: $hasDue).toggleStyle(.checkbox)
            DatePicker("", selection: $due, displayedComponents: .date)
                .labelsHidden().disabled(!hasDue)
            Picker(tr("Priority", "优先级"), selection: $priority) {
                ForEach(TaskPriority.allCases, id: \.self) { Text($0.title(chinese: chinese)).tag($0) }
            }
            .frame(width: 150)
            Button(tr("Add", "添加"), action: add)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(TaskList.clean(title: title) == nil)
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Picker("", selection: $filter.status) {
                Text(tr("Open", "未完成")).tag(TaskFilter.Status.open)
                Text(tr("Completed", "已完成")).tag(TaskFilter.Status.completed)
                Text(tr("All", "全部")).tag(TaskFilter.Status.all)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 240)
            Picker(tr("Priority at least", "优先级不低于"), selection: $filter.minimumPriority) {
                ForEach(TaskPriority.allCases, id: \.self) { Text($0.title(chinese: chinese)).tag($0) }
            }
            .frame(width: 220)
            TextField(tr("Search", "搜索"), text: $filter.query).textFieldStyle(.roundedBorder).frame(maxWidth: 240)
            if !filter.isDefault { Button(tr("Reset filters", "重置筛选")) { filter = TaskFilter() } }
            Spacer()
            let overdue = TaskBoardLogic.overdueCount(board.list.tasks, today: today)
            if overdue > 0 {
                Text(tr("\(overdue) overdue", "\(overdue) 项已逾期")).font(.callout).foregroundStyle(.red)
            }
        }
        .padding(.horizontal, 20).padding(.bottom, 10)
    }

    @ViewBuilder private var content: some View {
        let groups = TaskBoardLogic.grouped(visible, today: today)
        if groups.isEmpty {
            VStack(spacing: 6) {
                Spacer()
                Text(board.list.tasks.isEmpty ? tr("No tasks yet", "还没有任务") : tr("No tasks match the filters", "没有符合筛选条件的任务"))
                    .font(.title3).foregroundStyle(.secondary)
                if board.list.tasks.isEmpty {
                    Text(tr("Add one above. Tasks are stored only on this Mac.", "在上方添加。任务只保存在这台 Mac 上。"))
                        .font(.callout).foregroundStyle(.tertiary)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(groups, id: \.group) { g in
                        GroupHeader(group: g.group, count: g.rows.count, chinese: chinese)
                        ForEach(g.rows) { task in row(task, group: g.group) }
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
    }

    private func row(_ task: LocalTask, group: DueGroup) -> some View {
        HStack(spacing: 10) {
            Button { board.setCompleted(task.id, !task.isDone) } label: {
                Image(systemName: task.isDone ? "checkmark.circle.fill" : "circle").font(.title3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.isDone ? tr("Mark as not done", "标记为未完成") : tr("Mark as done", "标记为完成"))
            VStack(alignment: .leading, spacing: 2) {
                Text(task.title).strikethrough(task.isDone).foregroundStyle(task.isDone ? .secondary : .primary)
                if !task.notes.isEmpty {
                    Text(task.notes).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            PriorityBadge(priority: task.priority, chinese: chinese)
            if let l = dayLabel(task.due, chinese: chinese) {
                Text(l).font(.callout).foregroundStyle(group == .overdue ? Color.red : Color.secondary)
            }
            Button { editing = task } label: { Image(systemName: "pencil") }
                .buttonStyle(.borderless).accessibilityLabel(tr("Edit", "编辑"))
            Button { board.delete(task.id) } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).accessibilityLabel(tr("Delete", "删除"))
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private var undoBar: some View {
        HStack {
            Text(undoText).font(.callout)
            Button(tr("Undo", "撤销")) { board.undo() }.keyboardShortcut("z", modifiers: .command)
            Spacer()
            Button(tr("Dismiss", "关闭")) { board.dismissUndo() }.buttonStyle(.borderless)
        }
        .padding(.horizontal, 20).padding(.vertical, 8)
        .background(.bar)
    }

    private var undoText: String {
        switch board.list.undo {
        case .completion(_, let previous): previous == nil ? tr("Task completed.", "任务已完成。") : tr("Task reopened.", "任务已重新打开。")
        case .deletion: tr("Task deleted.", "任务已删除。")
        case nil: ""
        }
    }

    private func noticeBar(_ n: TaskBoardModel.Notice) -> some View {
        let text: String = switch n {
        case .quarantined: tr("The task file could not be read. It was kept as tasks.corrupt.json and a new list was started.", "无法读取任务文件，已保留为 tasks.corrupt.json 并新建了列表。")
        case .unsupported(let v): tr("The task file is from a newer version (\(v)). Changes will not be saved.", "任务文件来自更新的版本（\(v)）。更改不会被保存。")
        case .loadFailed: tr("Tasks could not be loaded. Changes will not be saved.", "无法加载任务。更改不会被保存。")
        case .saveFailed: tr("Saving failed. Recent changes may be lost.", "保存失败，最近的更改可能丢失。")
        }
        return HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(text).font(.callout)
            Spacer()
            Button(tr("Dismiss", "关闭")) { board.dismissNotice() }.buttonStyle(.borderless)
        }
        .padding(.horizontal, 20).padding(.vertical, 8).background(Color.orange.opacity(0.12))
    }

    private func add() {
        let day = hasDue ? DayStamp.string(from: due) : nil
        if board.add(title: title, due: day, priority: priority) {
            title = ""; hasDue = false; priority = .none
        }
    }
}

private struct TaskEditor: View {
    let chinese: Bool
    let task: LocalTask
    let onSave: (String, String, String?, TaskPriority) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    @State private var notes: String
    @State private var hasDue: Bool
    @State private var due: Date
    @State private var priority: TaskPriority

    init(chinese: Bool, task: LocalTask, onSave: @escaping (String, String, String?, TaskPriority) -> Void) {
        self.chinese = chinese; self.task = task; self.onSave = onSave
        _title = State(initialValue: task.title)
        _notes = State(initialValue: task.notes)
        _hasDue = State(initialValue: task.due != nil)
        _due = State(initialValue: task.due.flatMap { DayStamp.date(from: $0) } ?? Date())
        _priority = State(initialValue: task.priority)
    }

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Edit task", "编辑任务")).font(.headline)
            TextField(tr("Title", "标题"), text: $title).textFieldStyle(.roundedBorder)
            TextEditor(text: $notes).frame(height: 90)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
            HStack {
                Toggle(tr("Due", "截止"), isOn: $hasDue).toggleStyle(.checkbox)
                DatePicker("", selection: $due, displayedComponents: .date).labelsHidden().disabled(!hasDue)
                Spacer()
                Picker(tr("Priority", "优先级"), selection: $priority) {
                    ForEach(TaskPriority.allCases, id: \.self) { Text($0.title(chinese: chinese)).tag($0) }
                }
                .frame(width: 170)
            }
            HStack {
                Spacer()
                Button(tr("Cancel", "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(tr("Save", "保存")) {
                    onSave(title, notes, hasDue ? DayStamp.string(from: due) : nil, priority)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(TaskList.clean(title: title) == nil)
            }
        }
        .padding(20).frame(width: 460)
    }
}

// MARK: - Apple Reminders

private struct RemindersPane: View {
    let chinese: Bool
    let model: RemindersModel
    let board: TaskBoardModel

    @State private var confirmWriteBack = false
    @State private var confirmCopyAll = false
    @State private var filter = TaskFilter()
    @State private var today = DayStamp.string(from: Date())

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(spacing: 0) {
            if !model.connected {
                gate
            } else {
                switch model.access {
                case .full: connected
                case .notDetermined: gate
                case .denied, .writeOnly, .restricted: blocked
                }
            }
        }
        .onAppear { today = DayStamp.string(from: Date()); model.refreshAccess() }
        .confirmationDialog(tr("Allow completing reminders from Sidegleam?", "允许 Sidegleam 完成提醒事项？"),
                            isPresented: $confirmWriteBack, titleVisibility: .visible) {
            Button(tr("Allow for this session", "本次运行允许")) { model.writeBackConsent = true }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(tr("Checking a reminder here will mark it completed in the Reminders app. This permission is not remembered after you quit.",
                    "在此勾选提醒事项会在“提醒事项”App 中将其标记为已完成。退出后此许可不会保留。"))
        }
        .confirmationDialog(tr("Copy open reminders to local tasks?", "将未完成提醒事项复制为本地任务？"),
                            isPresented: $confirmCopyAll, titleVisibility: .visible) {
            Button(tr("Copy", "复制")) { copy(ReminderCopy.eligible(from: filter.apply(model.items), existing: board.list)) }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(tr("Titles, due days and priorities of the reminders shown are saved in Sidegleam's local task file.",
                    "当前显示的提醒事项的标题、截止日和优先级将保存到 Sidegleam 的本地任务文件。"))
        }
    }

    private var gate: some View {
        info(icon: "checklist", title: tr("Apple Reminders is off", "Apple 提醒事项未启用"),
             text: tr("Sidegleam reads nothing from Reminders until you connect. Connecting asks macOS for full access to your reminders; the data stays in memory and is not copied into local tasks unless you choose to.",
                      "连接之前 Sidegleam 不会读取提醒事项。连接时 macOS 会请求访问提醒事项的完整权限；数据只保留在内存中，除非你选择，否则不会复制到本地任务。")) {
            Button(tr("Connect to Reminders…", "连接提醒事项…")) { Task { await model.connect() } }
                .buttonStyle(.borderedProminent).disabled(model.connecting)
        }
    }

    private var blocked: some View {
        let text: String = switch model.access {
        case .restricted: tr("Access to Reminders is restricted on this Mac (for example by a profile). Sidegleam cannot change this.", "此 Mac 限制了对提醒事项的访问（例如通过配置描述文件），Sidegleam 无法更改。")
        case .writeOnly: tr("macOS currently grants add-only access, which cannot read reminders. Choose Full Access in System Settings.", "macOS 目前只授予了仅添加权限，无法读取提醒事项。请在系统设置中选择完整访问。")
        default: tr("Access to Reminders was denied or revoked. Sidegleam holds no reminder data now. You can allow it again in System Settings > Privacy & Security > Reminders.", "对提醒事项的访问已被拒绝或撤销，Sidegleam 当前不保留任何提醒事项数据。可在“系统设置 > 隐私与安全性 > 提醒事项”中重新允许。")
        }
        return info(icon: "lock.fill", title: tr("Reminders unavailable", "提醒事项不可用"), text: text) {
            HStack {
                if model.access.needsSystemSettings {
                    Button(tr("Open System Settings", "打开系统设置")) {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
                Button(tr("Check again", "重新检查")) { model.refreshAccess() }
            }
        }
    }

    private func info<A: View>(icon: String, title: String, text: String, @ViewBuilder action: () -> A) -> some View {
        VStack(spacing: 12) {
            Spacer()
            Image(systemName: icon).font(.system(size: 36)).foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.semibold))
            Text(text).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 520)
            action()
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    private var connected: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Picker("", selection: $filter.status) {
                    Text(tr("Open", "未完成")).tag(TaskFilter.Status.open)
                    Text(tr("Done here", "此处已完成")).tag(TaskFilter.Status.completed)
                    Text(tr("All", "全部")).tag(TaskFilter.Status.all)
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 260)
                TextField(tr("Search", "搜索"), text: $filter.query).textFieldStyle(.roundedBorder).frame(maxWidth: 220)
                Spacer()
                Toggle(tr("Allow completing reminders", "允许完成提醒事项"), isOn: Binding(
                    get: { model.writeBackConsent },
                    set: { on in if on { confirmWriteBack = true } else { model.writeBackConsent = false } }))
                    .toggleStyle(.switch)
                Button(tr("Copy shown to local tasks…", "复制当前显示到本地任务…")) { confirmCopyAll = true }
                    .disabled(ReminderCopy.eligible(from: filter.apply(model.items), existing: board.list).isEmpty)
                Button(tr("Refresh", "刷新")) { Task { await model.reload() } }.disabled(model.loading)
                Button(tr("Disconnect", "断开")) { model.disconnect() }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
            if let f = model.failure { failureBar(f) }
            list
            if model.lastUndo != nil {
                HStack {
                    Text(tr("Reminder completed in the Reminders app.", "已在“提醒事项”App 中完成该提醒。")).font(.callout)
                    Button(tr("Undo", "撤销")) { model.undoCompletion() }
                    Spacer()
                }
                .padding(.horizontal, 20).padding(.vertical, 8).background(.bar)
            }
        }
        .task { if !model.hasLoaded { await model.reload() } }
    }

    private func failureBar(_ f: RemindersError) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(f == .accessLost ? tr("Access to Reminders was revoked.", "对提醒事项的访问已被撤销。")
                 : tr("The Reminders request failed. Try again.", "提醒事项请求失败，请重试。")).font(.callout)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 8).background(Color.orange.opacity(0.12))
    }

    @ViewBuilder private var list: some View {
        let groups = TaskBoardLogic.grouped(filter.apply(model.items), today: today)
        if model.loading && model.items.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if groups.isEmpty {
            Text(tr("No reminders to show", "没有可显示的提醒事项")).font(.title3).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    ForEach(groups, id: \.group) { g in
                        GroupHeader(group: g.group, count: g.rows.count, chinese: chinese)
                        ForEach(g.rows) { item in row(item, group: g.group) }
                    }
                }
                .padding(.horizontal, 20).padding(.vertical, 12)
            }
        }
    }

    private func row(_ item: ReminderItem, group: DueGroup) -> some View {
        HStack(spacing: 10) {
            Button { model.setCompleted(item.id, !item.isDone) } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle").font(.title3)
            }
            .buttonStyle(.plain).disabled(!model.canWriteBack)
            .help(model.canWriteBack ? "" : tr("Turn on “Allow completing reminders” to change reminders.", "打开“允许完成提醒事项”后才能修改提醒事项。"))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title.isEmpty ? tr("(untitled)", "（无标题）") : item.title).strikethrough(item.isDone)
                if !item.listTitle.isEmpty { Text(item.listTitle).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            PriorityBadge(priority: item.priorityLevel, chinese: chinese)
            if let l = dayLabel(item.dueDay, chinese: chinese) {
                Text(l + (item.dueClock.map { " · " + $0 } ?? "")).font(.callout.monospacedDigit()).foregroundStyle(group == .overdue ? Color.red : Color.secondary)
            }
            Button(tr("Copy", "复制")) { copy([item]) }
                .buttonStyle(.borderless)
                .disabled(board.list.hasCopy(ofReminder: item.id) || item.title.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
    }

    private func copy(_ items: [ReminderItem]) {
        for i in items {
            board.add(title: i.title, due: i.dueDay, priority: i.priorityLevel, copiedFromReminder: i.id)
        }
    }
}
