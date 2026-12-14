# Tasks

Status: implemented in `Sources/Sidegleam/TaskBoard*.swift`; tests in `Tests/SidegleamTests/TaskBoard*Tests.swift`. Mounted only in Personal mode; Demo never creates its models.

## User flow

Two separate modes, chosen with a segmented control at the top. The app always opens on **Local tasks**.

**Local tasks**
- Add (title, optional due day, priority), edit (title, notes, due day, priority), complete/reopen, delete.
- Grouped by due day relative to today: Overdue, Today, Tomorrow, Next 7 days (days 2-7), Later, No due date, Completed. Within a group: priority (high first), due day, creation time, title. Completed: newest first.
- Filters: Open / Completed / All, minimum priority, search over title and notes. An overdue count shows in the filter bar.
- Undo: the latest completion toggle or deletion can be undone (Cmd+Z in the bar, or the Undo button) until the next such change or dismissal. Single level.

**Apple Reminders** (opt-in, in-memory)
- Nothing is read and no EventKit object exists until the user clicks **Connect to Reminders** in every launch, even when macOS already granted full access earlier: a previous OS grant is not app consent, and not even the authorization status is read before the click. When access is still undetermined, Connect triggers the macOS prompt (requires `NSRemindersFullAccessUsageDescription`).
- Shows incomplete reminders grouped the same way, with list name, due day and priority. Refresh and Disconnect are available. **Disconnect** revokes the app's consent: it discards in-flight prompts and fetches (a late result cannot repopulate the list), clears reminders and write-back consent from memory and releases the EventKit store. macOS permission is unchanged; reading again needs a new Connect.
- **Write-back is a separate consent**: the "Allow completing reminders" switch asks for confirmation, is off on every launch and is never persisted. Without it the check buttons are disabled. Completion can be undone from the bar that follows.
- **No copying without a choice**: reminders enter local tasks only through the per-row **Copy** button or the confirmed **Copy shown to local tasks** action. A copy keeps the source reminder identifier so it is not duplicated. Copies are one-way and not synced afterwards.
- Denied, restricted, add-only or revoked access: the pane shows an explanation (with a shortcut to System Settings where the user can fix it), drops any in-memory reminders, and switches write-back consent off. Access is re-checked on opening the pane, on Refresh, and before every write.

## Privacy

- Local tasks: JSON at `~/Library/Application Support/Sidegleam/Tasks/tasks.json` (directory 0700, file 0600). The path is not touched until the Tasks view is shown. No network, no analytics. Tasks may contain whatever the user types.
- Reminder titles, lists, due days and priorities are held in memory only, except for items the user explicitly copies.
- Never reads another app's data directory.

## Data rules and limitations

- All-day dates keep their calendar day. Timed reminders use the local day and 24-hour clock. Within a group and priority, earlier days come first, then all-day entries before timed entries in time order. Overdue means a previous day. Local task copies retain only the local day.
- Limits: title 200 characters, notes 2,000. Invalid due days are dropped.
- Unreadable file: kept as `tasks.corrupt.json` and a new list starts. File from a newer version: left untouched, changes stay in memory with a warning.
- No recurrence, subtasks, sorting options, multi-device sync or reminder alerts. Reminders mode lists incomplete items only and cannot create, edit or delete reminders. Write-back only toggles completion.
- Notes of reminders are not read.
