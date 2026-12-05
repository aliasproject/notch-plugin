import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// The Timers tab body (ALI-2620), drawn from the design canvas's
// RdBarTimers, RdBarRowActions, RdBarQuickAdd, RdBarEditor and RdBarDelete
// boards, and doing what the TUI's Timers tab does:
//
//   - range chips: Today, Week, Month, All and Custom (t w m a f, the TUI's
//     keys). Each load reads `notch entries --from --to -json` for the
//     range, recomputed from the clock;
//   - quick add: type to filter recent tasks, Enter starts the picked one
//     or the typed text, where "task @client/project" places it;
//   - the list: the range's entries grouped by the day they started, each
//     day with its subtotal, and within a day by task, so a task worked on
//     twice that day is one row. Each row has a start/stop button, the
//     task, client › project, its time and its status (▶ ○ ◐ ●, a glyph
//     and a word, never colour alone);
//   - row actions: the row under the pointer or the keyboard cursor shows
//     invoiced, paid, edit and delete (i, p, e, Delete) in place of its
//     time;
//   - sessions: → (or the chevron) expands a row into its sessions, each
//     editable;
//   - the editor: Edit entry fills the panel (takesPanel) with labelled
//     fields, Invoiced and Paid switches, and Save, Cancel and Delete. A
//     field's error is drawn under it and read as its description;
//   - delete asks through the shell's confirm, Keep it selected first.
//
// Tab contract: see README's "Panel layout".
Item {
  id: root

  required property var shell
  required property NotchTheme theme
  property bool active: false
  readonly property bool ready: true
  // A field here holds the keyboard: the shell stops its key catcher.
  readonly property bool blocksKeys: editingTimer || quickAddFocused || customFocused
  // The editor fills the panel: the shell hides the tab row and footer.
  readonly property bool takesPanel: editingTimer
  readonly property var shortcuts: [
    { key: "↑ ↓", label: "Move" },
    { key: "→ ←", label: "Show or hide sessions" },
    { key: "enter", label: "Start or stop the row" },
    { key: "n", label: "Start a timer" },
    { key: "e", label: "Edit" },
    { key: "i", label: "Toggle invoiced" },
    { key: "p", label: "Toggle paid" },
    { key: "x, del", label: "Delete" },
    { key: "t w m a", label: "Today, week, month, all" },
    { key: "f", label: "Custom range" }
  ]

  implicitHeight: editingTimer ? editor.implicitHeight : listColumn.implicitHeight

  // ---------- state ----------

  // The range chip that's on (Model.timerRanges), and Custom's dates
  // ("YYYY-MM-DD", "" for an open side).
  property string rangeId: "week"
  property string customFrom: ""
  property string customTo: ""
  // Custom's From and To fields are open, and their errors.
  property bool customOpen: false
  property string customFromError: ""
  property string customToError: ""
  readonly property bool customFocused: customOpen && (customFromField.input.activeFocus || customToField.input.activeFocus)

  // `notch entries` for the range, newest first, and the list built from
  // it (Model.groupEntries).
  property var entries: []
  readonly property var days: Model.groupEntries(entries)
  property bool entriesLoaded: false
  // `notch tasks -json`: recent tasks, for quick add and resume.
  property var recentTasks: []

  // Quick add's text, and whether its field has focus.
  property string query: ""
  readonly property bool quickAddFocused: quickAdd.input.activeFocus
  readonly property bool searching: query.trim() !== ""
  readonly property var quickAddParsed: Model.parseQuickAdd(query)
  // Recent tasks matching the text before any "@client/project".
  readonly property var matches: searching
    ? Model.filterTasks(quickAddPool, shell.features.placement ? quickAddParsed.task : query).slice(0, 8)
    : []
  // Recent tasks with the running one first: `tasks -json` counts finished
  // entries only, so a task started for the first time isn't in it yet.
  readonly property var quickAddPool: {
    if (!shell.running) return recentTasks
    var runningKey = Model.taskKey({ projectId: shell.statusProjectId, task: shell.statusTask })
    var rest = recentTasks.filter(function(t) { return Model.taskKey(t) !== runningKey })
    var own = recentTasks.filter(function(t) { return Model.taskKey(t) === runningKey })[0]
    return [own || { projectId: shell.statusProjectId, projectName: shell.statusProjectName,
      clientName: shell.statusClientName, task: shell.statusTask, totalSeconds: 0, entryCount: 0 }].concat(rest)
  }

  // The row expanded into its sessions (its key), one at a time.
  property string expandedKey: ""

  // Keyboard cursor, the same shape as the shell's other lists: nothing is
  // highlighted until an arrow key or the pointer moves, and it follows its
  // item (selectedKey) when rows above it come or go.
  property bool cursorActive: false
  property string selectedKey: ""

  // What the resume button restarts while idle: the most recent task.
  readonly property var resumeTask: !shell.running && recentTasks.length > 0 ? recentTasks[0] : null

  // ---------- the list's lines ----------

  // Everything the Repeater draws, in order: day headings, rows, and the
  // expanded row's sessions; while searching, the matching recent tasks.
  // Each has a key; all but headings can hold the cursor.
  readonly property var lines: {
    var out = []
    if (searching) {
      for (var m = 0; m < matches.length; m++)
        out.push({ kind: "task", key: "q:" + Model.taskKey(matches[m]), task: matches[m] })
      return out
    }
    for (var d = 0; d < days.length; d++) {
      var day = days[d]
      out.push({ kind: "day", key: "d:" + day.key, day: day })
      for (var r = 0; r < day.rows.length; r++) {
        var row = day.rows[r]
        out.push({ kind: "row", key: "r:" + row.key, row: row })
        if (expandedKey === row.key) {
          for (var s = 0; s < row.entries.length; s++)
            out.push({ kind: "session", key: "s:" + row.entries[s].id, entry: row.entries[s], row: row })
        }
      }
    }
    return out
  }

  readonly property var cursorKeys: lines.filter(function(l) { return l.kind !== "day" }).map(function(l) { return l.key })
  readonly property var cursorLine: {
    if (!cursorActive) return null
    for (var i = 0; i < lines.length; i++) if (lines[i].key === selectedKey) return lines[i]
    return null
  }

  onLinesChanged: {
    pointerGate.reset()
    if (cursorActive && cursorKeys.indexOf(selectedKey) < 0) cursorActive = false
  }

  function moveCursor(dy) {
    pointerGate.reset()
    var keys = cursorKeys
    if (keys.length === 0) return
    var i = cursorActive ? keys.indexOf(selectedKey) : -1
    if (i < 0) i = dy < 0 ? keys.length - 1 : 0
    else i = Math.max(0, Math.min(keys.length - 1, i + dy))
    cursorActive = true
    selectedKey = keys[i]
  }

  function setCursor(key) {
    cursorActive = true
    selectedKey = key
  }

  // ---------- tab contract ----------

  function panelOpened() {
    cursorActive = false
    selectedKey = ""
    expandedKey = ""
    loadEntries()
    loadTasks()
  }

  function panelClosed() {
    closeCustom()
    clearQuickAdd()
    editingTimer = false
  }

  onActiveChanged: if (!active) {
    closeCustom()
    clearQuickAdd()
    editingTimer = false
  }

  function keyMove(dx, dy) {
    if (dy !== 0) moveCursor(dy)
    else if (dx !== 0) expandAtCursor(dx)
  }

  // Enter or Space. false with nothing selected: the shell then stops or
  // resumes from the hero.
  function keyActivate() {
    var l = cursorLine
    if (!l) return false
    if (l.kind === "row") toggleRow(l.row)
    else if (l.kind === "session") openEditEntry(l.entry)
    else if (l.kind === "task") startMatch(l.task)
    return true
  }

  function keyDelete() {
    var l = cursorLine
    if (!l || !shell.features.delete) return false
    if (l.kind === "row") confirmDelete(l.row.entries.filter(function(e) { return true }), l.row)
    else if (l.kind === "session") confirmDelete([l.entry], l.row)
    else return false
    return true
  }

  function keyText(t) {
    var k = t.toLowerCase()
    if (k === "n" || k === "+") { focusQuickAdd(); return true }
    if (k === "e") { editAtCursor(); return true }
    if (k === "x") return keyDelete()
    if (k === "i" || k === "p") { toggleBillingAtCursor(k === "i" ? "invoiced" : "paid"); return true }
    for (var i = 0; i < Model.timerRanges.length; i++) {
      if (Model.timerRanges[i].key === k && shell.features.entriesRange) { selectRange(Model.timerRanges[i].id); return true }
    }
    return false
  }

  // Tab stops in the body, in order: the range chips, Custom's fields and
  // buttons while it's open, then quick add. The rows are reached with the
  // arrow keys.
  function _focusStops() {
    var stops = []
    if (chipRow.visible) for (var i = 0; i < chipRepeater.count; i++) stops.push(chipRepeater.itemAt(i))
    if (customOpen) stops.push(customFromField, customToField, customApply, customCancel)
    stops.push(quickAdd)
    return stops.filter(function(s) { return s && s.visible && s.enabled })
  }

  function _stopIndex(stops) {
    var f = root.Window.activeFocusItem
    while (f) {
      var i = stops.indexOf(f)
      if (i >= 0) return i
      f = f.parent
    }
    return -1
  }

  function _focusStop(item) {
    if (item.focusField) item.focusField()
    else item.forceActiveFocus()
  }

  function focusFirst() {
    var stops = _focusStops()
    if (stops.length === 0) return false
    _focusStop(stops[0])
    return true
  }

  function focusLast() {
    var stops = _focusStops()
    if (stops.length === 0) return false
    _focusStop(stops[stops.length - 1])
    return true
  }

  function focusNext(direction) {
    var stops = _focusStops()
    var i = _stopIndex(stops) + (direction < 0 ? -1 : 1)
    if (i < 0 || i >= stops.length) return false
    _focusStop(stops[i])
    return true
  }

  // Tab from inside a field that holds the keys: on through the body, or
  // out to the shell's next stop.
  function tabFromField(direction) {
    if (!focusNext(direction)) shell.focusStep(direction)
  }

  Connections {
    target: root.shell
    // The running timer the editor is on stopped or went: its end is
    // only known after a reload, so close rather than save stale times.
    function onStatusLanded() {
      if (root.editingTimer && root.editRunning && !root.editEntryListed
          && (!root.shell.running || root.shell.statusEntryId !== root.editEntry.id)) root.cancelEditTimer()
    }
    // The editor's save landed: close on success, else keep it open
    // with notch's message and what was typed.
    function onActionFailed() { if (root.editSaving) root.editSaveFailed = true }
    function onRefreshed() {
      root.loadEntries()
      root.loadTasks()
      if (!root.editSaving || root.shell.actionBusy) return
      root.editSaving = false
      if (!root.editSaveFailed) { root.cancelEditTimer(); return }
      root.editFormError = root.shell.lastError !== "" ? root.shell.lastError : "notch couldn't save the entry."
    }
  }

  // ---------- reads ----------

  readonly property var currentRange: Model.rangeDates(rangeId, Date.now(), customFrom, customTo)

  function loadEntries() {
    if (!shell.features.entriesRange) return
    if (entriesProc.running) { entriesPending = true; return }
    entriesProc.command = Model.entriesCommand(Model.rangeDates(rangeId, Date.now(), customFrom, customTo))
    entriesProc.running = true
  }
  property bool entriesPending: false

  function loadTasks() {
    if (tasksProc.running) { tasksPending = true; return }
    tasksProc.running = true
  }
  property bool tasksPending: false

  Process {
    id: entriesProc
    onExited: if (root.entriesPending) { root.entriesPending = false; Qt.callLater(root.loadEntries) }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        root.entries = Model.parseEntries(text)
        root.entriesLoaded = true
        root._afterEntries()
      }
    }
  }

  Process {
    id: tasksProc
    command: ["notch", "tasks", "-json"]
    onExited: if (root.tasksPending) { root.tasksPending = false; Qt.callLater(root.loadTasks) }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.recentTasks = Model.parseTasks(text)
    }
  }

  // A reload can drop the expanded row, or the entry the editor is on
  // (deleted here or in the TUI): collapse it, or close the editor.
  function _afterEntries() {
    if (expandedKey !== "" && !days.some(function(d) { return d.rows.some(function(r) { return r.key === expandedKey }) }))
      expandedKey = ""
    if (editingTimer && editEntry && editEntryListed && !entryById(editEntry.id)) cancelEditTimer()
  }

  function entryById(id) {
    for (var i = 0; i < entries.length; i++) if (entries[i].id === id) return entries[i]
    return null
  }

  // ---------- range ----------

  function selectRange(id) {
    if (id === "custom") { openCustom(); return }
    closeCustom()
    rangeId = id
    expandedKey = ""
    cursorActive = false
    loadEntries()
  }

  function openCustom() {
    customOpen = true
    customFromError = ""
    customToError = ""
    customFromField.text = customFrom
    customToField.text = customTo
    Qt.callLater(function() { customFromField.focusField() })
  }

  function closeCustom() {
    if (!customOpen) return
    customOpen = false
    customFromError = ""
    customToError = ""
    shell.restoreFocus()
  }

  // The TUI's rules: either side can be left blank (open), a date is
  // YYYY-MM-DD, and From can't be after To.
  function applyCustom() {
    var fromText = customFromField.text.trim()
    var toText = customToField.text.trim()
    var from = Model.parseDate(fromText)
    var to = Model.parseDate(toText)
    customFromError = fromText !== "" && from === "" ? "Use a date like 2026-12-01." : ""
    customToError = toText !== "" && to === "" ? "Use a date like 2026-12-31." : ""
    if (customFromError === "" && customToError === "" && from !== "" && to !== "" && from > to)
      customToError = "Before the start."
    if (customFromError !== "" || customToError !== "") return
    customFrom = from
    customTo = to
    rangeId = "custom"
    expandedKey = ""
    cursorActive = false
    closeCustom()
    loadEntries()
  }

  // ---------- quick add ----------

  function focusQuickAdd() {
    closeCustom()
    quickAdd.focusField()
  }

  function clearQuickAdd() {
    quickAdd.text = ""
    query = ""
  }

  // Quick add's keys. With text, ↑ ↓ move through the matches and the
  // field keeps the keys (Enter starts the match). Empty, ↓ goes to the
  // list and hands the keys back to the panel, so i, p, e and Delete act
  // on the rows instead of typing into the field.
  function quickAddKey(event) {
    if (event.key === Qt.Key_Down) {
      if (!searching) shell.restoreFocus()
      moveCursor(1)
      event.accepted = true
    } else if (event.key === Qt.Key_Up) {
      if (cursorActive && cursorKeys.indexOf(selectedKey) === 0) cursorActive = false
      else moveCursor(-1)
      event.accepted = true
    } else if (event.key === Qt.Key_Escape) {
      if (cursorActive) cursorActive = false
      else if (query !== "") clearQuickAdd()
      else shell.restoreFocus()
      event.accepted = true
    } else if (event.key === Qt.Key_Tab) { tabFromField(1); event.accepted = true }
    else if (event.key === Qt.Key_Backtab) { tabFromField(-1); event.accepted = true }
  }

  function isTaskRunning(t) {
    return shell.running && t.projectId === shell.statusProjectId && t.task === shell.statusTask
  }

  function startMatch(t) {
    clearQuickAdd()
    shell.restoreFocus()
    if (!isTaskRunning(t)) shell.startTask(t.projectId, t.task)
  }

  // Enter in quick add: the match under the cursor, else the typed text
  // (notch places "task @client/project" itself).
  function submitQuickAdd() {
    var l = cursorLine
    if (l && l.kind === "task") { startMatch(l.task); return }
    var text = query.trim()
    if (text === "") return
    clearQuickAdd()
    shell.restoreFocus()
    shell.startTaskByName("", "", text, "")
  }

  // ---------- rows ----------

  function rowSeconds(row) {
    return row.seconds + Model.runningSeconds(row.runningEntry, shell.nowMs)
  }

  function rowName(row) {
    return row.task !== "" ? row.task : row.projectName
  }

  // The row's play button and Enter: stop it if it's the one running, else
  // start its task again.
  function toggleRow(row) {
    if (row.runningEntry) shell.stopTimer()
    else shell.startTask(row.projectId, row.task)
  }

  function expandAtCursor(dx) {
    var l = cursorLine
    if (!l || (l.kind !== "row" && l.kind !== "session")) return
    if (dx > 0) {
      if (l.kind === "row") expandedKey = l.row.key
    } else if (expandedKey === l.row.key) {
      expandedKey = ""
      setCursor("r:" + l.row.key)
    }
  }

  function toggleExpand(row) {
    expandedKey = expandedKey === row.key ? "" : row.key
  }

  // e: a session, or a row of one session, opens the editor; a row of
  // several opens its sessions to pick one; nothing selected edits the
  // running timer.
  function editAtCursor() {
    var l = cursorLine
    if (l && l.kind === "session") openEditEntry(l.entry)
    else if (l && l.kind === "row") editRow(l.row)
    else if (!l) openEditTimer()
  }

  function editRow(row) {
    if (row.entries.length === 1) { openEditEntry(row.entries[0]); return }
    expandedKey = row.key
    setCursor("s:" + row.entries[0].id)
  }

  function toggleBillingAtCursor(which) {
    var l = cursorLine
    if (!l) return
    if (l.kind === "row") toggleBilling(l.row.entries, which)
    else if (l.kind === "session") toggleBilling([l.entry], which)
  }

  function toggleBilling(list, which) {
    if (!shell.features.billing) return
    var t = Model.billingToggle(list, which)
    if (t) shell.runAction(Model.eachEntryCommand("edit", t.ids, t.flags))
  }

  // The board's confirm: "Delete this entry?" and what goes; several
  // sessions of one row go together.
  function confirmDelete(list, row) {
    if (list.length === 0) return
    var name = "“" + (row ? rowName(row) : (list[0].task || list[0].projectName)) + "”"
    var secs = 0
    for (var i = 0; i < list.length; i++)
      secs += list[i].endTime ? (list[i].durationSeconds || 0) : Model.runningSeconds(list[i], shell.nowMs)
    var running = list.some(function(e) { return !e.endTime })
    var msg
    if (list.length === 1) {
      var when = Model.formatSessionLabel(list[0].startTime, list[0].endTime, shell.nowMs).replace(/^(Today|Yesterday) /, function(m) { return m.toLowerCase() })
      msg = name + ", " + when + ", " + Model.formatSeconds(secs) + "."
    } else {
      var day = Model.dayHeading(Model.startOfDayMs(Date.parse(list[0].startTime)), shell.nowMs)
      day = day === "TODAY" || day === "YESTERDAY" ? day.toLowerCase() : day.charAt(0) + day.slice(1).toLowerCase()
      msg = name + ", " + day + ", " + list.length + " sessions, " + Model.formatSeconds(secs) + "."
    }
    if (running) msg += " Includes the running timer."
    msg += " This can’t be undone."
    shell.requestConfirm(msg, "Delete", Model.eachEntryCommand("delete", list.map(function(e) { return e.id })),
      list.length === 1 ? "Delete this entry?" : "Delete these " + list.length + " entries?")
  }

  // ---------- the editor ----------

  property bool editingTimer: false
  // The entry being edited, as it was when the editor opened, and whether
  // it came from the list (so a reload without it closes the editor).
  property var editEntry: null
  property bool editEntryListed: false
  readonly property bool editRunning: editEntry !== null && !editEntry.endTime
  property string editClientText: ""
  property string editProjectText: ""
  property string editOrigClient: ""
  property string editOrigProject: ""
  property bool editingUncategorized: false
  property bool editInvoiced: false
  property bool editPaid: false
  property string editTaskError: ""
  property string editStartError: ""
  property string editEndError: ""
  property string editFormError: ""
  // A save is with notch, and whether it failed.
  property bool editSaving: false
  property bool editSaveFailed: false

  // The running entry, from the hero (BarWidget.editRunning).
  function openEditTimer() {
    if (!shell.running) return
    var e = entryById(shell.statusEntryId)
    if (!e) e = {
      id: shell.statusEntryId, task: shell.statusTask, notes: shell.statusNotes, projectId: shell.statusProjectId,
      projectName: shell.statusProjectName, clientName: shell.statusClientName, startTime: shell.statusStartTime,
      invoiced: false, paid: false
    }
    openEditEntry(e)
  }

  function openEditEntry(e) {
    if (!e || !(e.id > 0)) return
    closeCustom()
    clearQuickAdd()
    editEntry = e
    editEntryListed = entryById(e.id) !== null
    var client = e.clientName || ""
    var project = e.projectName || ""
    // Quick add's catch-all opens blank, with the current value as the
    // placeholder: blank keeps it.
    editingUncategorized = client === "Uncategorized" && project === "General"
    if (editingUncategorized) { client = ""; project = "" }
    editOrigClient = client
    editOrigProject = project
    editClientText = client; editClientField.text = client
    editProjectText = project; editProjectField.text = project
    editTaskField.text = e.task || ""
    editNotesField.text = e.notes || ""
    editStartField.text = Model.formatClockTime(Date.parse(e.startTime))
    editEndField.text = e.endTime ? Model.formatClockTime(Date.parse(e.endTime)) : ""
    editInvoiced = !!e.invoiced
    editPaid = !!e.paid
    editTaskError = ""; editStartError = ""; editEndError = ""; editFormError = ""
    editingTimer = true
    Qt.callLater(function() { editTaskField.focusField() })
  }

  function cancelEditTimer() {
    editSaving = false
    editingTimer = false
    editEntry = null
    shell.restoreFocus()
  }

  // The client or project changed from what the editor opened with. Only
  // then are --client-name/--project-name sent: re-sending an untouched
  // pair would re-resolve it by name. Both blank isn't a move.
  function _placementChanged(client, project) {
    if (client === "" && project === "") return false
    return client.toLowerCase() !== editOrigClient.toLowerCase()
      || project.toLowerCase() !== editOrigProject.toLowerCase()
  }

  // The client's projects when the typed client is one, else all.
  readonly property var editMatchedClient: {
    var q = editClientText.trim().toLowerCase()
    if (q === "") return null
    for (var i = 0; i < shell.allClients.length; i++)
      if (shell.allClients[i].name.toLowerCase() === q) return shell.allClients[i]
    return null
  }
  readonly property var editProjectOptions: editMatchedClient
    ? shell.allProjects.filter(function(p) { return p.clientId === editMatchedClient.id })
    : shell.allProjects

  // A changed client makes the project suspect: notch resolves the project
  // under the new client, creating it there. Keep it only if the client has
  // it; else restore the original (client changed back) or the client's
  // only project.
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

  // What a half-blank pair will do once saved (ResolveOrCreateProject).
  readonly property string editPlacementHint: {
    if (!editingTimer) return ""
    var client = editClientText.trim()
    var project = editProjectText.trim()
    if (!_placementChanged(client, project)) return ""
    if (client !== "" && project === "") return "No project picked: it goes under a project named “" + client + "”."
    if (client === "" && project !== "")
      return "No client picked: it goes under an existing “" + project + "” project of any client, or a new client named “" + project + "”."
    return ""
  }

  readonly property string editDateLabel: editEntry
    ? (function(d) { return Model._weekdays[d.getDay()] + " " + Model._months[d.getMonth()] + " " + d.getDate() })(new Date(Date.parse(editEntry.startTime)))
    : ""

  function submitEdit() {
    if (editSaving) return
    if (shell.actionBusy) { editFormError = "Still finishing the last change. Try again in a moment."; return }
    var e = editEntry
    var task = editTaskField.text.trim()
    var client = editClientText.trim()
    var project = editProjectText.trim()
    var notes = editNotesField.text.trim()
    editTaskError = ""; editStartError = ""; editEndError = ""; editFormError = ""

    var cmd = ["notch", "edit", "--id", String(e.id)]
    if (task === "" && (e.task || "") !== "") editTaskError = "Enter what you're working on."
    else if (task !== (e.task || "")) cmd.push("--task", task)
    if (_placementChanged(client, project)) {
      if (client !== "") cmd.push("--client-name", client)
      if (project !== "") cmd.push("--project-name", project)
    }

    // Times on the entry's own day; an end before the start is the next
    // day only for an entry that already ran past midnight.
    var origStartMs = Date.parse(e.startTime)
    var dayMs = Model.startOfDayMs(origStartMs)
    var startMs = Model.parseClockTime(editStartField.text, dayMs, origStartMs)
    if (isNaN(startMs)) editStartError = "Use a time like 9:05 AM or 14:30."
    else if (Model.formatClockTime(startMs) === Model.formatClockTime(origStartMs)) startMs = origStartMs
    else if (startMs > Date.now()) editStartError = "Can't be in the future."
    else cmd.push("--start", Model.toRfc3339(startMs))
    if (e.endTime && !isNaN(startMs)) {
      var origEndMs = Date.parse(e.endTime)
      var endMs = Model.parseClockTime(editEndField.text, dayMs, origEndMs)
      if (isNaN(endMs)) editEndError = "Use a time like 9:40 AM or 15:10."
      else {
        var endChanged = Model.formatClockTime(endMs) !== Model.formatClockTime(origEndMs)
        if (!endChanged) endMs = origEndMs
        else if (endMs < startMs && Model.startOfDayMs(origEndMs) !== dayMs)
          endMs = Model.parseClockTime(editEndField.text, Model.nextDayStartMs(dayMs), origEndMs)
        if (endMs < startMs) editEndError = "Before the start"
        else if (endMs > Date.now()) editEndError = "Can't be in the future."
        else if (endChanged) cmd.push("--end", Model.toRfc3339(endMs))
      }
    }
    if (notes !== (e.notes || "").trim()) cmd.push("--notes", notes)
    if (shell.features.billing && !editRunning) {
      if (editInvoiced !== !!e.invoiced) cmd.push("--invoiced=" + editInvoiced)
      if (editPaid !== !!e.paid) cmd.push("--paid=" + editPaid)
    }
    if (editTaskError !== "" || editStartError !== "" || editEndError !== "") {
      Qt.callLater(function() {
        if (root.editTaskError !== "") editTaskField.focusField()
        else if (root.editStartError !== "") editStartField.focusField()
        else editEndField.focusField()
      })
      return
    }
    if (cmd.length <= 4) { cancelEditTimer(); return }
    // Stays open until notch answers (Connections: onRefreshed).
    editSaving = true
    editSaveFailed = false
    shell.runAction(cmd)
  }

  function deleteFromEditor() {
    if (!editEntry || !shell.features.delete) return
    confirmDelete([editEntry], null)
  }

  // Tab and Shift+Tab inside the editor, in reading order.
  function _editorStops() {
    return [editBack, editTaskField, editClientField, editProjectField, editStartField, editEndField,
      editNotesField, invoicedSwitch, paidSwitch, editSave, editCancel, editDelete]
      .filter(function(s) { return s.visible && s.enabled })
  }

  function editorTab(direction) {
    var stops = _editorStops()
    var i = _stopIndex(stops)
    i = i < 0 ? 0 : (i + (direction < 0 ? -1 : 1) + stops.length) % stops.length
    _focusStop(stops[i])
  }

  // The shell's restoreFocus while the editor is open (a delete confirm
  // over it closed): back to Delete, which opened it.
  function focusEditor() {
    if (!editingTimer) return false
    if (editDelete.visible) editDelete.forceActiveFocus()
    else editTaskField.focusField()
    return true
  }

  // ---------- the list ----------

  Column {
    id: listColumn
    width: parent.width
    visible: !root.editingTimer
    spacing: Style.spacing.panelGap

    // Range chips. Hidden while quick add has text: the matches replace
    // the list.
    Row {
      id: chipRow
      visible: !root.searching && root.shell.features.entriesRange
      spacing: Style.space(2)

      Repeater {
        id: chipRepeater
        model: Model.timerRanges
        NotchChip {
          required property var modelData
          theme: root.theme
          text: modelData.label
          checked: root.customOpen ? modelData.id === "custom" : root.rangeId === modelData.id
          accessibleDescription: "Key " + modelData.key
          tooltipText: modelData.label + " (" + modelData.key + ")"
          onClicked: root.selectRange(modelData.id)
        }
      }
    }

    // Custom: From and To, each optional.
    Column {
      width: parent.width
      visible: root.customOpen
      spacing: Style.spacing.lg

      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape) { root.closeCustom(); event.accepted = true }
        else if (event.key === Qt.Key_Tab) { root.tabFromField(1); event.accepted = true }
        else if (event.key === Qt.Key_Backtab) { root.tabFromField(-1); event.accepted = true }
      }

      Row {
        width: parent.width
        spacing: Style.spacing.xxl

        NotchField {
          id: customFromField
          theme: root.theme
          width: (parent.width - parent.spacing) / 2
          label: "From"
          placeholderText: "2026-12-01"
          hintText: "Blank: from the first entry"
          errorText: root.customFromError
          onAccepted: root.applyCustom()
        }

        NotchField {
          id: customToField
          theme: root.theme
          width: (parent.width - parent.spacing) / 2
          label: "To"
          placeholderText: "2026-12-31"
          hintText: "Blank: to the last entry"
          errorText: root.customToError
          onAccepted: root.applyCustom()
        }
      }

      Row {
        width: parent.width
        spacing: Style.spacing.lg

        NotchButton {
          id: customApply
          theme: root.theme
          width: (parent.width - parent.spacing) / 2
          variant: "primary"
          bold: true
          text: "Apply"
          onClicked: root.applyCustom()
        }

        NotchButton {
          id: customCancel
          theme: root.theme
          width: (parent.width - parent.spacing) / 2
          text: "Cancel"
          onClicked: root.closeCustom()
        }
      }
    }

    // Quick add: a field with a plus, as on the board.
    NotchField {
      id: quickAdd
      theme: root.theme
      width: parent.width
      showLabel: false
      label: "Start a timer"
      placeholderText: "Start a timer… (n)"
      onTextEdited: function(t) {
        root.query = t
        root.cursorActive = false
      }
      onAccepted: root.submitQuickAdd()

      Binding {
        target: quickAdd.input
        property: "leftPadding"
        value: Style.spacing.xxl + root.theme.fontIcon + Style.spacing.controlGap
      }

      Text {
        textFormat: Text.PlainText
        text: "󰐕"
        color: root.theme.text
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontIcon
        x: Style.spacing.xxl
        y: (root.theme.target - height) / 2
        Accessible.ignored: true
      }

      Keys.onPressed: function(event) { root.quickAddKey(event) }
    }

    // An older notch: no ranges.
    Text {
      visible: !root.searching && !root.shell.features.entriesRange
      width: parent.width
      textFormat: Text.PlainText
      text: "The range list needs notch v0.11.0 or later. Run notch upgrade to get it."
      color: root.theme.dim
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontSmall
      wrapMode: Text.Wrap
    }

    // Nothing in the range.
    Text {
      visible: !root.searching && root.shell.features.entriesRange && root.entriesLoaded && root.days.length === 0
      width: parent.width
      textFormat: Text.PlainText
      text: "No entries for this range."
      color: root.theme.dim
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontSmall
      wrapMode: Text.Wrap
    }

    Column {
      id: list
      width: parent.width
      spacing: Style.space(2)
      Accessible.role: root.searching ? Accessible.List : Accessible.List
      Accessible.name: root.searching ? "Matching tasks" : "Entries"

      // Rows are rebuilt on every reload, and a row made under a resting
      // pointer gets a hover of its own: only real pointer movement moves
      // the cursor, or a reload would take the keyboard's selection.
      PointerMoveGate {
        id: pointerGate
        referenceItem: list.Window.contentItem
      }

      Repeater {
        model: root.lines

        Item {
          id: line
          required property var modelData
          readonly property string kind: modelData.kind
          readonly property bool isDay: kind === "day"
          readonly property bool isSession: kind === "session"
          readonly property bool isTask: kind === "task"
          readonly property var row: modelData.row || null
          readonly property var entry: modelData.entry || null
          readonly property var task: modelData.task || null
          readonly property bool selected: root.cursorActive && root.selectedKey === modelData.key
          readonly property bool running: kind === "row" ? row.runningEntry !== null
            : isSession ? !entry.endTime
            : isTask ? root.isTaskRunning(task) : false
          readonly property bool expanded: kind === "row" && root.expandedKey === row.key
          // Row actions replace the time while the row has the cursor.
          readonly property bool showActions: selected && (kind === "row" || isSession)
          readonly property int seconds: kind === "row" ? root.rowSeconds(row)
            : isSession ? (entry.endTime ? (entry.durationSeconds || 0) : Model.runningSeconds(entry, root.shell.nowMs))
            : isTask ? (task.totalSeconds || 0) + (running ? root.shell.elapsedSeconds : 0) : 0
          readonly property var status: kind === "row" ? Model.rowStatus(row.entries)
            : isSession ? Model.entryStatus(entry)
            : isTask ? (running ? { kind: "running", text: "▶ Running" } : Model.taskStatus(task)) : null
          readonly property string title: kind === "row" ? root.rowName(row)
            : isTask ? (task.task !== "" ? task.task : task.projectName) : ""
          readonly property string meta: {
            var t = kind === "row" ? row : task
            if (!t) return ""
            return t.task !== "" ? ((t.clientName ? t.clientName + " › " : "") + t.projectName) : (t.clientName || "")
          }

          width: list.width
          height: isDay ? dayHeader.implicitHeight + Style.spacing.xxl + Style.spacing.sm
            : isSession ? root.theme.target
            : Math.max(root.theme.heroButton, labels.implicitHeight + Style.spacing.lg * 2)

          Accessible.role: isDay ? Accessible.Heading : Accessible.ListItem
          Accessible.name: isDay ? dayTitle.text + ", " + daySub.text
            : isSession ? sessionLabel.text + ", " + Model.formatSeconds(seconds) + ", " + status.text.slice(2)
            : title + ", " + meta + ", " + Model.formatSeconds(seconds) + ", " + status.text.slice(2)

          onSelectedChanged: if (selected) root.shell.ensureVisible(line)

          // ----- day heading: TODAY · 4:13:46 · $520.03 -----
          Item {
            id: dayHeader
            visible: line.isDay
            anchors.fill: parent
            implicitHeight: Math.max(dayTitle.implicitHeight, daySub.implicitHeight)

            Text {
              id: dayTitle
              anchors.left: parent.left
              anchors.leftMargin: Style.spacing.sm
              anchors.bottom: parent.bottom
              anchors.bottomMargin: Style.spacing.sm
              textFormat: Text.PlainText
              text: line.isDay ? Model.dayHeading(line.modelData.day.dayMs, root.shell.nowMs) : ""
              color: root.theme.text
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontCaption
              font.bold: true
              font.letterSpacing: root.theme.capsSpacing
            }

            Text {
              id: daySub
              anchors.right: parent.right
              anchors.rightMargin: Style.spacing.sm
              anchors.baseline: dayTitle.baseline
              textFormat: Text.PlainText
              text: {
                if (!line.isDay) return ""
                var d = line.modelData.day
                var run = d.runningEntry
                var secs = d.seconds + Model.runningSeconds(run, root.shell.nowMs)
                var earned = d.earned + (run ? Model.earnedFor(Model.runningSeconds(run, root.shell.nowMs), run.hourlyRate) : 0)
                return Model.daySubtotal(secs, earned, d.hasRate)
              }
              color: root.theme.dim
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontCaption
            }
          }

          // ----- rows, sessions and matches -----

          HoverHandler {
            id: hover
            enabled: !line.isDay
            onPointChanged: {
              if (!hovered || !root.pointerGate_moved(line, point.position)) return
              root.setCursor(line.modelData.key)
            }
            onHoveredChanged: if (!hovered && line.selected && !root.quickAddFocused) root.cursorActive = false
          }

          Rectangle {
            visible: !line.isDay
            anchors.fill: parent
            anchors.leftMargin: line.isSession ? root.theme.target : 0
            color: line.selected ? root.theme.hoverFill
              : line.running ? root.theme.selectedFill : "transparent"
          }

          FocusRing {
            theme: root.theme
            anchors.fill: parent
            anchors.leftMargin: line.isSession ? root.theme.target : 0
            visible: line.selected
          }

          // Sessions hang off a rule under their row's play button.
          Rectangle {
            visible: line.isSession
            x: root.theme.target
            width: 1
            height: parent.height
            color: root.theme.line
          }

          NotchButton {
            id: playButton
            visible: line.kind === "row" || line.isTask
            theme: root.theme
            variant: "plain"
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            iconText: line.running ? "󰓛" : "󰐊"
            foreground: root.ink(line.running ? root.theme.success : root.theme.text, line)
            accessibleName: (line.running ? "Stop " : "Start ") + line.title
            tooltipText: accessibleName
            activeFocusOnTab: false
            onClicked: line.isTask ? root.startMatch(line.task) : root.toggleRow(line.row)
          }

          Column {
            id: labels
            visible: line.kind === "row" || line.isTask
            anchors.left: playButton.right
            anchors.right: line.showActions ? actions.left : timeBlock.left
            anchors.rightMargin: Style.spacing.lg
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(2)

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: line.title
              color: root.theme.text
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontBody
              font.bold: true
              elide: Text.ElideRight
            }

            Text {
              width: parent.width
              visible: text !== ""
              textFormat: Text.PlainText
              text: line.meta
              color: root.ink(root.theme.dim, line)
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontCaption
              elide: Text.ElideRight
            }
          }

          Text {
            id: sessionLabel
            visible: line.isSession
            anchors.left: parent.left
            anchors.leftMargin: root.theme.target + Style.spacing.xxl
            anchors.right: line.showActions ? actions.left : sessionStatus.left
            anchors.rightMargin: Style.spacing.lg
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: line.isSession ? Model.formatSessionLabel(line.entry.startTime, line.entry.endTime, root.shell.nowMs) : ""
            color: root.theme.text
            font.family: root.theme.fontFamily
            font.pixelSize: root.theme.fontSmall
            elide: Text.ElideRight
          }

          Text {
            id: sessionStatus
            visible: line.isSession && !line.showActions
            anchors.right: sessionTime.left
            anchors.rightMargin: Style.spacing.lg
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: line.status ? line.status.text : ""
            color: root.ink(root.statusColor(line.status), line)
            font.family: root.theme.fontFamily
            font.pixelSize: root.theme.fontCaption
          }

          Text {
            id: sessionTime
            visible: line.isSession && !line.showActions
            anchors.right: sessionEdit.left
            anchors.verticalCenter: parent.verticalCenter
            textFormat: Text.PlainText
            text: Model.formatSeconds(line.seconds)
            color: root.ink(root.theme.dim, line)
            font.family: root.theme.fontFamily
            font.pixelSize: root.theme.fontSmall
          }

          // A session's own edit button, always there, as on the board.
          NotchButton {
            id: sessionEdit
            visible: line.isSession && !line.showActions
            theme: root.theme
            variant: "plain"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: "󰏫"
            accessibleName: "Edit session " + sessionLabel.text
            tooltipText: "Edit session (e)"
            activeFocusOnTab: false
            onClicked: root.openEditEntry(line.entry)
          }

          // Time and status, or the row actions in their place.
          Column {
            id: timeBlock
            visible: (line.kind === "row" || line.isTask) && !line.showActions
            anchors.right: chevron.visible ? chevron.left : parent.right
            anchors.rightMargin: Style.spacing.sm
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.space(3)

            Text {
              anchors.right: parent.right
              textFormat: Text.PlainText
              text: Model.formatSeconds(line.seconds)
              color: root.ink(line.running ? root.theme.success : root.theme.text, line)
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontBody
              font.bold: line.running
            }

            Text {
              anchors.right: parent.right
              textFormat: Text.PlainText
              text: line.status ? line.status.text : ""
              color: root.ink(root.statusColor(line.status), line)
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontCaption
            }
          }

          Row {
            id: actions
            visible: line.showActions
            anchors.right: line.isSession ? parent.right : chevron.left
            anchors.verticalCenter: parent.verticalCenter

            readonly property var targets: line.isSession ? [line.entry] : (line.row ? line.row.entries : [])
            readonly property var invoiceToggle: Model.billingToggle(targets, "invoiced")
            readonly property var paidToggle: Model.billingToggle(targets, "paid")

            NotchButton {
              visible: root.shell.features.billing
              theme: root.theme
              variant: "plain"
              iconText: "󰈙"
              enabled: actions.invoiceToggle !== null
              checkable: true
              checked: actions.invoiceToggle !== null && !actions.invoiceToggle.on
              checkedFill: "transparent"
              checkedForeground: root.ink(root.theme.accentText, line)

              // On is a bar under the icon as well as its colour, so it
              // never rests on colour alone (WCAG 1.4.1).
              Rectangle {
                objectName: "checkedMark"
                visible: parent.checked
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Style.spacing.md
                width: root.theme.fontIcon
                height: root.theme.focusWidth
                color: parent.checkedForeground
              }
              accessibleName: "Toggle invoiced (i)"
              tooltipText: actions.invoiceToggle === null ? "Stop the timer before invoicing it." : "Toggle invoiced (i)"
              activeFocusOnTab: false
              onClicked: root.toggleBilling(actions.targets, "invoiced")
            }

            NotchButton {
              visible: root.shell.features.billing
              theme: root.theme
              variant: "plain"
              iconText: "󰄬"
              enabled: actions.paidToggle !== null
              checkable: true
              checked: actions.paidToggle !== null && !actions.paidToggle.on
              checkedFill: "transparent"
              checkedForeground: root.ink(root.theme.accentText, line)

              // On is a bar under the icon as well as its colour, so it
              // never rests on colour alone (WCAG 1.4.1).
              Rectangle {
                objectName: "checkedMark"
                visible: parent.checked
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.bottom: parent.bottom
                anchors.bottomMargin: Style.spacing.md
                width: root.theme.fontIcon
                height: root.theme.focusWidth
                color: parent.checkedForeground
              }
              accessibleName: "Toggle paid (p)"
              tooltipText: actions.paidToggle === null ? "Stop the timer before marking it paid." : "Toggle paid (p)"
              activeFocusOnTab: false
              onClicked: root.toggleBilling(actions.targets, "paid")
            }

            NotchButton {
              visible: root.shell.features.editTask
              theme: root.theme
              variant: "plain"
              iconText: "󰏫"
              accessibleName: "Edit (e)"
              tooltipText: "Edit (e)"
              activeFocusOnTab: false
              onClicked: line.isSession ? root.openEditEntry(line.entry) : root.editRow(line.row)
            }

            NotchButton {
              visible: root.shell.features.delete
              theme: root.theme
              variant: "plain"
              iconText: "󰆴"
              foreground: root.theme.errorText
              accessibleName: "Delete (Delete)"
              tooltipText: "Delete (Delete)"
              activeFocusOnTab: false
              onClicked: line.isSession ? root.confirmDelete([line.entry], line.row) : root.confirmDelete(line.row.entries, line.row)
            }
          }

          NotchButton {
            id: chevron
            visible: line.kind === "row"
            theme: root.theme
            variant: "plain"
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            iconText: line.expanded ? "󰅀" : "󰅂"
            foreground: root.theme.dim
            accessibleName: line.expanded ? "Hide sessions" : "Show sessions"
            tooltipText: line.expanded ? "Hide sessions (←)" : "Show sessions (→)"
            activeFocusOnTab: false
            onClicked: root.toggleExpand(line.row)
          }
        }
      }
    }

    // Under the matches: what Enter does with the text.
    Text {
      visible: root.searching && text !== ""
      width: parent.width
      leftPadding: Style.spacing.xxl
      height: Math.max(root.theme.target, implicitHeight)
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.PlainText
      text: !root.cursorLine || root.cursorLine.kind !== "task" ? Model.quickAddHint(root.query, root.shell.features.placement)
        : root.isTaskRunning(root.cursorLine.task) ? "“" + (root.cursorLine.task.task || root.cursorLine.task.projectName) + "” is running"
        : "↵ start “" + (root.cursorLine.task.task || root.cursorLine.task.projectName) + "” again"
      color: root.theme.dim
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontSmall
      elide: Text.ElideRight
    }
  }

  function pointerGate_moved(item, pos) {
    return pointerGate.moved(item, { x: pos.x, y: pos.y })
  }

  // Status text colours, from the board: running and paid stand out,
  // invoiced is plain text, unbilled dim. The glyph and word carry the
  // meaning; these pass 4.5:1 on the panel (NotchTheme).
  // A line's text colour on its fill: the hover fill under the cursor, the
  // selected fill on a running line. Each colour is kept where it reaches
  // 4.5:1 on that fill, else the full text colour takes its place (the
  // aliasOS theme's green is 4.21:1 on the selected fill, Osaka Jade's
  // dim 4.32:1 on the hover fill).
  readonly property var _hoverFlat: Model.over(Style.hoverStateColor(theme.foreground, theme.accent, theme.urgent), Style.hoverFillAlpha, theme.background)
  readonly property var _selectedFlat: Model.over(Style.selectedStateColor(theme.foreground, theme.accent, theme.urgent), Style.selectedFillAlpha, theme.background)
  function ink(c, line) {
    if (line.selected) return Model.readable([c, theme.text], _hoverFlat, 4.5)
    if (line.running) return Model.readable([c, theme.text], _selectedFlat, 4.5)
    return c
  }

  function statusColor(s) {
    if (!s) return theme.dim
    if (s.kind === "running") return theme.success
    if (s.kind === "paid") return theme.accentText
    if (s.kind === "invoiced") return theme.text
    return theme.dim
  }

  // ---------- the editor (fills the panel) ----------

  Column {
    id: editor
    width: parent.width
    visible: root.editingTimer
    spacing: Style.spacing.xxl

    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Escape) { root.cancelEditTimer(); event.accepted = true }
      else if (event.key === Qt.Key_Tab) { root.editorTab(1); event.accepted = true }
      else if (event.key === Qt.Key_Backtab) { root.editorTab(-1); event.accepted = true }
    }

    Item {
      width: parent.width
      height: root.theme.target

      NotchButton {
        id: editBack
        theme: root.theme
        variant: "plain"
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        iconText: "󰅁"
        accessibleName: "Back to timers"
        tooltipText: "Back to timers (esc)"
        onClicked: root.cancelEditTimer()
      }

      Text {
        anchors.left: editBack.right
        anchors.leftMargin: Style.spacing.lg
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: "Edit entry"
        color: root.theme.text
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontStat
        font.bold: true
        Accessible.role: Accessible.Heading
        Accessible.name: text + ", " + root.editDateLabel
      }

      Text {
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.editDateLabel
        color: root.theme.dim
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontCaption
        Accessible.ignored: true
      }
    }

    NotchField {
      id: editTaskField
      theme: root.theme
      width: parent.width
      label: "Task"
      errorText: root.editTaskError
      onAccepted: root.submitEdit()
    }

    Row {
      width: parent.width
      spacing: Style.spacing.xxl

      Column {
        width: (parent.width - parent.spacing) / 2
        spacing: Style.spacing.sm

        Text {
          textFormat: Text.PlainText
          text: "CLIENT"
          color: root.theme.dim
          font.family: root.theme.fontFamily
          font.pixelSize: root.theme.fontCaption
          font.bold: true
          font.letterSpacing: root.theme.capsSpacing
          Accessible.ignored: true
        }

        NameField {
          id: editClientField
          width: parent.width
          placeholderText: root.editingUncategorized ? "Client (now Uncategorized)" : "Client"
          options: root.shell.allClients
          foreground: root.theme.foreground
          fontFamily: root.theme.fontFamily
          onTextEdited: function(t) { root.editClientText = t; root.onEditClientChanged() }
          onOptionSelected: function(opt) { root.editClientText = opt.name; root.onEditClientChanged() }
          onAdvanceRequested: editProjectField.focusField()
        }
      }

      Column {
        width: (parent.width - parent.spacing) / 2
        spacing: Style.spacing.sm

        Text {
          textFormat: Text.PlainText
          text: "PROJECT"
          color: root.theme.dim
          font.family: root.theme.fontFamily
          font.pixelSize: root.theme.fontCaption
          font.bold: true
          font.letterSpacing: root.theme.capsSpacing
          Accessible.ignored: true
        }

        NameField {
          id: editProjectField
          width: parent.width
          placeholderText: root.editingUncategorized ? "Project (now General)" : "Project"
          options: root.editProjectOptions
          foreground: root.theme.foreground
          fontFamily: root.theme.fontFamily
          onTextEdited: function(t) { root.editProjectText = t }
          onOptionSelected: function(opt) {
            root.editProjectText = opt.name
            // Picking a project pins its client too.
            if (opt.clientName) { root.editClientText = opt.clientName; editClientField.text = opt.clientName }
          }
          onAdvanceRequested: editStartField.focusField()
        }
      }
    }

    Row {
      width: parent.width
      spacing: Style.spacing.xxl
      visible: root.shell.features.editTask

      NotchField {
        id: editStartField
        theme: root.theme
        width: editEndField.visible ? (parent.width - parent.spacing) / 2 : parent.width
        label: "Start"
        errorText: root.editStartError
        onAccepted: root.submitEdit()
      }

      // A running entry has no end: stopping it is what ends it.
      NotchField {
        id: editEndField
        visible: !root.editRunning
        theme: root.theme
        width: (parent.width - parent.spacing) / 2
        label: "End"
        errorText: root.editEndError
        onAccepted: root.submitEdit()
      }
    }

    NotchField {
      id: editNotesField
      theme: root.theme
      width: parent.width
      label: "Notes"
      onAccepted: root.submitEdit()
    }

    Row {
      width: parent.width
      spacing: Style.spacing.xxl
      visible: root.shell.features.billing

      NotchSwitch {
        id: invoicedSwitch
        theme: root.theme
        width: (parent.width - parent.spacing) / 2
        text: "Invoiced"
        enabled: !root.editRunning
        checked: root.editInvoiced
        onClicked: {
          root.editInvoiced = !root.editInvoiced
          // Not invoiced isn't paid either.
          if (!root.editInvoiced) root.editPaid = false
        }
      }

      NotchSwitch {
        id: paidSwitch
        theme: root.theme
        width: (parent.width - parent.spacing) / 2
        text: "Paid"
        enabled: !root.editRunning
        checked: root.editPaid
        onClicked: {
          root.editPaid = !root.editPaid
          // notch pays only an invoiced entry.
          if (root.editPaid) root.editInvoiced = true
        }
      }
    }

    // Why billing is off, what a half-blank placement does, or a form error.
    Text {
      visible: text !== ""
      width: parent.width
      textFormat: Text.PlainText
      text: root.editFormError !== "" ? root.editFormError
        : [root.editRunning && root.shell.features.billing ? "Stop the timer before invoicing it." : "", root.editPlacementHint]
            .filter(function(h) { return h !== "" }).join("\n")
      color: root.editFormError !== "" ? root.theme.errorText : root.theme.dim
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontSmall
      wrapMode: Text.Wrap
      Accessible.role: root.editFormError !== "" ? Accessible.AlertMessage : Accessible.StaticText
      Accessible.name: text
    }

    Row {
      width: parent.width
      spacing: Style.spacing.lg

      NotchButton {
        id: editSave
        theme: root.theme
        width: parent.width - editCancel.width - (editDelete.visible ? editDelete.width + parent.spacing : 0) - parent.spacing
        variant: "primary"
        bold: true
        text: root.editSaving ? "Save…" : "Save"
        busy: root.editSaving
        onClicked: root.submitEdit()
      }

      // Whole pixels: a fractional width lost the right edge's border to
      // the body's clip.
      NotchButton {
        id: editCancel
        theme: root.theme
        width: Math.ceil(implicitWidth)
        text: "Cancel"
        onClicked: root.cancelEditTimer()
      }

      NotchButton {
        id: editDelete
        theme: root.theme
        width: Math.ceil(implicitWidth)
        visible: root.shell.features.delete
        variant: "danger"
        text: "Delete"
        onClicked: root.deleteFromEditor()
      }
    }
  }
}
