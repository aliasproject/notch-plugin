import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The Timers tab body: recent tasks with start/stop, quick add, sessions
// under an expanded task, and the edit form for the running entry, a whole
// task or one session. Moved out of BarWidget.qml as it was (ALI-2619);
// ALI-2620 redesigns it (ranges, day groups, row actions, a full-panel
// editor).
//
// Tab contract (see README's "Panel layout"): the shell creates it with
// `shell` (BarWidget.qml's root: status, catalog, actions) and `theme`
// (NotchTheme), sets `active`, reads `ready`, `blocksKeys`, `shortcuts` and
// `resumeTask`, and calls panelOpened(), panelClosed() and the key*()
// functions.
Item {
  id: root

  required property var shell
  required property NotchTheme theme
  // This tab is the one showing.
  property bool active: false
  // Has a real body to show (the shell disables a tab that isn't ready).
  readonly property bool ready: true
  // An inline editor holds the keyboard: the shell stops its key catcher.
  readonly property bool blocksKeys: quickAdding || editingTimer
  // The keys sheet's section for this tab.
  readonly property var shortcuts: [
    { key: "↑ ↓", label: "Move" },
    { key: "→ ←", label: "Show or hide sessions" },
    { key: "enter", label: "Start or stop the row" },
    { key: "n", label: "Quick add" },
    { key: "e", label: "Edit" },
    { key: "x, del", label: "Delete" }
  ]

  implicitHeight: column.implicitHeight

  // ---------- tab contract: lifecycle and keys ----------

  function panelOpened() {
    tasksNeedFreshSort = true
    // Forget a task pinned on an earlier visit, but keep the one running
    // now pinned after it stops, even if no status poll lands before then.
    lastActiveKey = shell.running ? Model.taskKey({ projectId: shell.statusProjectId, task: shell.statusTask }) : ""
    cursorActive = false
    selectedIndex = 0
    selectedItemKey = ""
    refreshTasks()
  }

  function panelClosed() {
    cancelQuickAdd()
    editingTimer = false
    pendingRename = null
    collapseTask()
  }

  function keyMove(dx, dy) {
    if (dy !== 0) moveCursor(dy)
    else if (dx !== 0) expandAtCursor(dx)
  }

  // Enter or Space. false when no row is selected: the shell then acts on
  // the hero (stop, or resume the last task).
  function keyActivate() {
    if (!cursorItem) return false
    activateItem(cursorItem)
    return true
  }

  function keyDelete() {
    return deleteAtCursor()
  }

  function keyText(t) {
    if (t === "n" || t === "N" || t === "+") { openQuickAdd(); return true }
    if (t === "e" || t === "E") { editAtCursor(); return true }
    return false
  }

  // Tab and Shift+Tab from the shell. The only control here Tab stops on
  // is the quick-add button; the rows are reached with the arrow keys.
  // Each returns whether it took focus; focusNext(direction) false means
  // focus leaves the tab body.
  function focusFirst() {
    quickAddToggle.forceActiveFocus()
    return true
  }

  function focusLast() {
    return focusFirst()
  }

  function focusNext(direction) {
    return false
  }

  onActiveChanged: if (!active) {
    cancelQuickAdd()
    editingTimer = false
  }

  Connections {
    target: root.shell
    // The running task stays pinned at the top after it stops.
    function onStatusLanded() {
      if (root.shell.running)
        root.lastActiveKey = Model.taskKey({ projectId: root.shell.statusProjectId, task: root.shell.statusTask })
    }
    // A write here or elsewhere landed: reload the list (and with it the
    // expanded row's sessions).
    function onRefreshed() { root.refreshTasks() }
    // A failed task edit never moves the row, so there's no rename for a
    // later refresh to follow.
    function onActionFailed() { root.pendingRename = null }
  }

  property var recentTasks: []
  // Klokki-style quick add: "+" inserts one editable row (styled like a
  // real timer row) at the top of the list, cursor already in the task
  // field -- type a name, Enter, done. No client/project decision up
  // front; it starts on notch's own "Uncategorized/General" catch-all
  // (db.EnsureUncategorizedProject, reached here via "notch start --task
  // ..." with no --project/--client-name/--project-name at all). Assigning
  // a real client/project happens after the fact, via editingTimer below.
  property bool quickAdding: false

  // Editing the *currently running* entry's client/project/task/notes --
  // "notch edit" (defaults to the running entry when no --id is given).
  // Pre-filled from the live status when opened. Same free-text-with-
  // suggestions shape as the old up-front new-timer form used to be
  // (NameField, resolve-existing-or-create server-side), just applied to
  // an existing entry instead of a new one.
  property bool editingTimer: false
  property string editTaskText: ""
  property string editClientText: ""
  property string editProjectText: ""
  property string editNotesText: ""
  // What the edit form is editing: "running" (the running entry, from the
  // hero), "task" (a whole task row -- every session; task/client/project
  // only), or "session" (one entry; start/end/notes only). editTarget is
  // that row's data: the task object, {entry, task} for a session, or
  // {entryId, task, notes} for the running entry as of when it opened.
  property string editMode: "running"
  property var editTarget: null
  property string editStartText: ""
  property string editEndText: ""
  // Validation message for the session times; shown in the form.
  property string editError: ""
  // Which time field editError is about ("start" or "end"), so the field
  // carries the message as its accessible description.
  readonly property string editErrorField: editError === "" ? ""
    : /^(Start|The start)/.test(editError) ? "start"
    : /^(End|The end)/.test(editError) ? "end" : ""
  // A whole-task edit that's been saved but not yet seen in a tasks
  // refresh: {oldKey, newTask, projectId, projectName, clientName}. The
  // row comes back under a new key, and
  // this is what lets the refresh keep it in place -- see
  // Model.applyTaskRename.
  property var pendingRename: null
  // The entry/task being edited is still on notch's quick-add catch-all
  // (db.EnsureUncategorizedProject's "Uncategorized" / "General"). The
  // client/project fields then open empty -- nothing to delete before
  // typing the real one -- with the current value as their placeholder;
  // left empty they keep it, since blank means "unchanged" on save.
  property bool editingUncategorized: false
  // Client/project as the form opened (after the Uncategorized blanking
  // above), so changing the client back restores the original project.
  property string editOrigClient: ""
  property string editOrigProject: ""
  // true right before a refresh that should re-sort to the server's true
  // recency order (a fresh open); false for a refresh triggered by a
  // start/stop action while already open, which should keep the on-screen
  // row order fixed instead -- see Model.reorderTasksInPlace.
  property bool tasksNeedFreshSort: true
  // The most recently started task's "projectId task" key, kept even
  // after it stops -- see displayedTasks. Reset on a fresh open (in
  // panelOpened, to the running task or none), so a session doesn't keep artificially pinning
  // something from a previous visit once the popout's been closed.
  property string lastActiveKey: ""


  // Keyboard cursor over visibleTasks, the same cursorActive/selectedIndex
  // shape the first-party bluetooth panel uses: nothing is highlighted
  // until the first arrow/j/k press (or a hover), so opening the popout
  // doesn't paint a stray highlight on row 0.
  property bool cursorActive: false
  property int selectedIndex: 0
  // Which item selectedIndex points at (itemKey), so the highlight stays
  // on the same row when rows are inserted or removed above it --
  // expanding one task collapses another, a refresh reorders, a delete
  // removes a row. An index alone would stay put while the rows shifted
  // under it.
  property string selectedItemKey: ""
  // Quick-add's typed text, mirrored out of quickAddField so visibleTasks
  // can filter the list on it -- see Model.filterTasks.
  property string quickAddQuery: ""

  // Which task row is expanded to show its sessions (Model.taskKey; ""
  // for none). One at a time, so the list never grows by more than one
  // task's worth. expandedTask is the row's own data, kept for the
  // "notch entries" call; sessions is that call's parsed result.
  property string expandedKey: ""
  property var expandedTask: null
  property var sessions: []
  // Guards against a sessions reply for a row that's since been
  // collapsed or swapped for another landing on the wrong one.
  property string sessionsRequestKey: ""
  property bool sessionsRefreshPending: false

  // What the list actually renders. "notch tasks -json" only reports
  // *finished* entries (see notch's ListRecentTasks), so a task started
  // just now -- even one that's been done before -- doesn't appear in
  // recentTasks at all until it's stopped. This pins whichever task is
  // currently running (or, once stopped, whichever ran most recently this
  // session -- lastActiveKey) to the front for display, pulling its
  // existing row (with its real prior total) up if it has one, or
  // synthesizing one at 0 total if it doesn't.
  //
  // Pinning by lastActiveKey continues *after* the task stops, not just
  // while running: restarting an old, further-down task moves it to the
  // top immediately (the running-only case), but it's still genuinely the
  // most-recently-used task the moment you stop it too -- reverting to
  // wherever Model.reorderTasksInPlace's stable merge happened to leave it
  // (its old, pre-restart position) would hide the one piece of reordering
  // that's actually correct, not just incidental churn. Everything *else*
  // in the list still keeps its stable order.
  readonly property var displayedTasks: {
    var pinKey = shell.running ? Model.taskKey({ projectId: shell.statusProjectId, task: shell.statusTask }) : lastActiveKey
    if (pinKey === "") return recentTasks
    var pinnedEntry = null
    var rest = []
    for (var i = 0; i < recentTasks.length; i++) {
      var t = recentTasks[i]
      if (!pinnedEntry && Model.taskKey(t) === pinKey) pinnedEntry = t
      else rest.push(t)
    }
    if (!pinnedEntry) {
      // Nothing to pin (e.g. a stale lastActiveKey the tasks list no
      // longer has, or the server hasn't reported the finished entry
      // back yet) -- if we're not even running, there's nothing to
      // synthesize either, so just show the list as-is.
      if (!shell.running) return recentTasks
      pinnedEntry = {
        projectId: shell.statusProjectId, projectName: shell.statusProjectName,
        clientName: shell.statusClientName, task: shell.statusTask, totalSeconds: 0
      }
    }
    return [pinnedEntry].concat(rest)
  }

  // What the hero's play button restarts while idle: the most recent task,
  // i.e. the top of the list (which a fresh open sorts by recency, and
  // displayedTasks keeps pinned there after a stop). Part of the tab
  // contract: the shell reads it for the hero and the bar's middle-click.
  readonly property var resumeTask: !shell.running && displayedTasks.length > 0 ? displayedTasks[0] : null

  // displayedTasks narrowed by whatever's typed into quick add -- the
  // Repeater and the keyboard cursor both index into this, never into
  // displayedTasks directly.
  readonly property var visibleTasks: quickAdding
    ? Model.filterTasks(displayedTasks, quickAddQuery)
    : displayedTasks

  // What the Repeater and keyboard cursor actually walk: every visible
  // task as {kind: "task"}, with the expanded one followed by its sessions
  // as {kind: "session"}. Quick add never shows sessions -- its cursor is
  // for picking a task to restart.
  readonly property var visibleItems: {
    var out = []
    for (var i = 0; i < visibleTasks.length; i++) {
      var t = visibleTasks[i]
      out.push({ kind: "task", task: t })
      if (!quickAdding && expandedKey !== "" && Model.taskKey(t) === expandedKey) {
        for (var j = 0; j < sessions.length; j++) out.push({ kind: "session", entry: sessions[j], task: t })
      }
    }
    return out
  }

  function itemKey(item) {
    if (!item) return ""
    return item.kind === "session" ? "s:" + item.entry.id : "t:" + Model.taskKey(item.task)
  }

  // Every explicit cursor move goes through here, so selectedItemKey is
  // updated even when the index itself doesn't change.
  function setCursor(i) {
    selectedIndex = i
    selectedItemKey = itemKey(visibleItems[i])
  }

  // Follow the highlighted item to its new position; only if it's gone
  // (deleted, filtered out) fall back to clamping the old index.
  onVisibleItemsChanged: {
    pointerGate.reset()
    if (visibleItems.length === 0) {
      cursorActive = false
      return
    }
    if (selectedItemKey !== "") {
      for (var i = 0; i < visibleItems.length; i++) {
        if (itemKey(visibleItems[i]) === selectedItemKey) {
          selectedIndex = i
          return
        }
      }
    }
    if (selectedIndex > visibleItems.length - 1) selectedIndex = visibleItems.length - 1
    selectedItemKey = itemKey(visibleItems[selectedIndex])
  }

  readonly property var cursorItem: cursorActive && selectedIndex < visibleItems.length
    ? visibleItems[selectedIndex] : null

  function isTaskActive(t) {
    return shell.running && t.projectId === shell.statusProjectId && t.task === shell.statusTask
  }

  // One row's click/Enter: stop it if it's the one running, else start it.
  function toggleTask(t) {
    if (!t) return
    if (isTaskActive(t)) shell.stopTimer()
    else shell.startTask(t.projectId, t.task)
  }

  function moveCursor(dy) {
    pointerGate.reset()
    if (visibleItems.length === 0) return
    if (!cursorActive) {
      cursorActive = true
      setCursor(dy < 0 ? visibleItems.length - 1 : 0)
      return
    }
    setCursor(Math.max(0, Math.min(visibleItems.length - 1, selectedIndex + dy)))
  }

  // Enter/Space/click on an item: tasks start or stop; sessions aren't
  // resumable on their own, so they do nothing.
  function activateItem(item) {
    if (item && item.kind === "task") toggleTask(item.task)
  }

  // → expands the task under the cursor; ← collapses, from the task or
  // from any of its sessions (moving the cursor back up to the task).
  function expandAtCursor(dx) {
    var item = cursorItem
    if (!item) return
    var key = Model.taskKey(item.task)
    if (dx > 0) {
      if (item.kind === "task" && expandedKey !== key) expandTask(item.task)
    } else if (expandedKey === key) {
      if (item.kind === "session") {
        for (var i = 0; i < visibleItems.length; i++) {
          if (visibleItems[i].kind === "task" && Model.taskKey(visibleItems[i].task) === key) {
            setCursor(i)
            break
          }
        }
      }
      collapseTask()
    }
  }

  function expandTask(t) {
    expandedKey = Model.taskKey(t)
    expandedTask = t
    sessions = []
    refreshSessions()
  }

  function collapseTask() {
    expandedKey = ""
    expandedTask = null
    sessions = []
  }

  function toggleExpand(t) {
    if (expandedKey === Model.taskKey(t)) collapseTask()
    else expandTask(t)
  }

  function refreshSessions() {
    if (!expandedTask || !shell.features.sessions) return
    if (entriesProc.running) {
      sessionsRefreshPending = true
      return
    }
    sessionsRequestKey = expandedKey
    entriesProc.command = ["notch", "entries", "-json", "--project", String(expandedTask.projectId),
      "--task", expandedTask.task, "--limit", "20"]
    entriesProc.running = true
  }

  // Edit form's project field suggestion pool, narrowed to whichever
  // client is currently typed IF it exactly (case-insensitively) matches
  // an existing client -- picking a real client actually shrinks the
  // project list. A new (not-yet-existing) or blank client can't scope
  // anything yet, so every project is offered instead of none.
  readonly property var editMatchedClient: {
    var q = editClientText.trim().toLowerCase()
    if (q === "") return null
    for (var i = 0; i < shell.allClients.length; i++) {
      if (shell.allClients[i].name.toLowerCase() === q) return shell.allClients[i]
    }
    return null
  }
  // A changed client makes the project field's old value suspect: notch
  // resolves --project-name *under the new client*, creating it there if
  // it doesn't exist, so a leftover "Website" from the old client would
  // quietly become a new "Website" project for the new one. So on every
  // client edit: keep the project only if the new client has one by that
  // name; otherwise clear it -- then fill in the client's project if it
  // has exactly one, or restore the original if the client is back to
  // what it was.
  function onEditClientChanged() {
    var client = editClientText.trim()
    var project = editProjectText.trim()
    var c = editMatchedClient
    var theirs = c ? shell.allProjects.filter(function(p) { return p.clientId === c.id }) : []

    if (project !== "") {
      var q = project.toLowerCase()
      if (theirs.some(function(p) { return p.name.toLowerCase() === q })) return
      if (client.toLowerCase() === editOrigClient.toLowerCase() && q === editOrigProject.toLowerCase()) return
      project = ""
    }
    if (client.toLowerCase() === editOrigClient.toLowerCase() && editOrigProject !== "") project = editOrigProject
    else if (theirs.length === 1) project = theirs[0].name

    editProjectText = project
    editProjectField.text = project
  }

  // What a half-blank client/project pair will do once saved (see
  // ResolveOrCreateProject). Only when the pair changed: an untouched pair
  // isn't sent at all. A blank project makes the client's name double as
  // the project's; a blank client matches the project by name across
  // every client, or creates a client named after it.
  readonly property string editProjectHint: {
    if (!editingTimer || editMode === "session") return ""
    var client = editClientText.trim()
    var project = editProjectText.trim()
    if (client === "" && project === "" && (editOrigClient !== "" || editOrigProject !== ""))
      return "Both blank keeps the current client and project."
    if (!_editPlacementChanged(client, project)) return ""
    if (client !== "" && project === "")
      return "No project picked: it'll go under a project named “" + client + "”."
    if (client === "" && project !== "")
      return "No client picked: it'll go under an existing “" + project + "” project of any client, or a new client named “" + project + "”."
    return ""
  }

  // Task mode: what saving will do. A rename/move that lands on another
  // task already in the list merges into it (notch edit --from-* does
  // that on its own); say so before saving. Only the loaded recent tasks
  // can be checked, so a merge into an older task isn't announced.
  readonly property string editTaskHint: {
    if (editMode !== "task" || !editTarget) return ""
    var t = editTarget
    var newTask = editTaskText.trim() !== "" ? editTaskText.trim() : t.task
    // Where notch will file it (ResolveOrCreateProject): unchanged stays
    // put; a blank project takes the client's name; a blank client
    // matches the project under any client.
    var client = editClientText.trim()
    var project = editProjectText.trim()
    var moved = _editPlacementChanged(client, project)
    var newClient = (moved ? client : t.clientName).toLowerCase()
    var newProject = (moved ? (project !== "" ? project : client) : t.projectName).toLowerCase()
    for (var i = 0; i < recentTasks.length; i++) {
      var o = recentTasks[i]
      if (Model.taskKey(o) === Model.taskKey(t)) continue
      var sameProject = moved ? o.projectName.toLowerCase() === newProject : o.projectId === t.projectId
      var sameClient = newClient === "" || o.clientName.toLowerCase() === newClient
      if (o.task === newTask && sameProject && sameClient) {
        var n = o.entryCount || 0
        return "Merges into the existing “" + _taskName(o) + "” (" + n + (n === 1 ? " session)." : " sessions).")
      }
    }
    var count = (t.entryCount || 0) + (isTaskActive(t) ? 1 : 0)
    return count === 1 ? "Applies to its one session." : "Applies to all " + count + " sessions."
  }

  readonly property string editTitle: {
    if (editMode === "task" && editTarget) return "Edit “" + _taskName(editTarget) + "”"
    if (editMode === "session" && editTarget)
      return "Edit session · " + Model.formatSessionLabel(editTarget.entry.startTime, editTarget.entry.endTime, shell.nowMs)
    return ""
  }

  readonly property var editProjectOptions: editMatchedClient
    ? shell.allProjects.filter(function(p) { return p.clientId === editMatchedClient.id })
    : shell.allProjects

  function refreshTasks() {
    if (!tasksProc.running) tasksProc.running = true
  }

  // Quick add: "+" on the recent-timers list opens one inline, editable
  // row -- no client/project decision up front, just a task name and Enter.
  function openQuickAdd() {
    quickAdding = true
    // Imperative, not `text: root.quickAddTaskText` on the field itself --
    // see openEditTimer()'s own comment (same reasoning applies here: a
    // persistent binding gets silently severed by the field's own
    // onTextChanged the moment you type into it).
    quickAddField.text = ""
    quickAddQuery = ""
    cursorActive = false
    collapseTask()
    Qt.callLater(function() { quickAddField.forceActiveFocus() })
  }

  function cancelQuickAdd() {
    quickAdding = false
    quickAddQuery = ""
    cursorActive = false
    restoreListFocus()
  }

  // Back to the shell's key holder after an inline editor closes -- the
  // hidden field would otherwise keep focus, and Delete/Backspace (plus
  // everything keyCatcher handles) would stop reaching the list.
  function restoreListFocus() {
    shell.restoreFocus()
  }

  // Enter in quick add: a row picked with the arrow keys restarts that
  // existing task (client/project and all); otherwise the typed text
  // starts a new one on Uncategorized, as before.
  function submitQuickAdd() {
    if (cursorItem && cursorItem.kind === "task") {
      var picked = cursorItem.task
      cancelQuickAdd()
      // Already running: nothing to restart, and toggling would stop it.
      if (!isTaskActive(picked)) toggleTask(picked)
      return
    }
    var task = quickAddField.text.trim()
    if (task === "") return
    shell.startTaskByName("", "", task, "")
    cancelQuickAdd()
  }

  // Shared by all three edit modes. Fields' own `text` is set
  // imperatively here and nowhere else declaratively: a plain
  // `text: root.editXxxText` binding on the field itself gets silently
  // severed the moment its own onTextChanged assigns back to
  // root.editXxxText, which happens on every keystroke -- after that, an
  // external write (like this pre-fill, or the project field's own
  // "picking a project also fills in its client" cross-write) would update
  // state used at submit time without the visible field ever showing it.
  // This bit an earlier version of the Add Timer form this replaced.
  function _openEdit(mode, target, task, client, project, notes, start, end) {
    quickAdding = false
    editMode = mode
    editTarget = target
    editError = ""
    editingTimer = true
    editingUncategorized = client === "Uncategorized" && project === "General"
    if (editingUncategorized) {
      client = ""
      project = ""
    }
    editOrigClient = client
    editOrigProject = project
    editTaskText = task; editTaskField.text = task
    editClientText = client; editClientField.text = client
    editProjectText = project; editProjectField.text = project
    editNotesText = notes; editNotesField.text = notes
    editStartText = start; editStartField.text = start
    editEndText = end; editEndField.text = end
  }

  // The running entry -- "notch edit" defaults to it when no --id is
  // given. Pre-fills from the live status so re-submitting an unedited
  // field is a no-op. Focus lands on Client, not Task: editing the running
  // entry is almost always assigning a client/project after a quick add.
  function openEditTimer() {
    if (!shell.running) return
    _openEdit("running", { entryId: shell.statusEntryId, task: shell.statusTask, notes: shell.statusNotes },
      shell.statusTask, shell.statusClientName, shell.statusProjectName, shell.statusNotes, "", "")
    // Same Qt.callLater-after-becoming-visible idiom qs.Ui's own
    // SearchableDropdown uses to focus its search field on open.
    Qt.callLater(function() { editClientField.focusField() })
  }

  // A whole task row: rename it and/or move it to another client/project,
  // for every session at once.
  function openEditTask(t) {
    _openEdit("task", t, t.task, t.clientName || "", t.projectName || "", "", "", "")
    Qt.callLater(function() { editTaskField.forceActiveFocus() })
  }

  // One session: its start/end times (on the session's own day; an end
  // earlier than the start is the next day only for a session that
  // already ran past midnight) and notes.
  function openEditSession(entry, t) {
    var startMs = Date.parse(entry.startTime)
    var endText = entry.endTime ? Model.formatClockTime(Date.parse(entry.endTime)) : ""
    _openEdit("session", { entry: entry, task: t }, "", "", "", entry.notes || "",
      Model.formatClockTime(startMs), endText)
    Qt.callLater(function() { editStartField.forceActiveFocus() })
  }

  // `e`: edit whatever the cursor is on; with nothing selected, the
  // running entry (same as clicking the hero).
  function editAtCursor() {
    var item = cursorItem
    // Editing a whole task or a session's times needs notch v0.10.0.
    if (item && !shell.features.editTask) item = null
    if (item && item.kind === "task") openEditTask(item.task)
    else if (item && item.kind === "session") openEditSession(item.entry, item.task)
    else openEditTimer()
  }

  function cancelEditTimer() {
    editingTimer = false
    restoreListFocus()
  }

  // Whether the client/project fields differ from what the form opened
  // with. Only then are --client-name/--project-name sent: re-sending an
  // untouched pair would re-resolve the project by name, which can land on
  // another client's same-named project.
  // Both blank isn't a move: notch has no way to send an entry back to
  // Uncategorized, so nothing would be sent and nothing would change.
  function _editPlacementChanged(clientName, projectName) {
    if (clientName === "" && projectName === "") return false
    return clientName.toLowerCase() !== editOrigClient.toLowerCase()
      || projectName.toLowerCase() !== editOrigProject.toLowerCase()
  }

  function submitEditTimer() {
    if (shell.actionBusy) { editError = "Still finishing the last change. Try again in a moment."; return }
    var clientName = editClientText.trim()
    var projectName = editProjectText.trim()
    var task = editTaskText.trim()
    var notes = editNotesText.trim()
    var moved = editMode !== "session" && _editPlacementChanged(clientName, projectName)
    var cmd

    if (editMode === "task") {
      var t = editTarget
      var renamed = task !== "" && task !== t.task
      if (!renamed && !moved) { cancelEditTimer(); return }
      cmd = ["notch", "edit", "--from-project", String(t.projectId), "--from-task", t.task]
      if (renamed) cmd.push("--task", task)
      if (moved && clientName) cmd.push("--client-name", clientName)
      if (moved && projectName) cmd.push("--project-name", projectName)
      pendingRename = {
        oldKey: Model.taskKey(t),
        newTask: renamed ? task : t.task,
        // Where the row should come back: its own project when it wasn't
        // moved, else matched by name (notch resolves the id).
        projectId: moved ? 0 : t.projectId,
        projectName: projectName !== "" ? projectName : clientName,
        clientName: clientName
      }
    } else if (editMode === "session") {
      var e = editTarget.entry
      var origStartMs = Date.parse(e.startTime)
      var dayMs = Model.startOfDayMs(origStartMs)
      var startMs = Model.parseClockTime(editStartText, dayMs, origStartMs)
      if (isNaN(startMs)) { editError = "Start: use a time like 9:05 AM or 14:30."; return }
      cmd = ["notch", "edit", "--id", String(e.id)]
      // Only send what changed: re-sending an untouched start would round
      // it to the minute.
      if (Model.formatClockTime(startMs) !== Model.formatClockTime(origStartMs)) {
        cmd.push("--start", Model.toRfc3339(startMs))
      } else {
        startMs = origStartMs
      }
      if (e.endTime) {
        var origEndMs = Date.parse(e.endTime)
        var endMs = Model.parseClockTime(editEndText, dayMs, origEndMs)
        if (isNaN(endMs)) { editError = "End: use a time like 9:40 AM or 15:10."; return }
        if (Model.formatClockTime(endMs) === Model.formatClockTime(origEndMs)) {
          endMs = origEndMs
        } else {
          // An end earlier than the start is read as the next day only for
          // a session that already ran past midnight. Otherwise it's most
          // likely a typo (5:30 meant as PM), and moving it a day would
          // quietly save a ~20 hour session.
          if (endMs < startMs && Model.startOfDayMs(origEndMs) !== dayMs) {
            endMs = Model.parseClockTime(editEndText, Model.nextDayStartMs(dayMs), origEndMs)
          }
          cmd.push("--end", Model.toRfc3339(endMs))
        }
        if (endMs < startMs) { editError = "The end is before the start."; return }
        if (endMs > Date.now()) { editError = "The end can't be in the future."; return }
      }
      if (startMs > Date.now()) { editError = "The start can't be in the future."; return }
      if (notes !== (e.notes || "").trim()) cmd.push("--notes", notes)
    } else {
      // Pinned to the entry the form opened on: plain "notch edit" would
      // edit whatever is running at save time.
      var entryId = editTarget && editTarget.entryId ? editTarget.entryId : 0
      cmd = entryId > 0 ? ["notch", "edit", "--id", String(entryId)] : ["notch", "edit"]
      if (moved && clientName) cmd.push("--client-name", clientName)
      if (moved && projectName) cmd.push("--project-name", projectName)
      if (task && task !== editTarget.task) cmd.push("--task", task)
      // Sent only when changed, and then even if empty -- an explicit
      // --notes "" is how notch clears notes.
      if (notes !== editTarget.notes.trim()) cmd.push("--notes", notes)
    }

    editError = ""
    shell.runAction(cmd)
    editingTimer = false
    restoreListFocus()
  }

  // The shell's one confirm (NotchConfirm, Cancel pre-selected) runs cmd
  // once confirmed. Any inline editor closes first.
  function openDeleteConfirm(message, confirmText, cmd) {
    quickAdding = false
    quickAddQuery = ""
    editingTimer = false
    shell.requestConfirm(message, confirmText, cmd)
  }

  function _taskName(t) {
    return t.task !== "" ? t.task : t.projectName
  }

  // Delete key: acts on whatever the cursor (hover or arrows) is on -- a
  // whole task row, or one session of an expanded row. Returns false when
  // there's nothing under the cursor, so the shell can offer to discard
  // the running entry instead (pointer over the hero).
  function deleteAtCursor() {
    if (!shell.features.delete) return false
    var item = cursorItem
    if (item && item.kind === "task") {
      var t = item.task
      var active = isTaskActive(t)
      // tasks -json counts finished entries only; the running one is extra.
      var count = (t.entryCount || 0) + (active ? 1 : 0)
      var total = Model.formatSeconds((t.totalSeconds || 0) + (active ? shell.elapsedSeconds : 0))
      var msg = count > 1
        ? "Delete “" + _taskName(t) + "” and all " + count + " of its sessions (" + total + ")?"
        : "Delete “" + _taskName(t) + "” (" + total + ")?"
      var inv = t.invoicedCount || 0
      var paid = t.paidCount || 0
      if (inv > 0) msg += " " + (inv === 1 ? "1 is invoiced" : inv + " are invoiced") + (paid > 0 ? " (" + paid + " paid)." : ".")
      if (active) msg += " Includes the running timer."
      openDeleteConfirm(msg, "Delete", ["notch", "delete", "--project", String(t.projectId), "--task", t.task])
    } else if (item && item.kind === "session") {
      var e = item.entry
      var sessionRunning = !e.endTime
      var secs = sessionRunning ? shell.elapsedSeconds : (e.durationSeconds || 0)
      var smsg = "Delete the " + Model.formatSessionLabel(e.startTime, e.endTime, shell.nowMs)
        + " session of “" + _taskName(item.task) + "” (" + Model.formatSeconds(secs) + ")?"
      if (e.paid) smsg += " It's been paid."
      else if (e.invoiced) smsg += " It's invoiced."
      if (sessionRunning) smsg += " This is the running timer."
      openDeleteConfirm(smsg, "Delete", ["notch", "delete", "--id", String(e.id)])
    } else {
      return false
    }
    return true
  }

  Process {
    id: tasksProc
    command: ["notch", "tasks", "-json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var incoming = Model.parseTasks(text)
        var previous = root.recentTasks
        // Only once the edit has actually landed (the old key is gone) --
        // a refresh that raced ahead of the write would otherwise drop the
        // row. Then the expanded row, the pin, and the highlight follow
        // the task to its new key.
        var pr = root.pendingRename
        if (pr && !incoming.some(function(t) { return Model.taskKey(t) === pr.oldKey })) {
          root.pendingRename = null
          if (!root.tasksNeedFreshSort) {
            var renamed = Model.applyTaskRename(previous, incoming, pr)
            previous = renamed.previous
            if (renamed.newKey !== "") {
              if (root.expandedKey === pr.oldKey) {
                root.expandedKey = renamed.newKey
                root.expandedTask = incoming.filter(function(t) { return Model.taskKey(t) === renamed.newKey })[0]
              }
              if (root.lastActiveKey === pr.oldKey) root.lastActiveKey = renamed.newKey
              if (root.selectedItemKey === "t:" + pr.oldKey) root.selectedItemKey = "t:" + renamed.newKey
            }
          }
        }
        root.recentTasks = root.tasksNeedFreshSort
          ? incoming
          : Model.reorderTasksInPlace(previous, incoming)
        root.tasksNeedFreshSort = false
        // The expanded row's sessions may have changed too (a delete, a
        // start/stop, an edit in the TUI); collapse it if the task itself
        // is gone, e.g. after deleting the whole task.
        if (root.expandedKey !== "") {
          var stillThere = root.displayedTasks.some(function(t) { return Model.taskKey(t) === root.expandedKey })
          if (stillThere) root.refreshSessions()
          else root.collapseTask()
        }
      }
    }
  }

  Process {
    id: entriesProc
    onExited: {
      if (root.sessionsRefreshPending) {
        root.sessionsRefreshPending = false
        Qt.callLater(root.refreshSessions)
      }
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        if (root.sessionsRequestKey !== root.expandedKey) return
        var parsed = Model.parseEntries(text)
        if (parsed.length === 0) root.collapseTask()
        else root.sessions = parsed
      }
    }
  }

  Column {
    id: column
    width: parent.width
    spacing: Style.space(14)

    // ---------- Edit form: running entry, task, or session ----------
    // Opened by clicking heroLabels (the running entry) or with `e` on
    // a task row or session -- see editMode for which fields each
    // shows. It sits here, under the hero, rather than inline under
    // the row, with a title saying what's being edited.
    //
    // Same card framing as the old up-front Add Timer form this
    // replaced (BorderSurface, subtle low-alpha wash -- see its own
    // comment for why not a hover-fill token), just applied to editing
    // instead of creating. Field order still task/client/project/notes
    // for consistency with the TUI's own layout, even though task is
    // usually already right coming out of quick-add.
    BorderSurface {
      width: parent.width
      visible: root.editingTimer
      radius: Style.cornerRadius
      color: Qt.rgba(root.theme.foreground.r, root.theme.foreground.g, root.theme.foreground.b, 0.06)
      borderSpec: Border.controlSpec("normal", root.theme.foreground, Commons.Color.accent)
      implicitHeight: editForm.implicitHeight + Style.space(20)

      Column {
        id: editForm
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: Style.space(10)
        spacing: Style.space(8)

        // Escape cancels the form instead of closing the whole popout
        // (PanelKeyCatcher's own Escape-closes-panel handling is
        // blocked for as long as this is open -- see keyCatcher.blocked
        // above). Standard QtQuick key bubbling: an unaccepted key
        // event from whichever field has focus propagates up through
        // its ancestors, so this doesn't need focus itself.
        Keys.onPressed: function(event) {
          if (event.key === Qt.Key_Escape) {
            root.cancelEditTimer()
            event.accepted = true
          }
        }

        Text {
          visible: root.editTitle !== ""
          width: parent.width
          textFormat: Text.PlainText
          text: root.editTitle
          color: root.theme.foreground
          font.family: root.theme.fontFamily
          font.pixelSize: Style.font.body
          font.bold: true
          elide: Text.ElideRight
        }

        TextField {
          height: Math.max(root.theme.target, implicitHeight)
          id: editTaskField
          // Focus selects the whole value, so typing replaces it.
          onActiveFocusChanged: if (activeFocus) Qt.callLater(function() { editTaskField.selectAll() })
          visible: root.editMode !== "session"
          width: parent.width
          placeholderText: "Task"
          foreground: root.theme.foreground
          font.family: root.theme.fontFamily
          onTextChanged: root.editTaskText = text
          onAccepted: editClientField.focusField()
        }

        NameField {
          id: editClientField
          visible: root.editMode !== "session"
          width: parent.width
          placeholderText: root.editingUncategorized ? "Client (now Uncategorized)" : "Client name (or leave blank)"
          options: root.shell.allClients
          foreground: root.theme.foreground
          fontFamily: root.theme.fontFamily
          onTextEdited: function(t) {
            root.editClientText = t
            root.onEditClientChanged()
          }
          onOptionSelected: function(opt) {
            root.editClientText = opt.name
            root.onEditClientChanged()
          }
          onAdvanceRequested: editProjectField.focusField()
        }

        NameField {
          id: editProjectField
          visible: root.editMode !== "session"
          width: parent.width
          placeholderText: root.editingUncategorized ? "Project (now General)" : "Project name (or leave blank)"
          options: root.editProjectOptions
          foreground: root.theme.foreground
          fontFamily: root.theme.fontFamily
          onTextEdited: function(t) { root.editProjectText = t }
          onOptionSelected: function(opt) {
            root.editProjectText = opt.name
            // Picking an existing project pins down its client too --
            // pushed into the client field directly (not just
            // root.editClientText) so what's on screen and what
            // actually submits can't diverge -- see openEditTimer()'s
            // comment for why a plain declarative binding on these
            // fields can't be trusted to do that on its own.
            if (opt.clientName) {
              root.editClientText = opt.clientName
              editClientField.text = opt.clientName
            }
          }
          // No notes field when editing a whole task -- save instead.
          onAdvanceRequested: root.editMode === "task" ? root.submitEditTimer() : editNotesField.forceActiveFocus()
        }

        // Session mode: start/end on the session's own day. Hidden end
        // for a running session -- stopping it is what ends it.
        Row {
          visible: root.editMode === "session"
          width: parent.width
          spacing: Style.space(8)

          TextField {
            height: Math.max(root.theme.target, implicitHeight)
            id: editStartField
            // Focus selects the whole value, so typing replaces it.
            onActiveFocusChanged: if (activeFocus) Qt.callLater(function() { editStartField.selectAll() })
            width: editEndField.visible ? (parent.width - parent.spacing) / 2 : parent.width
            placeholderText: "Start (9:05 AM)"
            Accessible.name: "Start"
            // The error below is read with the field it's about.
            Accessible.description: root.editErrorField === "start" ? root.editError : ""
            foreground: root.theme.foreground
            font.family: root.theme.fontFamily
            onTextChanged: root.editStartText = text
            onAccepted: editEndField.visible ? editEndField.forceActiveFocus() : editNotesField.forceActiveFocus()
          }

          TextField {
            height: Math.max(root.theme.target, implicitHeight)
            id: editEndField
            // Focus selects the whole value, so typing replaces it.
            onActiveFocusChanged: if (activeFocus) Qt.callLater(function() { editEndField.selectAll() })
            visible: root.editMode === "session" && root.editTarget !== null && !!root.editTarget.entry.endTime
            width: (parent.width - parent.spacing) / 2
            placeholderText: "End (9:40 AM)"
            Accessible.name: "End"
            Accessible.description: root.editErrorField === "end" ? root.editError : ""
            foreground: root.theme.foreground
            font.family: root.theme.fontFamily
            onTextChanged: root.editEndText = text
            onAccepted: editNotesField.forceActiveFocus()
          }
        }

        TextField {
          height: Math.max(root.theme.target, implicitHeight)
          id: editNotesField
          // Focus selects the whole value, so typing replaces it.
          onActiveFocusChanged: if (activeFocus) Qt.callLater(function() { editNotesField.selectAll() })
          visible: root.editMode !== "task"
          width: parent.width
          placeholderText: "Notes (optional)"
          foreground: root.theme.foreground
          font.family: root.theme.fontFamily
          onTextChanged: root.editNotesText = text
          onAccepted: root.submitEditTimer()
        }

        // Task mode: how many sessions this touches, or that it merges.
        // Otherwise: the session-time validation message, if any.
        Text {
          visible: text !== ""
          width: parent.width
          textFormat: Text.PlainText
          text: root.editError !== "" ? root.editError
            : [root.editProjectHint, root.editTaskHint].filter(function(h) { return h !== "" }).join("\n")
          color: root.editError !== "" ? root.theme.errorText : root.theme.dim
          font.family: root.theme.fontFamily
          font.pixelSize: Style.font.bodySmall
          wrapMode: Text.Wrap
          // An error is announced when it appears; a hint is plain text.
          Accessible.role: root.editError !== "" ? Accessible.AlertMessage : Accessible.StaticText
          Accessible.name: text
        }

        NotchButton {
          theme: root.theme
          width: parent.width
          leftAlign: true
          text: "Save"
          hint: "enter"
          onClicked: root.submitEditTimer()
        }
      }
    }

    // ---------- Recent timers: header (+ quick-add trigger), the
    // inline quick-add row, then the list ----------
    // No `visible: displayedTasks.length > 0` gate on this whole
    // section any more -- the header (and the "+" it now carries) has
    // to stay reachable even with zero recent timers, e.g. right after
    // a fresh install, or there'd be no way to add the very first one.
    // The Repeater below still naturally collapses to nothing on an
    // empty model without an explicit visible binding.
    Column {
      id: taskList
      width: parent.width
      spacing: Style.space(8)

      // Rows are recreated on every refresh (visibleItems is a plain
      // array), and a delegate created under a resting pointer gets a
      // hover of its own. Only real pointer movement may move the
      // cursor, or a poll would steal the keyboard selection. Measured
      // against the popout's full-screen window, which never moves:
      // this list and the card around it shift when the edit form,
      // totals or an error line show or hide (the card's top moves
      // too with a bottom or side bar).
      PointerMoveGate {
        id: pointerGate
        referenceItem: taskList.Window.contentItem
      }

      Item {
        width: parent.width
        height: Math.max(sectionHeader.implicitHeight, quickAddToggle.height)

        PanelSectionHeader {
          id: sectionHeader
          anchors.left: parent.left
          anchors.verticalCenter: parent.verticalCenter
          text: "RECENT TIMERS"
          foreground: root.theme.foreground
          fontFamily: root.theme.fontFamily
        }

        // Klokki-style quick add: one editable row, not a form --
        // see quickAdding's own comment. Assigning a real
        // client/project happens after the fact via the edit form
        // near the hero, not up front here.
        // A NotchButton, so Tab reaches it with the panel's 0.55 ring.
        NotchButton {
          id: quickAddToggle
          theme: root.theme
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          iconText: root.quickAdding ? "󰅖" : "󰐕"
          iconSize: root.theme.fontTitle
          accessibleName: root.quickAdding ? "Cancel quick add" : "Add timer"
          tooltipText: root.quickAdding ? "Cancel" : "Add timer (n)"
          onClicked: root.quickAdding ? root.cancelQuickAdd() : root.openQuickAdd()
        }
      }

      // Styled like a real timer row below (icon + label slot at the
      // same positions rowIcon/labels use) so it reads as "a new row
      // that already exists, waiting for a name" rather than a
      // separate form bolted on -- the whole point of quick add.
      Item {
        width: parent.width
        visible: root.quickAdding
        height: quickAddField.implicitHeight + Style.space(16)

        Rectangle {
          anchors.fill: parent
          radius: Style.cornerRadius
          color: Qt.rgba(root.theme.foreground.r, root.theme.foreground.g, root.theme.foreground.b, 0.06)
        }

        Item {
          width: Style.bar.iconCanvas
          height: Style.bar.iconCanvas
          anchors.left: parent.left
          anchors.leftMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter

          OpticalGlyph {
            anchors.fill: parent
            text: "󰐊"
            fontFamily: root.theme.fontFamily
            fontSize: Style.bar.iconFont
            color: root.theme.foreground
          }
        }

        TextField {
          height: Math.max(root.theme.target, implicitHeight)
          id: quickAddField
          anchors.left: parent.left
          anchors.leftMargin: Style.space(10) + Style.bar.iconCanvas + Style.space(10)
          anchors.right: parent.right
          anchors.rightMargin: Style.space(10)
          anchors.verticalCenter: parent.verticalCenter
          placeholderText: "New task, or type to find a recent one…"
          foreground: root.theme.foreground
          font.family: root.theme.fontFamily
          // Typing narrows the list below (visibleTasks); a changed
          // query drops any arrow-picked row so Enter can't restart
          // something that's no longer what the text describes.
          onTextChanged: {
            root.quickAddQuery = text
            root.cursorActive = false
            root.selectedIndex = 0
            root.selectedItemKey = ""
          }
          onAccepted: root.submitQuickAdd()
          Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Down) {
              root.moveCursor(1)
              event.accepted = true
            } else if (event.key === Qt.Key_Up) {
              if (root.cursorActive && root.selectedIndex === 0) root.cursorActive = false
              else root.moveCursor(-1)
              event.accepted = true
            } else if (event.key === Qt.Key_Escape) {
              if (root.cursorActive) root.cursorActive = false
              else root.cancelQuickAdd()
              event.accepted = true
            }
          }
        }
      }

      // Not Button here: Button is single-line, and a combined label
      // at body size ran under the trailing time instead of eliding.
      // This anchors the label block between the icon and the time
      // (same technique as the hero row above: heroLabels anchored
      // icon.right..heroTime.left) so both label lines are actually
      // bounded and elide instead of overflowing -- task (the specific
      // thing being timed) bold and larger on top, project › client
      // dim and smaller below (client drops off first via elide if it
      // doesn't fit), time always visible on the right. Hover/active
      // fills reuse Style's own token functions (the same ones
      // Button.qml uses internally) so the look still matches the rest
      // of the kit without Button's single-line layout.
      //
      // One delegate for both item kinds (see visibleItems): a task row,
      // or -- under the expanded task -- one of its sessions, indented
      // to the label column. Not a Loader over two components: Loader
      // can't pass required properties through to what it loads.
      Repeater {
        model: root.visibleItems
        Item {
          id: row
          required property var modelData
          required property int index
          readonly property bool isSession: modelData.kind === "session"
          readonly property var task: modelData.task
          readonly property var entry: isSession ? modelData.entry : null
          readonly property bool isActive: !isSession && root.isTaskActive(task)
          readonly property bool isExpanded: !isSession && root.expandedKey === Model.taskKey(task)
          readonly property bool rowSelected: root.cursorActive && root.selectedIndex === index
          readonly property int displaySeconds: (task.totalSeconds || 0) + (isActive ? root.shell.elapsedSeconds : 0)
          readonly property string primaryLabel: task.task !== "" ? task.task : task.projectName
          // Client › Project, matching notch's own tooltip breadcrumb
          // convention (internal/status.FormatJSON: "%s › %s\n%s" =
          // client, project, task) -- same order the hero above uses,
          // rather than a third, invented order for this row.
          readonly property string secondaryLabel: task.task !== ""
            ? ((task.clientName ? task.clientName + " › " : "") + task.projectName)
            : task.clientName
          readonly property string billing: isSession ? "" : Model.billingLabel(task)

          readonly property bool sessionRunning: isSession && !entry.endTime
          readonly property int sessionSeconds: !isSession ? 0
            : (sessionRunning ? root.shell.elapsedSeconds : (entry.durationSeconds || 0))

          width: parent.width
          height: isSession
            ? sessionLabel.implicitHeight + Style.space(10)
            : Math.max(root.theme.target, labels.implicitHeight + Style.space(16))

          // Read as one button: what clicking it does, then what it shows.
          Accessible.role: isSession ? Accessible.ListItem : Accessible.Button
          Accessible.name: isSession
            ? Model.formatSessionLabel(entry.startTime, entry.endTime, root.shell.nowMs) + ", " + Model.formatSeconds(sessionSeconds)
              + (entry.paid ? ", paid" : entry.invoiced ? ", invoiced" : "")
            : (isActive ? "Stop " : "Start ") + primaryLabel
          Accessible.description: isSession ? "" : [secondaryLabel, Model.formatSeconds(displaySeconds), isActive ? "running" : "", billing]
            .filter(function(s) { return s !== "" }).join(", ")
          Accessible.onPressAction: root.activateItem(modelData)

          // Keep the keyboard cursor in view when the panel scrolls.
          onRowSelectedChanged: if (rowSelected) root.shell.ensureVisible(row)

          MouseArea {
            id: rowMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: row.isSession ? Qt.ArrowCursor : Qt.PointingHandCursor
            onClicked: root.activateItem(row.modelData)
            // Hover moves the one shared cursor (CursorSurface's
            // contract: a single highlight across mouse and keyboard).
            // Not while quick-adding, though -- there the cursor is
            // what Enter restarts, and a mouse that happens to rest
            // over the list mustn't quietly change that.
            onPositionChanged: function(mouse) {
              if (root.quickAdding || !pointerGate.moved(row, mouse)) return
              root.cursorActive = true
              root.setCursor(row.index)
            }
            onExited: if (!root.quickAdding && root.selectedIndex === row.index) root.cursorActive = false
          }

          CursorSurface {
            anchors.fill: parent
            anchors.leftMargin: row.isSession ? Style.space(10) + Style.bar.iconCanvas : 0
            hasCursor: row.rowSelected
            current: row.isActive || row.sessionRunning
            foreground: root.theme.foreground
          }

          // The keyboard cursor's ring at the panel's 0.55 focus alpha:
          // CursorSurface draws the shell's hover border, 0.25 by default
          // (1.92:1), under the 3:1 a focus indicator needs.
          Rectangle {
            anchors.fill: parent
            anchors.leftMargin: row.isSession ? Style.space(10) + Style.bar.iconCanvas : 0
            visible: row.rowSelected
            color: "transparent"
            radius: root.theme.radius
            border.width: root.theme.focusWidth
            border.color: root.theme.focusRing
          }

          // ----- task row -----

          // Fixed-size box, not a plain Text sized to its own glyph:
          // "▶"/"⚡" (still-different-width, same issue the bar icon
          // already hit) shifted `labels` sideways every time a row's
          // active state flipped, since labels anchors to rowIcon.right.
          // Nerd Font md-play/md-stop (matching the bar icon's own
          // md-timer/md-stop) rendered via OpticalGlyph inside a fixed
          // canvas, same as the bar icon, so this can't recur regardless
          // of which two glyphs are swapped in.
          Item {
            id: rowIcon
            visible: !row.isSession
            width: Style.bar.iconCanvas
            height: Style.bar.iconCanvas
            anchors.left: parent.left
            anchors.leftMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter

            OpticalGlyph {
              anchors.fill: parent
              text: row.isActive ? "󰓛" : "󰐊"
              fontFamily: root.theme.fontFamily
              fontSize: Style.bar.iconFont
              color: root.theme.foreground
            }
          }

          // Expand/collapse the row's sessions -- its own click target,
          // so clicking the rest of the row still starts/stops.
          Item {
            id: chevron
            // Sessions need notch v0.10.0 (entries --project --task).
            visible: !row.isSession && root.shell.features.sessions
            width: Style.bar.iconCanvas
            height: Style.bar.iconCanvas
            anchors.right: parent.right
            anchors.rightMargin: Style.space(6)
            anchors.verticalCenter: parent.verticalCenter

            OpticalGlyph {
              anchors.fill: parent
              text: row.isExpanded ? "󰅀" : "󰅂"
              fontFamily: root.theme.fontFamily
              fontSize: Style.bar.iconFont
              color: chevronMouse.containsMouse || row.isExpanded
                ? root.theme.foreground : root.theme.dim
            }

            // A 44 px target centred on the 16 px glyph, over the row's
            // own MouseArea.
            MouseArea {
              id: chevronMouse
              anchors.centerIn: parent
              width: root.theme.target
              height: root.theme.target
              enabled: !row.isSession && !root.quickAdding
              Accessible.role: Accessible.Button
              Accessible.name: (row.isExpanded ? "Hide sessions of " : "Show sessions of ") + row.primaryLabel
              Accessible.onPressAction: root.toggleExpand(row.task)
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.toggleExpand(row.task)

              PanelToolTip {
                visible: chevronMouse.containsMouse
                text: row.isExpanded ? "Hide sessions (←)" : "Show sessions (→) · e edits · Delete removes"
                fontFamily: root.theme.fontFamily
              }
            }
          }

          Text {
            id: rowTime
            visible: !row.isSession
            textFormat: Text.PlainText
            text: Model.formatSeconds(row.displaySeconds)
            color: row.isActive ? root.theme.foreground : root.theme.dim
            font.family: root.theme.fontFamily
            font.pixelSize: Style.font.bodySmall
            anchors.right: chevron.left
            anchors.rightMargin: Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
          }

          Column {
            id: labels
            visible: !row.isSession
            anchors.left: rowIcon.right
            anchors.leftMargin: Style.space(10)
            anchors.right: rowTime.left
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(1)

            Text {
              textFormat: Text.PlainText
              text: row.primaryLabel
              color: root.theme.foreground
              font.family: root.theme.fontFamily
              font.pixelSize: Style.font.body
              font.bold: true
              elide: Text.ElideRight
              width: parent.width
            }

            // Client › project elides first; the billing status after
            // it always stays readable.
            Item {
              visible: row.secondaryLabel !== "" || row.billing !== ""
              width: parent.width
              height: Math.max(secondaryText.implicitHeight, billingText.implicitHeight)

              Text {
                id: secondaryText
                textFormat: Text.PlainText
                text: row.secondaryLabel
                // On the running row's selected fill, dim only where it
                // still passes 4.5:1 (theme.dimOnSelected).
                color: row.isActive ? root.theme.dimOnSelected : root.theme.dim
                font.family: root.theme.fontFamily
                font.pixelSize: Style.font.caption
                elide: Text.ElideRight
                anchors.left: parent.left
                width: Math.min(implicitWidth, parent.width - (billingText.visible ? billingText.implicitWidth : 0))
              }

              Text {
                id: billingText
                visible: row.billing !== ""
                textFormat: Text.PlainText
                text: (row.secondaryLabel !== "" ? " · " : "") + row.billing
                // Paid in the accent, invoiced dim -- the TUI's own
                // badge weighting.
                color: row.billing === "paid" ? root.theme.accentText
                  : row.isActive ? root.theme.dimOnSelected : root.theme.dim
                font.family: root.theme.fontFamily
                font.pixelSize: Style.font.caption
                anchors.left: secondaryText.right
              }
            }
          }

          // ----- session row -----

          Text {
            id: sessionTime
            visible: row.isSession
            textFormat: Text.PlainText
            text: Model.formatSeconds(row.sessionSeconds)
            color: row.sessionRunning ? root.theme.foreground : root.theme.dim
            font.family: root.theme.fontFamily
            font.pixelSize: Style.font.caption
            anchors.right: parent.right
            anchors.rightMargin: Style.space(6) + Style.bar.iconCanvas + Style.space(4)
            anchors.verticalCenter: parent.verticalCenter
          }

          // PAID wins over INVOICED: notch only allows paid on an
          // invoiced entry, so both flags set just means paid.
          Text {
            id: sessionBadge
            visible: row.isSession && (row.entry.paid || row.entry.invoiced)
            textFormat: Text.PlainText
            text: row.isSession && row.entry.paid ? "PAID" : "INVOICED"
            color: row.isSession && row.entry.paid ? root.theme.accentText : root.theme.dim
            font.family: root.theme.fontFamily
            font.pixelSize: Style.font.caption
            font.bold: true
            font.letterSpacing: 1.2
            anchors.right: sessionTime.left
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
          }

          Text {
            id: sessionLabel
            visible: row.isSession
            textFormat: Text.PlainText
            text: row.isSession ? Model.formatSessionLabel(row.entry.startTime, row.entry.endTime, root.shell.nowMs) : ""
            color: root.theme.foreground
            font.family: root.theme.fontFamily
            font.pixelSize: Style.font.bodySmall
            elide: Text.ElideRight
            anchors.left: parent.left
            anchors.leftMargin: Style.space(10) + Style.bar.iconCanvas + Style.space(10)
            anchors.right: sessionBadge.visible ? sessionBadge.left : sessionTime.left
            anchors.rightMargin: Style.space(10)
            anchors.verticalCenter: parent.verticalCenter
          }
        }
      }
    }
  }
}
