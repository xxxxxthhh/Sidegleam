import AppKit
import SwiftUI

extension TaskBoardModel.Notice {
    func message(chinese: Bool) -> String {
        func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
        return switch self {
        case .quarantined: tr("The task file could not be read. It was kept as tasks.corrupt.json and a new list was started.", "无法读取任务文件，已保留为 tasks.corrupt.json 并新建了列表。")
        case .unsupported(let v): tr("The task file is from a newer version (\(v)). Changes will not be saved.", "任务文件来自更新的版本（\(v)）。更改不会被保存。")
        case .loadFailed: tr("Tasks could not be loaded. Changes will not be saved.", "无法加载任务。更改不会被保存。")
        case .saveFailed: tr("Saving failed. Recent changes may be lost.", "保存失败，最近的更改可能丢失。")
        }
    }
}

/// Tasks feature root. Local tasks are the default mode; Apple Reminders is a separate mode that does
/// nothing (no store, no permission request) until the user clicks Connect inside it.
struct TasksView: View {
    let chinese: Bool

    private enum Mode: Hashable { case local, reminders }

    @State private var mode: Mode = .local
    @State private var board = TaskBoardModel()
    let reminders: RemindersModel
    /// Local `yyyy-MM-dd`, owned by the workspace and re-read on wake, day change, time-zone change and activation.
    /// Only this value changes, so filters, drafts, the open editor and pending reminder writes stay.
    let today: String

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
                LocalTasksPane(chinese: chinese, board: board, today: today)
            case .reminders:
                RemindersPane(chinese: chinese, model: reminders, board: board)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { board.loadIfNeeded() }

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
    let today: String

