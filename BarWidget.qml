import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui
import "Model.js" as Model

// Bar-widget entry point for the notch plugin (see manifest.json): the bar
// chip and the panel's shell. The shell is the frame every tab sits in: the
// hero (stop/resume, the running task, elapsed time and cost), the stats
// strip (today, this week, unbilled), the tab row, the footer (Open notch
// and the keys sheet), the one confirm, and the data every tab shares.
// Each tab's body is its own file: TimersTab.qml, ClientsTab.qml and
// ReportsTab.qml, with shared controls in Notch*.qml and NameField.qml.
// The shell loads a plugin's entry point from a file:// URL, so sibling
// .qml files here resolve as types. README's "Panel layout" describes the
// contract between the shell and a tab body.
//
// notch itself has no daemon: every action here is a one-shot CLI call
// (status, summary, version, projects and clients with -json to read;
// start, stop, edit and delete to write) that opens the sqlite db, does one
// thing, and exits -- see notch's README "Scripting" section. "notch watch"
// runs alongside to report changes made elsewhere. The hero clock ticks
// locally between polls (from the "startTime" the status JSON reports),
// rather than re-spawning notch every second.
Panel {
  id: root
  moduleName: "io.github.aliasproject.notch"
  ipcTarget: "io.github.aliasproject.notch"

  // ---------- shared with tab bodies (the shell API) ----------

  // Colours and sizes for every control below the shell.
  readonly property NotchTheme theme: NotchTheme {
    foreground: root.bar ? root.bar.foreground : Commons.Color.foreground
    fontFamily: root.bar ? root.bar.fontFamily : Style.font.family
  }

  property string statusText: ""
  property string statusTooltip: "No timer running"
  property string statusClass: "idle"
  property string statusTask: ""
  property string statusNotes: ""
  property string statusStartTime: ""
  property int statusProjectId: 0
  // The running entry's id, so editing or discarding "the running timer"
  // acts on the entry the form or dialog was opened for, not whatever is
  // running by the time it's confirmed.
  property int statusEntryId: 0
  property string statusProjectName: ""
  property string statusClientName: ""
  property real nowMs: Date.now()

  // false once "notch status" has exited non-zero (missing binary, broken
  // DB) -- the hero says so instead of looking like a plain idle state.
  property bool notchAvailable: true

  // "notch version -json", parsed (Model.parseVersion); null until known
  // or on a notch older than v0.9.0. features says which commands this
  // notch has, and everything that needs a newer one hides itself.
  property var version: null
  readonly property var features: Model.features(version)

  // Every client and project (the catalog), for the edit form's pickers,
  // the hero's cost and the Clients tab. refreshCatalog() reloads both.
  property var allProjects: []
  property var allClients: []

  // "notch summary -json": finished-entry totals only; the running entry's
  // share is added live below. summaryAvailable stays false on a notch that
  // predates the command, and the stats strip stays hidden instead of
  // claiming 0:00:00.
  property bool summaryAvailable: false
  property bool summaryHasMoney: false
  property int summaryTodaySeconds: 0
  property int summaryWeekSeconds: 0
  property real summaryUnbilled: 0

  // Last failed start/stop/edit's stderr, shown under the stats until the
  // next action or errorClearTimer.
  property string lastError: ""
  // A write is still running; runAction() refuses a second one.
  readonly property bool actionBusy: actionProc.running

  readonly property bool running: statusClass === "running"
  readonly property real startTimeMs: statusStartTime !== "" ? Date.parse(statusStartTime) : 0
  readonly property int elapsedSeconds: running && startTimeMs > 0
    ? Math.max(0, Math.floor((nowMs - startTimeMs) / 1000))
    : 0

  // The running client's hourly rate and what this timer has earned so far
  // (notch v0.11.0's clients -json carries rates). 0 with no rate.
  readonly property real runningRate: running && features.money ? Model.clientRate(allClients, statusClientName) : 0
  readonly property real runningCost: Model.earnedFor(elapsedSeconds, runningRate)

  // Today / this week, ticking live: summary's finished totals plus the
  // running entry's share since each period began (clipped the same way
  // notch's status.Summarize clips finished entries).
  function _runningSecondsSince(periodStartMs) {
    if (!running || startTimeMs <= 0) return 0
    return Math.max(0, Math.floor((nowMs - Math.max(startTimeMs, periodStartMs)) / 1000))
  }
  readonly property int todaySeconds: holdTotals ? heldTodaySeconds
    : summaryTodaySeconds + _runningSecondsSince(Model.startOfDayMs(nowMs))
  readonly property int weekSeconds: holdTotals ? heldWeekSeconds
    : summaryWeekSeconds + _runningSecondsSince(Model.startOfWeekMs(nowMs))
  // Finished entries not yet invoiced, as summary, the CLI and the TUI
  // count it: the running timer joins it once it stops.
  readonly property real unbilled: summaryUnbilled

  // When the running entry stops (or another replaces it), status lands
  // before the summary that counts it as finished. Today and this week
  // hold their last values until that summary lands, instead of dipping
  // by the stopped entry's time for one poll.
  property bool holdTotals: false
  property int heldTodaySeconds: 0
  property int heldWeekSeconds: 0
  // Summary requests made, and the request the running summary answers. A
  // request made while one is running runs again when it exits, so the
  // totals reflect the latest write, and only the latest clears the hold.
  property int summaryRequested: 0
  property int summaryStarted: 0

  // Status has just been re-read (status* above are fresh).
  signal statusLanded()
  // A write (here or elsewhere) or the slow poll has landed: tabs re-read
  // what they show.
  signal refreshed()
  // A write failed (lastError has notch's message).
  signal actionFailed()

  // ---------- tabs ----------

  // Index into Model.tabs.
  property int currentTab: 0
  readonly property var tabItems: [timersTab, clientsTab, reportsTab]
  readonly property var activeTab: tabItems[currentTab]
  // The active tab's editor fills the panel (its takesPanel): the tab row
  // and the footer hide until it closes.
  readonly property bool panelTaken: activeTab ? activeTab.takesPanel === true : false

  // A tab is offered only when its body is ready and this notch can feed
  // it; otherwise it shows disabled.
  function tabAvailable(i) {
    var tab = tabItems[i]
    if (!tab || !tab.ready) return false
    if (Model.tabs[i].id === "clients") return features.catalog
    if (Model.tabs[i].id === "reports") return features.report
    return true
  }

  function selectTab(i) {
    if (i < 0 || i >= tabItems.length || !tabAvailable(i)) return
    currentTab = i
    restoreFocus()
  }

  // ---------- overlays ----------

  // The one confirm, for whichever tab asked: {message, confirmText, cmd}
  // or null, cmd being the notch argv to run once confirmed.
  property var pendingConfirm: null
  readonly property bool confirmOpen: pendingConfirm !== null
  // The ? keys sheet.
  property bool helpOpen: false
  // Pointer over the hero: Delete there discards the running entry.
  property bool heroHovered: false

  // ---------- actions (the shell API) ----------

  function refreshStatus() {
    if (!statusProc.running) statusProc.running = true
  }

  function refreshCatalog() {
    if (!projectsProc.running) projectsProc.running = true
    if (!clientsProc.running) clientsProc.running = true
  }

  function refreshSummary() {
    if (!features.summary && version !== null) return
    summaryRequested++
    _startSummary()
  }

  // One run at a time: a request made during a run starts the next once
  // that run has both exited and delivered its output.
  property bool summaryStreamPending: false
  function _startSummary() {
    if (summaryProc.running || summaryStreamPending) return
    if (summaryStarted === summaryRequested) return
    summaryStarted = summaryRequested
    summaryStreamPending = true
    summaryProc.running = true
  }

  // A run ended: let go of the held totals if it answered the latest
  // request, else run the latest.
  function _summaryDone() {
    if (summaryProc.running || summaryStreamPending) return
    if (summaryStarted === summaryRequested) holdTotals = false
    else _startSummary()
  }

  function refreshVersion() {
    if (!versionProc.running) versionProc.running = true
  }

  // Every write goes through here so a failure is reported the same way
  // whichever tab asked, and so status and every tab refresh after it.
  function runAction(cmd) {
    // One at a time. Say so rather than drop it silently: a confirmed
    // delete has already closed its dialog by the time it gets here.
    if (actionProc.running) {
      lastError = "Still finishing the last change. Try again in a moment."
      errorClearTimer.restart()
      return
    }
    lastError = ""
    actionProc.command = cmd
    actionProc.running = true
  }

  // A row that already has a project id.
  function startTask(projectId, task, notes) {
    var cmd = ["notch", "start", "--project", String(projectId), "--task", task || ""]
    if (notes) cmd.push("--notes", notes)
    runAction(cmd)
  }

  // By name: no client or project puts it on notch's Uncategorized/General
  // catch-all (db.EnsureUncategorizedProject).
  function startTaskByName(clientName, projectName, task, notes) {
    var cmd = ["notch", "start", "--task", task || ""]
    if (clientName) cmd.push("--client-name", clientName)
    if (projectName) cmd.push("--project-name", projectName)
    if (notes) cmd.push("--notes", notes)
    runAction(cmd)
  }

  function stopTimer() {
    runAction(["notch", "stop"])
  }

  // What the Timers tab would restart while idle (its most recent task).
  readonly property var resumeTask: timersTab.resumeTask

  // The hero button, Space with no row selected, and middle-click on the
  // bar: stop what's running, or pick the last task back up.
  function heroAction() {
    if (running) stopTimer()
    else if (resumeTask) startTask(resumeTask.projectId, resumeTask.task)
  }

  // Keep it is pre-selected: these delete tracked time, so a reflexive
  // Enter shouldn't be what does it. title is optional ("Delete this
  // entry?").
  function requestConfirm(message, confirmText, cmd, title) {
    helpOpen = false
    confirmDialog.selectedIndex = 0
    pendingConfirm = { title: title || "", message: message, confirmText: confirmText, cmd: cmd }
    Qt.callLater(function() { overlayKeys.forceActiveFocus() })
  }

  function closeConfirm() {
    pendingConfirm = null
    restoreFocus()
  }

  function acceptConfirm() {
    var cmd = pendingConfirm ? pendingConfirm.cmd : null
    closeConfirm()
    if (cmd) runAction(cmd)
  }

  // Tab and Shift+Tab, in visual order: the hero's button and edit area,
  // the tabs, the active tab's body (its focusFirst/focusLast/focusNext),
  // Open notch, then ?. Past either end Tab moves to the bar's next panel,
  // the hotkey it was before (Model.nextFocusStop).
  readonly property int _bodyStop: 2 + Model.tabs.length
  function _focusStops() {
    var stops = [heroButton, heroLabelsArea]
    for (var i = 0; i < Model.tabs.length; i++) stops.push(tabRepeater.itemAt(i))
    stops.push(activeTab, openButton, helpButton)
    return stops
  }

  // The stop holding focus, or -1: the focused item or the nearest
  // ancestor of it that's a stop (the body holds its own controls).
  function _currentStop(stops) {
    var f = frame.Window.activeFocusItem
    while (f) {
      var i = stops.indexOf(f)
      if (i >= 0) return i
      f = f.parent
    }
    return -1
  }

  function focusStep(direction) {
    var stops = _focusStops()
    var current = _currentStop(stops)
    if (current === _bodyStop && activeTab.focusNext(direction)) return
    var available = stops.map(function(item, i) {
      if (!item) return false
      if (i === root._bodyStop) return item.ready === true
      return item.visible && item.enabled
    })
    for (;;) {
      var next = Model.nextFocusStop(available, current, direction)
      if (next < 0) {
        restoreFocus()
        switchPanel(direction)
        return
      }
      if (next !== _bodyStop) {
        stops[next].forceActiveFocus()
        return
      }
      if (direction > 0 ? activeTab.focusFirst() : activeTab.focusLast()) return
      // Nothing in the body takes focus: skip it.
      available[next] = false
      current = next
    }
  }

  function toggleHelp() {
    helpOpen = !helpOpen
    if (helpOpen) Qt.callLater(function() { overlayKeys.forceActiveFocus() })
    else restoreFocus()
  }

  // Back to the panel's key holder after an editor or overlay closes, so
  // the panel's keys work again.
  // Focus back after a confirm or a field closes. While a tab's editor
  // fills the panel (takesPanel) it holds the keys and the key catcher is
  // blocked, so focus goes back into the editor (its focusEditor) instead:
  // on the catcher, Esc and Tab would do nothing.
  function restoreFocus() {
    Qt.callLater(function() {
      if (!root.opened) return
      var tab = root.activeTab
      if (tab && tab.takesPanel === true && typeof tab.focusEditor === "function" && tab.focusEditor()) return
      panelKeys.forceActiveFocus()
    })
  }

  // Scroll the tab body so item (a row inside it) is in view.
  function ensureVisible(item) {
    if (!item || !bodyFlick) return
    var p = item.mapToItem(bodyFlick.contentItem, 0, 0)
    if (p.y < bodyFlick.contentY) bodyFlick.contentY = Math.max(0, p.y)
    else if (p.y + item.height > bodyFlick.contentY + bodyFlick.height)
      bodyFlick.contentY = Math.min(Math.max(0, bodyFlick.contentHeight - bodyFlick.height), p.y + item.height - bodyFlick.height)
  }

  // Delete with nothing selected in the tab and the pointer over the hero:
  // discard the running entry.
  function discardRunning() {
    if (!running || !features.delete) return
    requestConfirm("Discard “" + (statusTask !== "" ? statusTask : statusProjectName) + "”? "
      + Model.formatSeconds(elapsedSeconds) + " of tracked time will be deleted.", "Discard",
      statusEntryId > 0 ? ["notch", "delete", "--id", String(statusEntryId)] : ["notch", "delete"])
  }

  function deleteAtCursor() {
    if (activeTab.keyDelete()) return
    if (heroHovered) discardRunning()
  }

  // Edit the running entry: the Timers tab's form.
  function editRunning() {
    if (!running) return
    selectTab(0)
    if (timersTab.editingTimer) timersTab.cancelEditTimer()
    else timersTab.openEditTimer()
  }

  // Floating terminal running the full TUI. xdg-terminal-exec is the
  // portable primitive here (not aliasOS's own aliasos-launch-tui wrapper)
  // so this works unmodified on stock Omarchy too.
  function openTui() {
    launchProc.command = ["xdg-terminal-exec", "--app-id=org.aliasproject.notch", "-e", "notch"]
    launchProc.running = true
  }

  onOpenedChanged: if (opened) {
    theme.reloadTheme()
    // Every open: an upgrade or downgrade of notch since the last one
    // updates the feature flags without a shell restart.
    refreshVersion()
    if (!tabAvailable(currentTab)) currentTab = 0
    for (var i = 0; i < tabItems.length; i++) tabItems[i].panelOpened()
    refreshCatalog()
    refreshSummary()
  } else {
    pendingConfirm = null
    helpOpen = false
    for (var j = 0; j < tabItems.length; j++) tabItems[j].panelClosed()
  }

  // A newer notch can turn on what an older one hid.
  onFeaturesChanged: {
    refreshSummary()
    if (features.money) refreshCatalog()
  }

  // ---------- reads ----------

  Process {
    id: versionProc
    running: true
    command: ["notch", "version", "-json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.version = Model.parseVersion(text)
    }
  }

  // Set right before an action-, watch- or poll-triggered refreshStatus();
  // consumed once that status refresh actually lands, which is what then
  // fires refreshed(). Status first, then the rest: the Timers list reads
  // running and its tasks together, and a tasks reply landing before the
  // status it goes with would show a stale pair.
  property bool refreshPending: false

  Process {
    id: statusProc
    command: ["notch", "status", "-json"]
    onExited: function(exitCode) { root.notchAvailable = exitCode === 0 }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseStatus(text)
        // The running entry stopped or changed: freeze today and this week
        // until the summary that counts it lands (summaryProc clears it).
        if (root.running && root.summaryAvailable
            && (parsed.class !== "running" || parsed.entryId !== root.statusEntryId)) {
          root.heldTodaySeconds = root.todaySeconds
          root.heldWeekSeconds = root.weekSeconds
          root.holdTotals = true
          if (!root.refreshPending) root.refreshSummary()
        }
        root.statusText = parsed.text
        root.statusTooltip = parsed.tooltip
        root.statusClass = parsed.class
        root.statusTask = parsed.task
        root.statusNotes = parsed.notes
        root.statusStartTime = parsed.startTime
        root.statusProjectId = parsed.projectId
        root.statusEntryId = parsed.entryId
        root.statusProjectName = parsed.projectName
        root.statusClientName = parsed.clientName
        root.nowMs = Date.now()
        root.statusLanded()
        if (root.refreshPending) {
          root.refreshPending = false
          root.refreshSummary()
          root.refreshed()
        }
      }
    }
  }

  Process {
    id: projectsProc
    command: ["notch", "projects", "-json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.allProjects = Model.parseProjects(text)
    }
  }

  Process {
    id: clientsProc
    command: ["notch", "clients", "-json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.allClients = Model.parseClients(text)
    }
  }

  Process {
    id: summaryProc
    command: ["notch", "summary", "-json"]
    onExited: {
      Qt.callLater(root._summaryDone)
      summaryStreamGuard.restart()
    }
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = Model.parseSummary(text)
        root.summaryAvailable = parsed !== null
        if (parsed) {
          root.summaryTodaySeconds = parsed.todaySeconds
          root.summaryWeekSeconds = parsed.weekSeconds
          root.summaryHasMoney = parsed.hasMoney
          root.summaryUnbilled = parsed.unbilled
        }
        root.summaryStreamPending = false
        // A reply to an older request may predate the stop: the totals
        // stay held until the latest one lands.
        root._summaryDone()
      }
    }
  }

  // A run that never delivers output (notch failed to start) mustn't stop
  // later summaries: give up on its stream shortly after it exits.
  Timer {
    id: summaryStreamGuard
    interval: 500
    onTriggered: if (root.summaryStreamPending && !summaryProc.running) {
      root.summaryStreamPending = false
      root._summaryDone()
    }
  }

  // ---------- writes ----------

  // Fire-and-forget: re-poll status once the process exits, whether it
  // succeeded or not (a failed write should still show the real current
  // state), and refresh every tab after that (refreshPending). A non-zero
  // exit surfaces notch's own stderr as lastError, read via Qt.callLater
  // so the stderr collector has flushed.
  Process {
    id: actionProc
    stderr: StdioCollector { id: actionStderr }
    onExited: function(exitCode) {
      if (exitCode !== 0) {
        root.actionFailed()
        Qt.callLater(function() {
          var msg = (actionStderr.text || "").trim().split("\n")[0]
          root.lastError = msg !== "" ? msg : ("notch exited with code " + exitCode)
          errorClearTimer.restart()
        })
      }
      root.refreshPending = true
      root.refreshStatus()
    }
  }

  Timer {
    id: errorClearTimer
    interval: 8000
    onTriggered: root.lastError = ""
  }

  Process {
    id: launchProc
  }

  // Fast path for picking up a change made elsewhere (the TUI, another
  // notch invocation). "notch watch" holds its own connection and checks
  // PRAGMA data_version, printing a line only on a real external write and
  // staying silent on reads, this plugin's own included -- a filesystem
  // watch on the WAL self-triggered. setpriv --pdeathsig TERM so the child
  // dies with the shell; onExited restarts it.
  Process {
    id: dbWatchProc
    running: true
    command: ["setpriv", "--pdeathsig", "TERM", "notch", "watch"]
    onExited: dbWatchRestartTimer.restart()
    stdout: SplitParser {
      onRead: function(line) { dbChangeDebounce.restart() }
    }
  }

  Timer {
    id: dbWatchRestartTimer
    interval: 1000
    repeat: false
    onTriggered: {
      if (!dbWatchProc.running) dbWatchProc.running = true
    }
  }

  // Coalesces a burst of "changed" lines into one refresh, same duration
  // as notch's own internal/db.Watch debounce.
  Timer {
    id: dbChangeDebounce
    interval: 75
    onTriggered: {
      root.refreshPending = true
      root.refreshStatus()
    }
  }

  // Fallback only, in case the watch failed to start or missed an event.
  Timer {
    interval: 15000
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: {
      root.refreshPending = true
      root.refreshStatus()
    }
  }

  // Live per-second tick for the bar, the hero clock, the stats and the
  // running row -- only while a timer is running.
  Timer {
    interval: 1000
    running: root.running
    repeat: true
    onTriggered: root.nowMs = Date.now()
  }

  // ---------- the bar chip ----------

  // Shown in the bar: whether to add the running task's name after the
  // time. shell.json's plugin entry: { "id": "io.github.aliasproject.notch",
  // "showTask": true }.
  readonly property bool chipShowsTask: setting("showTask", false) === true
  readonly property string chipTaskText: statusTask !== "" ? statusTask : statusProjectName
  // The running dot: the theme's green where it reaches 3:1 on the bar
  // (a non-text mark), else the accent, else the bar's text colour.
  readonly property color chipDot: Model.readable(
    [theme.themeGreen, Commons.Color.accent, button.foreground], Commons.Color.bar.background, 3)

  // root is a plain Item (Panel.qml's base) with no implicit size of its
  // own: bind it to the button, or the bar gives it zero size.
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // Idle: a dim timer glyph. Running: a dot and the time, so it reads as
  // "recording", not as a stop button, plus the task when showTask is set.
  // The dot never carries the state alone: the time is there with it.
  // Click opens the panel; middle-click stops, or resumes the last task.
  //
  // The dot or glyph sits in a fixed box at the same position in both
  // states, so starting or stopping only adds or removes text to its right
  // and nothing in the widget visibly moves.
  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    clip: true
    // Same left inset idle's centered icon sits at (iconSlot is wider than
    // iconCanvas), reused when running so iconBox doesn't move.
    readonly property real iconInset: (Style.bar.iconSlot - Style.bar.iconCanvas) / 2
    readonly property real textGap: Style.space(6)
    fixedWidth: root.running
      ? (iconInset + Style.bar.iconCanvas + textGap + timeText.implicitWidth
        + (chipTaskLabel.visible ? textGap + chipTaskLabel.width : 0) + iconInset)
      : Style.bar.iconSlot
    labelVisible: false
    hasVisualContent: true
    tooltipText: root.statusTooltip
      + (root.summaryAvailable ? "\nToday " + Model.formatSeconds(root.todaySeconds) : "")
      + "\nClick for the panel · middle-click to " + (root.running ? "stop" : "resume")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.MiddleButton) root.heroAction()
      else root.toggle()
    }

    Accessible.role: Accessible.Button
    // Stable while running: the elapsed time would change the name every
    // second, and a screen reader re-reads a changed name.
    Accessible.name: root.running ? "Notch, tracking " + root.chipTaskText : "Notch, not tracking"
    Accessible.description: "Opens the notch panel"
    Accessible.onPressAction: root.toggle()

    Item {
      id: iconBox
      width: Style.bar.iconCanvas
      height: Style.bar.iconCanvas
      anchors.left: parent.left
      anchors.leftMargin: button.iconInset
      anchors.verticalCenter: parent.verticalCenter

      OpticalGlyph {
        id: idleGlyph
        anchors.fill: parent
        visible: !root.running
        text: "󱎫"
        fontFamily: button.fontFamily
        fontSize: Style.bar.iconFont
        color: Qt.darker(button.foreground, 1.4)
        // Fitted and centred on its ink like the bar's own icons, on a
        // shell that fits them (aliasOS 1.11.0+, Omarchy with #15065:
        // OpticalGlyph.paintedSize and Style.bar.iconSize). Assigned only
        // when both exist: a plain `paintedSize:` binding is a load error
        // on an older shell and takes the whole widget down, where this
        // keeps the glyph at its font size as before.
        Component.onCompleted: {
          if ("paintedSize" in idleGlyph && "iconSize" in Style.bar)
            idleGlyph.paintedSize = Qt.binding(function() { return Style.bar.iconSize })
        }
      }

      Rectangle {
        visible: root.running
        anchors.centerIn: parent
        width: Style.space(7)
        height: width
        radius: width / 2
        color: root.chipDot
      }
    }

    // Sized like WidgetButton's own label (the clock's digits), not at the
    // icon font size, which reads larger than the clock a few widgets over.
    Text {
      id: timeText
      visible: root.running
      textFormat: Text.PlainText
      text: Model.formatSeconds(root.elapsedSeconds)
      color: button.foreground
      font.family: button.fontFamily
      font.pixelSize: button.fontSize
      font.bold: true
      renderType: Text.NativeRendering
      anchors.left: iconBox.right
      anchors.leftMargin: button.textGap
      anchors.verticalCenter: parent.verticalCenter
    }

    Text {
      id: chipTaskLabel
      visible: root.running && root.chipShowsTask && root.chipTaskText !== ""
      textFormat: Text.PlainText
      text: root.chipTaskText
      width: Math.min(implicitWidth, Style.space(140))
      elide: Text.ElideRight
      color: Qt.darker(button.foreground, 1.4)
      font.family: button.fontFamily
      font.pixelSize: button.fontSize
      renderType: Text.NativeRendering
      anchors.left: timeText.right
      anchors.leftMargin: button.textGap
      anchors.verticalCenter: parent.verticalCenter
    }
  }

  // Popout anchor point, deliberately not `button` itself: KeyboardPanel
  // centers the popout under anchorItem's midpoint, and button's width
  // changes between idle and running. Its left edge never moves, so this
  // iconSlot-wide box pinned there keeps the popout still.
  Item {
    id: panelAnchor
    anchors.left: button.left
    anchors.verticalCenter: button.verticalCenter
    width: Style.bar.iconSlot
    height: button.height
    visible: false
  }

  // ---------- the panel ----------

  KeyboardPanel {
    id: panel
    anchorItem: panelAnchor
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: panelKeys
    // tokens.json size.panel-width: 440 outside, border included.
    contentWidth: panel.fittedContentWidth(root.theme.panelWidth)
    // The keys sheet can be taller than a short tab: the panel grows for it.
    contentHeight: panel.fittedContentHeight(Math.max(frame.naturalHeight, root.helpOpen ? helpColumn.implicitHeight : 0))

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      // An inline editor or an overlay holds the keys while it's open (see
      // PanelKeyCatcher: "a panel with an inline editor must set blocked").
      blocked: root.activeTab.blocksKeys || root.confirmOpen || root.helpOpen
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.focusStep(direction) }
      // The arrows drive the tab's list: focus goes back to the panel, so
      // Enter acts on the row rather than on a button Tab left focused.
      onMoveRequested: function(dx, dy) {
        if (!panelKeys.activeFocus) panelKeys.forceActiveFocus()
        root.activeTab.keyMove(dx, dy)
      }
      // Enter/Space on a selected row acts on the row; with nothing
      // selected, on the hero (stop, or resume the last task), so "open the
      // panel, Space" is a one-key stop/resume.
      onActivateRequested: {
        if (!root.activeTab.keyActivate()) root.heroAction()
      }
      onDeleteRequested: root.deleteAtCursor()
      onTextKey: function(t) {
        var tabIndex = Model.tabIndexForKey(t)
        if (tabIndex >= 0) { root.selectTab(tabIndex); return }
        if (t === "?") { root.toggleHelp(); return }
        if (root.activeTab.keyText(t)) return
        if (t === "s" || t === "S") { if (root.running) root.stopTimer() }
        else if (t === "o" || t === "O") { root.openTui(); root.close() }
      }

      // Holds the panel's keyboard focus (KeyboardPanel.focusTarget) so it
      // sees keys before keyCatcher: Delete and Backspace (what the delete
      // key sends on Mac-style keyboards) carry no text, so textKey never
      // sees them.
      Item {
        id: panelKeys
        focus: true
        Keys.onPressed: function(event) {
          if ((event.key === Qt.Key_Delete || event.key === Qt.Key_Backspace) && !keyCatcher.blocked) {
            root.deleteAtCursor()
            event.accepted = true
          }
        }
      }

      Item {
        id: frame
        anchors.fill: parent

        readonly property int gap: Style.spacing.panelGap
        readonly property real naturalHeight: header.implicitHeight + gap + tabStack.height
          + (footer.visible ? gap + footer.height : 0)

        // ---------- header: hero, stats, error, tabs ----------
        Column {
          id: header
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          spacing: frame.gap

          // Hero: the stop/resume button, the state and task, the clock.
          Item {
            id: hero
            width: parent.width
            implicitHeight: Math.max(heroButton.height, heroLabels.implicitHeight, heroClock.implicitHeight)

            HoverHandler {
              onHoveredChanged: root.heroHovered = hovered
            }

            // tokens.json size.panel-hero-button: 52. Stop while running;
            // idle, resume the last task; with no history, nothing to do.
            NotchButton {
              id: heroButton
              theme: root.theme
              width: root.theme.heroButton
              height: root.theme.heroButton
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              variant: root.running ? "primary" : "bordered"
              iconText: root.running ? "󰓛" : (root.resumeTask ? "󰐊" : "󱎫")
              iconSize: root.theme.fontHeroIcon
              enabled: root.running || root.resumeTask !== null
              accessibleName: root.running ? "Stop timer"
                : root.resumeTask ? "Resume " + (root.resumeTask.task !== "" ? root.resumeTask.task : root.resumeTask.projectName)
                : "Nothing to resume"
              tooltipText: root.running ? "Stop timer (s)" : (root.resumeTask ? "Resume last task (space)" : "")
              onClicked: root.heroAction()
            }

            // The state line, the task and client › project. While running
            // it's a button that opens the edit form for the running entry;
            // idle, it's text (disabled, so Tab skips it, but not dimmed).
            NotchButton {
              id: heroLabelsArea
              theme: root.theme
              anchors.left: heroButton.right
              anchors.leftMargin: Style.spacing.xxxl
              anchors.right: heroClock.left
              anchors.rightMargin: Style.spacing.xl
              anchors.verticalCenter: parent.verticalCenter
              minHeight: Math.max(root.theme.target, heroLabels.implicitHeight)
              variant: "plain"
              enabled: root.running
              dimWhenDisabled: false

              readonly property string stateText: !root.notchAvailable ? "NOTCH UNAVAILABLE"
                : root.running ? "● TRACKING" : "NOT TRACKING"
              readonly property string taskText: {
                if (!root.notchAvailable) return "notch isn't responding"
                if (root.running) return root.statusTask !== "" ? root.statusTask : root.statusProjectName
                if (root.resumeTask) return "Resume " + (root.resumeTask.task !== "" ? root.resumeTask.task : root.resumeTask.projectName)
                return "No timer running"
              }
              readonly property string metaText: {
                if (!root.notchAvailable) return "Check that notch is on your PATH"
                if (root.running) return root.statusClientName + " › " + root.statusProjectName
                if (root.resumeTask) return (root.resumeTask.clientName ? root.resumeTask.clientName + " › " : "") + root.resumeTask.projectName
                return ""
              }

              accessibleRole: root.running ? Accessible.Button : Accessible.StaticText
              accessibleName: root.running ? "Edit running timer: " + heroLabelsArea.taskText
                : heroLabelsArea.stateText + ", " + heroLabelsArea.taskText
              accessibleDescription: heroLabelsArea.metaText
              tooltipText: root.running ? "Click to edit (e) · Delete to discard" : ""
              onClicked: root.editRunning()

              Column {
                id: heroLabels
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: Style.spacing.xs

                Text {
                  textFormat: Text.PlainText
                  text: heroLabelsArea.stateText
                  color: root.running ? root.theme.success : root.theme.dim
                  font.family: root.theme.fontFamily
                  font.pixelSize: root.theme.fontCaption
                  font.bold: true
                  font.letterSpacing: root.theme.capsSpacing
                  Accessible.ignored: true
                }

                Text {
                  width: parent.width
                  textFormat: Text.PlainText
                  text: heroLabelsArea.taskText
                  color: root.theme.text
                  font.family: root.theme.fontFamily
                  font.pixelSize: root.theme.fontTitle
                  font.bold: true
                  elide: Text.ElideRight
                  Accessible.ignored: true
                }

                Text {
                  width: parent.width
                  visible: text !== ""
                  textFormat: Text.PlainText
                  text: heroLabelsArea.metaText
                  color: root.theme.dim
                  font.family: root.theme.fontFamily
                  font.pixelSize: root.theme.fontSmall
                  elide: Text.ElideRight
                  Accessible.ignored: true
                }
              }
            }

            // The clock, and what the running timer has earned so far.
            Column {
              id: heroClock
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.spacing.xxs

              Accessible.role: Accessible.StaticText
              // The ticking values go in the description, so the name
              // doesn't change every second.
              Accessible.name: "Elapsed time"
              Accessible.description: Model.formatSeconds(root.elapsedSeconds)
                + (costText.visible ? ", " + costText.text : "")

              Text {
                anchors.right: parent.right
                textFormat: Text.PlainText
                text: Model.formatSeconds(root.elapsedSeconds)
                color: root.running ? root.theme.text : root.theme.dim
                font.family: root.theme.fontFamily
                font.pixelSize: root.theme.fontDisplay
                font.bold: true
                Accessible.ignored: true
              }

              Text {
                id: costText
                anchors.right: parent.right
                visible: root.running && root.runningRate > 0
                textFormat: Text.PlainText
                text: Model.formatMoney(root.runningCost)
                color: root.theme.dim
                font.family: root.theme.fontFamily
                font.pixelSize: root.theme.fontSmall
                Accessible.ignored: true
              }
            }
          }

          // Stats: today, this week and unbilled. Always there once
          // summary is (not gated on running), so starting or stopping
          // never shifts what's below. Unbilled needs notch v0.11.0.
          Row {
            id: stats
            visible: root.summaryAvailable
            width: parent.width
            spacing: Style.spacing.xxs

            readonly property int tiles: root.summaryHasMoney && root.features.money ? 3 : 2

            // A count, not an array of {label, value}: an inline array bound
            // to the totals is a new model every second while a timer runs,
            // which would recreate every tile each tick.
            Repeater {
              model: stats.tiles
              Rectangle {
                id: tile
                required property int index
                readonly property string label: index === 0 ? "TODAY" : index === 1 ? "THIS WEEK" : "UNBILLED"
                readonly property string value: index === 0 ? Model.formatSeconds(root.todaySeconds)
                  : index === 1 ? Model.formatSeconds(root.weekSeconds)
                  : Model.formatMoney(root.unbilled)
                width: (stats.width - stats.spacing * (stats.tiles - 1)) / stats.tiles
                height: tileColumn.implicitHeight + Style.spacing.xl * 2
                radius: root.theme.radius
                color: root.theme.tile

                Accessible.role: Accessible.StaticText
                Accessible.name: index === 0 ? "Today" : index === 1 ? "This week" : "Unbilled"
                Accessible.description: value

                Column {
                  id: tileColumn
                  anchors.left: parent.left
                  anchors.right: parent.right
                  anchors.verticalCenter: parent.verticalCenter
                  anchors.leftMargin: Style.spacing.xxl
                  anchors.rightMargin: Style.spacing.xxl
                  spacing: Style.spacing.sm

                  Text {
                    textFormat: Text.PlainText
                    text: tile.label
                    color: root.theme.dim
                    font.family: root.theme.fontFamily
                    font.pixelSize: root.theme.fontCaption
                    font.bold: true
                    font.letterSpacing: root.theme.capsSpacing
                    Accessible.ignored: true
                  }

                  Text {
                    width: parent.width
                    textFormat: Text.PlainText
                    text: tile.value
                    color: tile.index === 2 ? root.theme.accentText : root.theme.text
                    font.family: root.theme.fontFamily
                    font.pixelSize: root.theme.fontStat
                    font.bold: true
                    elide: Text.ElideRight
                    Accessible.ignored: true
                  }
                }
              }
            }
          }

          // Last failed write's own message from notch (see actionProc).
          Text {
            visible: root.lastError !== ""
            width: parent.width
            textFormat: Text.PlainText
            text: root.lastError
            color: root.theme.errorText
            font.family: root.theme.fontFamily
            font.pixelSize: root.theme.fontSmall
            wrapMode: Text.Wrap
            maximumLineCount: 3
            elide: Text.ElideRight
            Accessible.role: Accessible.AlertMessage
            Accessible.name: text
          }

          // Tabs: 1 Timers, 2 Clients, 3 Reports. The active one is bold
          // with an accent underline; one that isn't ready, or that this
          // notch can't feed, is disabled.
          // Hidden while the tab's editor fills the panel (takesPanel).
          Item {
            id: tabBar
            visible: !root.panelTaken
            width: parent.width
            height: visible ? root.theme.target : 0

            Rectangle {
              anchors.left: parent.left
              anchors.right: parent.right
              anchors.bottom: parent.bottom
              height: 1
              color: root.theme.line
            }

            Row {
              anchors.fill: parent

              Repeater {
                id: tabRepeater
                model: Model.tabs.length
                NotchButton {
                  id: tabButton
                  required property int index
                  readonly property var def: Model.tabs[index]
                  readonly property bool current: root.currentTab === index
                  theme: root.theme
                  width: tabBar.width / Model.tabs.length
                  height: tabBar.height
                  variant: "plain"
                  enabled: root.tabAvailable(index)
                  prefix: def.key
                  text: def.label
                  foreground: current ? root.theme.text : root.theme.dim
                  bold: current
                  accessibleRole: Accessible.PageTab
                  accessibleDescription: "Key " + def.key
                  Accessible.selectable: true
                  Accessible.selected: current
                  onClicked: root.selectTab(tabButton.index)

                  Rectangle {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    height: 2
                    visible: tabButton.current
                    color: root.theme.accent
                  }
                }
              }
            }
          }
        }

        // ---------- body: the current tab, scrolling when the panel is
        // capped at the screen's height ----------
        Flickable {
          id: bodyFlick
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: header.bottom
          anchors.topMargin: frame.gap
          anchors.bottom: footer.top
          anchors.bottomMargin: footer.visible ? frame.gap : 0
          clip: true
          contentWidth: width
          contentHeight: tabStack.height
          interactive: contentHeight > height
          boundsBehavior: Flickable.StopAtBounds

          // All three are built once and kept, so a tab keeps its state
          // (and the Timers tab its data) while another is showing.
          Item {
            id: tabStack
            width: bodyFlick.width
            height: root.activeTab ? root.activeTab.implicitHeight : 0

            TimersTab {
              id: timersTab
              shell: root
              theme: root.theme
              width: parent.width
              active: root.currentTab === 0
              visible: active
            }

            ClientsTab {
              id: clientsTab
              shell: root
              theme: root.theme
              width: parent.width
              active: root.currentTab === 1
              visible: active
            }

            ReportsTab {
              id: reportsTab
              shell: root
              theme: root.theme
              width: parent.width
              active: root.currentTab === 2
              visible: active
            }
          }
        }

        // ---------- footer: Open notch and the keys sheet ----------
        // Hidden, like the tab row, while the tab's editor fills the panel.
        Item {
          id: footer
          visible: !root.panelTaken
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          height: visible ? Style.spacing.xxl + root.theme.target : 0

          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.top: parent.top
            height: 1
            color: root.theme.line
          }

          Row {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            spacing: Style.spacing.lg

            NotchButton {
              id: openButton
              theme: root.theme
              width: parent.width - helpButton.width - parent.spacing
              leftAlign: true
              iconText: "󰆍"
              iconSize: root.theme.fontBody + 4
              text: "Open notch"
              hint: "o"
              accessibleDescription: "Opens the full notch app in a terminal (o)"
              onClicked: { root.openTui(); root.close() }
            }

            NotchButton {
              id: helpButton
              theme: root.theme
              iconText: "󰌌"
              accessibleName: "Keyboard shortcuts"
              tooltipText: "Keyboard shortcuts (?)"
              checkable: true
              checked: root.helpOpen
              onClicked: root.toggleHelp()
            }
          }
        }
      }

      // Holds focus while the confirm or the keys sheet is open (keyCatcher
      // is blocked then) and hands keys to them.
      Item {
        id: overlayKeys
        Keys.onPressed: function(event) {
          if (root.confirmOpen) {
            if (confirmDialog.handleKey(event)) event.accepted = true
          } else if (root.helpOpen) {
            if (event.key === Qt.Key_Escape || event.text === "?" || event.text === "q") {
              root.toggleHelp()
              event.accepted = true
            }
          }
        }
      }

      // ---------- the keys sheet ----------
      Rectangle {
        anchors.fill: parent
        z: 9
        visible: root.helpOpen
        color: root.theme.background

        Accessible.role: Accessible.Dialog
        Accessible.name: "Keyboard shortcuts"

        // Swallow clicks so they don't reach the panel underneath.
        MouseArea { anchors.fill: parent }

        Column {
          id: helpColumn
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.top: parent.top
          spacing: Style.spacing.lg

          Item {
            width: parent.width
            height: root.theme.target

            Text {
              anchors.left: parent.left
              anchors.verticalCenter: parent.verticalCenter
              textFormat: Text.PlainText
              text: "KEYBOARD SHORTCUTS"
              color: root.theme.dim
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontCaption
              font.bold: true
              font.letterSpacing: root.theme.capsSpacing
              Accessible.role: Accessible.Heading
              Accessible.name: "Keyboard shortcuts"
            }

            NotchButton {
              theme: root.theme
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              iconText: "󰅖"
              accessibleName: "Close keyboard shortcuts"
              tooltipText: "Close (esc)"
              onClicked: root.toggleHelp()
            }
          }

          Repeater {
            model: [
              { key: "1 2 3", label: "Timers, Clients, Reports" },
              { key: "space", label: "Stop, or resume the last task" },
              { key: "s", label: "Stop" },
              { key: "o", label: "Open notch" },
              { key: "?", label: "Show or hide this sheet" },
              { key: "tab", label: "Next control; past the last, the next panel" },
              { key: "esc", label: "Close" }
            ].concat(root.activeTab ? root.activeTab.shortcuts : [])

            Row {
              required property var modelData
              width: parent.width
              spacing: Style.spacing.xxl

              Accessible.role: Accessible.StaticText
              Accessible.name: modelData.key + ": " + modelData.label

              Text {
                width: Style.space(72)
                textFormat: Text.PlainText
                text: parent.modelData.key
                color: root.theme.text
                font.family: root.theme.fontFamily
                font.pixelSize: root.theme.fontBody
                font.bold: true
                Accessible.ignored: true
              }

              Text {
                width: parent.width - Style.space(72) - parent.spacing
                textFormat: Text.PlainText
                text: parent.modelData.label
                color: root.theme.dim
                font.family: root.theme.fontFamily
                font.pixelSize: root.theme.fontBody
                wrapMode: Text.Wrap
                Accessible.ignored: true
              }
            }
          }
        }
      }

      NotchConfirm {
        id: confirmDialog
        anchors.fill: parent
        z: 10
        theme: root.theme
        opened: root.confirmOpen
        title: root.pendingConfirm ? root.pendingConfirm.title : ""
        message: root.pendingConfirm ? root.pendingConfirm.message : ""
        confirmText: root.pendingConfirm ? root.pendingConfirm.confirmText : "Delete"
        onCanceled: root.closeConfirm()
        onConfirmed: root.acceptConfirm()
      }
    }
  }
}
