# Tasks

Status: implemented in `Sources/Sidegleam/TaskBoard*.swift`; tests in `Tests/SidegleamTests/TaskBoard*Tests.swift`. Mounted only in Personal mode; Demo never creates its models.

## User flow

Two separate modes, chosen with a segmented control at the top. The app always opens on **Local tasks**.

**Local tasks**
- Add (title, optional due day, priority), edit (title, notes, due day, priority), complete/reopen, delete.
- Grouped by due day relative to today: Overdue, Today, Tomorrow, Next 7 days (days 2-7), Later, No due date, Completed. Within a group: priority (high first), due day, creation time, title. Completed: newest first.
- Filters: Open / Completed / All, minimum priority, search over title and notes. An overdue count shows in the filter bar.
- Today is re-read when the Mac wakes, the calendar day or time zone changes, or Sidegleam returns to the foreground, so groups and the overdue count follow the local day without a timer. Filters, the add draft and an open editor are kept. Timed reminders use their in-memory due components to update local dates and times even if the next read fails. All-day dates stay fixed.
- Undo: the latest completion toggle or deletion can be undone (Cmd+Z in the bar, or the Undo button) until the next such change or dismissal. Single level.

**Apple Reminders** (opt-in)
- Nothing is read and no EventKit object exists until the user clicks **Connect to Reminders** in every launch, even when macOS already granted full access earlier: a previous OS grant is not app consent, and not even the authorization status is read before the click. When access is still undetermined, Connect triggers the macOS prompt (requires `NSRemindersFullAccessUsageDescription`).
- Shows incomplete reminders grouped the same way, with list name, due day and priority. Refresh and Disconnect are available. **Disconnect** revokes the app's consent: it discards in-flight prompts and fetches (a late result cannot repopulate the list), clears reminders and write-back consent from memory and releases the EventKit store. macOS permission is unchanged; reading again needs a new Connect.
- Connect requests full macOS permission and reads list identifiers, names and sources. By default the chooser starts with **Selected lists** and no checkmarks. Choose one or more lists or explicitly select **All lists**, then click **Load reminders**. Until then, manual and automatic refreshes only update list metadata. Disconnect or leave the pane to abandon setup. Restoring revoked access requires confirmation.
- After selecting a scope, the reminder session is shared by Tasks and Overview until Disconnect or exit from Personal. While visible, changes from EventKit, the local day or time zone, waking from sleep and returning to the foreground trigger a refresh. Closely spaced notifications are coalesced, a hidden window refreshes once when shown again, and signals missed during sleep are not replayed. These signals never prompt for permission and make no EventKit call before Connect or in previews. No reminder titles appear in Overview.
- The Today ring counts today's completions plus pending checkmarks. Its total adds still-open overdue and due-today reminders. Open future and undated items are excluded. Pending marks are labeled separately. Cancelling one or failing to save removes its provisional count. Day boundaries use the current local calendar. After a day or time-zone change the ring stays hidden until a read for the new day succeeds; a failed read keeps the rows, regrouped against the new day, and never shows the previous day's count. The progress display covers the selected lists or all accessible lists, independent of search, priority and status filters. The list picker uses calendar identifiers and adds source labels or numbers to distinguish duplicate names. Changing scope cancels pending writes and clears undo. If a selected list disappears, both rows and progress clear until the selection is valid. Bulk copy follows the visible filters.
- To change scope, choose **Selected lists**, check one or more lists, then **Apply**. Cancel discards the draft. Selecting every current list keeps that exact set. **All lists** also includes lists added later. To recover from a missing list, remove unavailable entries in the chooser and confirm at least one remaining list, or explicitly choose All lists. Disconnect ends access to the selected scope.
- **Remember this choice on this Mac** is off by default. Select it and click **Load reminders** or **Apply** to save the chosen list identifiers or the **All lists** option. All lists includes lists added later. After you reconnect and grant access, review the preselection and click **Load reminders**. Missing lists are skipped. If none remain, choose a scope again. Turning off the checkbox immediately forgets the preference. Disconnect keeps the preference but ends access.
- **Write-back is a separate consent**: the "Allow completing reminders" switch asks for confirmation, is off on every launch and is never persisted. Without it the check buttons are disabled. Checking an open reminder starts a 1.5-second delay. Click the clock on that row to cancel it, or choose **Cancel pending** to cancel all queued completions. Leaving the Reminders pane, disabling write-back, losing permission or disconnecting cancels pending writes. Each row has its own timer. It stays open until the save succeeds. A successful completion can be reverted with **Undo**, which writes the change back immediately. Manual Refresh clears the undo action. An automatic refresh preserves it while that completion remains in today’s results.
- **No copying without a choice**: reminders enter local tasks only through the per-row **Copy** button or the confirmed **Copy shown to local tasks** action. A copy keeps the source reminder identifier so it is not duplicated. Copies are one-way and not synced afterwards.
- Denied, restricted, add-only or revoked access: the pane shows an explanation (with a shortcut to System Settings where the user can fix it), drops any in-memory reminders, and switches write-back consent off. Access is re-checked on opening the pane, on Refresh, and before every write.

## Privacy

- Local tasks: JSON at `~/Library/Application Support/Sidegleam/Tasks/tasks.json` (directory 0700, file 0600). The path is not touched until the Tasks view is shown. No network, no analytics. Tasks may contain whatever the user types.
- Reminder titles, list names, due days and priorities stay in memory unless you explicitly copy reminders to local tasks.
- Never reads another app's data directory.

## Data rules and limitations

- All-day dates keep their calendar day. Timed reminders use the local day and 24-hour clock. Within a group and priority, earlier days come first, then all-day entries before timed entries in time order. Overdue means a previous day. Local task copies retain only the local day.
- Limits: title 200 characters, notes 2,000. Invalid due days are dropped.
- If the task file cannot be decoded, Sidegleam moves it to `tasks.corrupt.json` and starts a new list. If that backup already exists, both files stay untouched. In that case, or if the task file requires a newer version, a warning appears and changes stay in memory only.
- No recurrence, subtasks, sorting options, multi-device sync or reminder alerts. Reminders mode lists incomplete items only and cannot create, edit or delete reminders. Write-back only toggles completion.
- Notes of reminders are not read.