    @State private var title = ""
    @State private var hasDue = false
    @State private var due = Date()
    @State private var priority: TaskPriority = .none
    @State private var filter = TaskFilter()
    @State private var editing: LocalTask?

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
        let text = n.message(chinese: chinese)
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

struct ReminderProgressBar: View {
    let progress: ReminderProgress
    let chinese: Bool
    var scope: String? = nil

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                Circle().stroke(.secondary.opacity(0.22), lineWidth: 3)
                Circle().trim(from: 0, to: progress.fraction).stroke(Color.accentColor, style: .init(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }.frame(width: 22, height: 22).accessibilityHidden(true)
            Text((scope ?? (chinese ? "提醒事项" : "Reminders")) + (chinese ? " · 今日" : " · Today"))
            Text("\(progress.done)/\(progress.total)").bold()
            if progress.overdue > 0 {
                Text((chinese ? "逾期 " : "Overdue ") + String(progress.overdue)).foregroundStyle(.orange)
            }
            if progress.pending > 0 {
                Text((chinese ? "待写入 " : "Pending ") + String(progress.pending)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }.font(.callout.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
            .accessibilityElement(children: .combine)
            .help(chinese ? "今日完成（含待写入）与仍逾期、今天到期的提醒事项" : "Completed today including pending changes, plus open overdue and due-today reminders")
    }
}

struct ReminderListChooser: View {
    let chinese: Bool
    let model: RemindersModel
    let close: () -> Void
    @State private var draft: Set<String>
    @State private var all: Bool
    @State private var remember: Bool

    init(chinese: Bool, model: RemindersModel, close: @escaping () -> Void) {
        self.chinese = chinese
        self.model = model
        self.close = close
        // A remembered scope only preselects the first choice after Connect; Load reminders is still required.
        _draft = State(initialValue: model.listIDs ?? (model.scopeConfirmed ? [] : model.rememberedSelection))
        _all = State(initialValue: model.scopeConfirmed ? model.listIDs == nil : model.remembersAll)
        _remember = State(initialValue: model.rememberedLists != nil)
    }

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }
    private var available: Set<String> { Set(model.lists.map(\.id)) }
    private var missing: Set<String> { draft.subtracting(available) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(model.scopeConfirmed ? tr("Reminder lists", "提醒事项列表") : tr("Choose lists to read", "选择要读取的列表")).font(.headline)
            if !model.scopeConfirmed {
                Text(tr("Only list names and sources are shown. Choose a scope before loading reminders or today's progress.", "目前仅展示列表名称与来源。确认范围后才会读取提醒事项和今日完成进度。"))
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Picker(tr("Scope", "范围"), selection: $all) {
                Text(tr("All lists", "所有列表")).tag(true)
                Text(tr("Selected lists", "指定列表")).tag(false)
            }.labelsHidden().pickerStyle(.segmented)
            if all {
                Text(tr("Includes newly added lists.", "包含以后新增的列表。")).foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(model.lists) { list in
                            Toggle(list.label(in: model.lists), isOn: Binding(
                                get: { draft.contains(list.id) },
                                set: { if $0 { draft.insert(list.id) } else { draft.remove(list.id) } }
                            )).toggleStyle(.checkbox)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(4)
                }.frame(height: 140)
                if !missing.isEmpty {
                    Button(tr("Remove unavailable lists", "移除不可用列表") + " (\(missing.count))") { draft.formIntersection(available) }
                }
            }
            if model.canRememberLists {
                Toggle(tr("Remember this choice on this Mac", "在这台 Mac 上记住此选择"), isOn: Binding(
                    get: { remember },
                    set: { remember = $0; if !$0 { model.forgetLists() } }
                )).toggleStyle(.checkbox)
                    .help(tr("Saves only list identifiers or All lists. Next time it is preselected after you connect. Turn off to forget it.",
                             "仅保存列表标识符或“所有列表”，下次连接后预先选中。关闭即忘记。"))
            }
            if model.scopeConfirmed {
                Text(tr("Changing lists cancels pending completions and clears Undo.", "切换列表将取消待写入项并清空撤销记录。")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                Button(tr("Refresh list names", "刷新列表名称")) { Task { await model.reload() } }
            }
            HStack {
                if !all { Text(tr("Selected", "已选") + " · \(draft.count)").monospacedDigit() }
                Spacer()
                Button(model.scopeConfirmed ? tr("Cancel", "取消") : tr("Disconnect", "断开连接"), action: close).keyboardShortcut(.cancelAction)
                Button(model.scopeConfirmed ? tr("Apply", "应用") : tr("Load reminders", "读取提醒事项")) {
                    let ids = all ? nil : draft
                    if model.scopeConfirmed { close() }
                    Task { await model.selectLists(ids, remember: remember) }
                }.keyboardShortcut(.defaultAction).disabled(!all && (draft.isEmpty || !missing.isEmpty))
            }
        }.padding(16).frame(width: 345)
    }
}

struct RemindersPane: View {
    @State private var choosingLists = false
    let chinese: Bool
    let model: RemindersModel
    let board: TaskBoardModel

    @State private var confirmWriteBack = false
    @State private var confirmCopyAll = false
    @State private var filter = TaskFilter()

    private func tr(_ en: String, _ zh: String) -> String { chinese ? zh : en }

    var body: some View {
        VStack(spacing: 0) {
            if !model.connected {
                gate
            } else {
                switch model.access {
                case .full:
                    if model.scopeConfirmed {
                        connected
                    } else {
                        if let failure = model.failure { failureBar(failure) }
                        ReminderListChooser(chinese: chinese, model: model) { model.disconnect() }
                    }
                case .notDetermined: gate
                case .denied, .writeOnly, .restricted: blocked
                }
            }
        }
        .onAppear { model.refreshAccess() }
        .onDisappear {
            model.cancelPending()
            if model.connected && !model.scopeConfirmed { model.disconnect() }
        }
        .confirmationDialog(tr("Allow completing reminders from Sidegleam?", "允许 Sidegleam 完成提醒事项？"),
                            isPresented: $confirmWriteBack, titleVisibility: .visible) {
            Button(tr("Allow for this session", "本次运行允许")) { model.writeBackConsent = true }
            Button(tr("Cancel", "取消"), role: .cancel) {}
        } message: {
            Text(tr("Checking a reminder writes to Apple Reminders after 1.5 seconds. Click it again or leave the pane before then to cancel. Permission expires when you quit.",
                    "勾选后 1.5 秒写入系统提醒事项。期间再次点击或离开面板可取消。退出应用后此许可失效。"))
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
             text: tr("Connect requests full macOS access and lists available calendars. You choose which lists to read before Sidegleam loads any reminders.",
                      "连接时 macOS 会请求提醒事项的完整访问权限。Sidegleam 先列出可用列表，确认范围后才读取提醒事项。")) {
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
                Button(tr("Check again", "重新检查")) { Task { await model.reload() } }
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
                Picker(tr("Minimum priority", "最低优先级"), selection: $filter.minimumPriority) {
                    ForEach(TaskPriority.allCases, id: \.self) { priority in
                        Text(priority == .none ? tr("Any", "不限") : priority.title(chinese: chinese)).tag(priority)
                    }
                }.fixedSize()
            }.padding(.horizontal, 20).padding(.top, 10)
            HStack(spacing: 10) {
                Button {
                    choosingLists = true
                } label: {
                    Label(model.listLabel(chinese: chinese) ?? tr("All lists", "所有列表"), systemImage: "checklist")
                        .lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                }.popover(isPresented: $choosingLists) {
                    ReminderListChooser(chinese: chinese, model: model) { choosingLists = false }
                }
                Spacer()
                Toggle(tr("Allow completing reminders", "允许完成提醒事项"), isOn: Binding(
                    get: { model.writeBackConsent },
                    set: { on in if on { confirmWriteBack = true } else { model.writeBackConsent = false } }))
                    .toggleStyle(.switch)
                Button(tr("Copy shown to local tasks…", "复制当前显示到本地任务…")) { confirmCopyAll = true }
                    .disabled(ReminderCopy.eligible(from: filter.apply(model.items), existing: board.list).isEmpty)
                Button(tr("Refresh", "刷新")) { Task { await model.reload() } }.disabled(model.loading)
                    .keyboardShortcut("r", modifiers: .command)
                    .help(tr("Reload reminders from the connected lists (⌘R)", "重新读取已连接的提醒事项列表（⌘R）"))
                Button(tr("Disconnect", "断开")) { model.disconnect() }
            }
            .padding(.horizontal, 20).padding(.vertical, 10)
            Divider()
            if let progress = model.progress {
                ReminderProgressBar(progress: progress, chinese: chinese, scope: model.listLabel(chinese: chinese)).padding(.horizontal, 20).padding(.vertical, 8)
            }
            if let f = model.failure { failureBar(f) }
            list
            if !model.pending.isEmpty {
                HStack {
                    Text(tr("Pending completion", "等待写入") + " · " + String(model.pending.count))
                    Button(tr("Cancel pending", "取消待写入项")) { model.cancelPending() }
                    Spacer()
                }.font(.callout).padding(.horizontal, 20).padding(.vertical, 8).background(.bar)
            }
            if model.lastUndo != nil {
                HStack {
                    Text(tr("Reminder completed in the Reminders app.", "已在“提醒事项”App 中完成该提醒。")).font(.callout)
                    Button(tr("Undo", "撤销")) { model.undoCompletion() }
                    Spacer()
                }
                .padding(.horizontal, 20).padding(.vertical, 8).background(.bar)
            }
        }
    }

    private func failureBar(_ f: RemindersError) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(model.unavailableLists ? tr("A selected list is unavailable. Review your selection.", "部分已选列表不可用，请重新选择。") : f == .accessLost ? tr("Access to Reminders was revoked.", "对提醒事项的访问已被撤销。")
                 : tr("The Reminders request failed. Try again.", "提醒事项请求失败，请重试。")).font(.callout)
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 8).background(Color.orange.opacity(0.12))
    }

    @ViewBuilder private var list: some View {
        // The model's current local day, not the loaded one: after a missed or failed cross-day read the rows regroup.
        let groups = TaskBoardLogic.grouped(filter.apply(model.items), today: model.todayStamp)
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
            let pending = model.pending[item.id] != nil
            Button { model.toggleCompletion(item.id) } label: {
                Image(systemName: pending ? "clock.badge.checkmark" : (item.isDone ? "checkmark.circle.fill" : "circle")).font(.title3)
            }
            .accessibilityLabel(pending ? tr("Cancel completion", "取消完成") : (item.isDone ? tr("Reopen", "重新打开") : tr("Complete", "完成")))
            .buttonStyle(.plain).disabled(!model.canWriteBack)
            .help(model.canWriteBack ? (pending ? tr("Click again to cancel", "再次点击取消") : "") : tr("Turn on “Allow completing reminders” to change reminders.", "打开“允许完成提醒事项”后才能修改提醒事项。"))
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
