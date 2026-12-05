import QtQuick
import qs.Commons
import qs.Ui
import "Model.js" as Model

// The Clients tab body (ALI-2621; the RdBarClients and RdBarClientEdit
// boards): every client with its rate, project count, this month's hours
// and what's still unbilled from any month, and + Client. Expanding a
// client lists its projects, each with start and rename, plus + Add
// project. Edit client (name and hourly rate, with delete) and the project
// forms replace the list while they're open.
//
// Reads are the shell's catalog (shell.allClients and shell.allProjects,
// from `notch clients -json` and `notch projects -json`); writes are
// `notch clients add|edit|delete` and `notch projects add|edit|delete`
// through shell.runAction, and deletes go through the shell's confirm.
// The shell offers the tab only on notch v0.11.0 (shell.features.catalog).
//
// Tab contract: README's "Panel layout".
Item {
  id: root

  required property var shell
  required property NotchTheme theme
  property bool active: false
  readonly property bool ready: true
  // A form is open: the shell's key catcher stops and the form gets keys.
  readonly property bool blocksKeys: editorKind !== ""
  // The form fills the panel: the shell hides the tab row and the footer.
  readonly property bool takesPanel: editorKind !== ""
  readonly property var shortcuts: [
    { key: "↑ ↓", label: "Move" },
    { key: "→ ←", label: "Show or hide projects" },
    { key: "enter", label: "Show projects, or start the project" },
    { key: "n", label: "New client" },
    { key: "a", label: "Add a project" },
    { key: "e", label: "Edit" },
    { key: "x, del", label: "Delete" }
  ]

  implicitHeight: editorKind !== "" ? editor.implicitHeight : list.implicitHeight

  // ---------- data ----------

  readonly property var rows: Model.clientRows(shell.allClients, shell.allProjects)
  // The client whose projects are showing, or 0.
  property int expandedId: 0
  readonly property var items: Model.clientListItems(rows, expandedId)

  // The keyboard cursor: off until an arrow key, then on the item with
  // selectedKey (kept by key, so a reload doesn't move it).
  property bool cursorActive: false
  property string selectedKey: ""
  readonly property int selectedIndex: {
    for (var i = 0; i < items.length; i++) if (items[i].key === selectedKey) return i
    return -1
  }
  readonly property var cursorItem: cursorActive && selectedIndex >= 0 ? items[selectedIndex] : null

  // ---------- the form ----------

  // "" (the list), "client" or "project".
  property string editorKind: ""
  // The client or project being edited; null for a new one.
  property var editorTarget: null
  // A new project's client.
  property var editorClient: null
  property string nameError: ""
  property string rateError: ""
  // A failed save that isn't about one field (notch's own message).
  property string formError: ""
  // A save is running: the form closes once it lands, or shows its error.
  property bool saving: false
  property bool saveFailed: false

  readonly property string editorTitle: editorKind === "client"
    ? (editorTarget ? "Edit client" : "New client")
    : editorTarget ? "Edit project"
    : "New project for " + (editorClient ? editorClient.name : "")

  // ---------- tab contract ----------

  function panelOpened() {
    cursorActive = false
    selectedKey = ""
  }

  function panelClosed() {
    closeEditor()
    cursorActive = false
  }

  function keyMove(dx, dy) {
    if (items.length === 0) return
    if (dy !== 0) {
      if (!cursorActive || selectedIndex < 0) {
        setCursor(dy > 0 ? 0 : items.length - 1)
      } else {
        setCursor(Math.max(0, Math.min(items.length - 1, selectedIndex + dy)))
      }
      return
    }
    if (!cursorItem) { setCursor(0); return }
    var item = cursorItem
    if (dx > 0 && item.kind === "client") {
      if (expandedId !== item.client.id) expandedId = item.client.id
    } else if (dx < 0) {
      // Back to the client, closing its projects.
      if (item.kind !== "client") selectedKey = "c:" + item.client.id
      if (expandedId === item.client.id) expandedId = 0
    }
  }

  function keyActivate() {
    if (!cursorItem) return false
    activate(cursorItem)
    return true
  }

  function keyDelete() {
    if (!cursorItem) return false
    if (cursorItem.kind === "client") confirmDeleteClient(cursorItem.client)
    else if (cursorItem.kind === "project") confirmDeleteProject(cursorItem.project)
    else return false
    return true
  }

  function keyText(t) {
    if (t === "n" || t === "N" || t === "+") { openNewClient(); return true }
    if (t === "a" || t === "A") {
      var c = cursorItem ? cursorItem.client : null
      if (!c && expandedId !== 0) c = clientById(expandedId)
      if (!c && rows.length === 1) c = rows[0].client
      if (c) openNewProject(c)
      return true
    }
    if (t === "e" || t === "E") {
      if (cursorItem && cursorItem.kind === "client") openEditClient(cursorItem.client)
      else if (cursorItem && cursorItem.kind === "project") openEditProject(cursorItem.project)
      return true
    }
    return false
  }

  // Tab stops on + Client; the rows are reached with the arrow keys.
  function focusFirst() {
    if (editorKind !== "") return false
    addClientButton.forceActiveFocus()
    return true
  }

  function focusLast() {
    return focusFirst()
  }

  function focusNext(direction) {
    return false
  }

  onActiveChanged: if (!active) closeEditor()

  Connections {
    target: root.shell
    // A write here or elsewhere: reload the catalog this tab draws, and
    // close a form whose save just landed.
    function onRefreshed() {
      root.shell.refreshCatalog()
      if (!root.saving || root.shell.actionBusy) return
      root.saving = false
      if (!root.saveFailed) {
        root.closeEditor()
        return
      }
      var err = Model.catalogWriteError(root.shell.lastError)
      if (err && err.field === "name") root.nameError = err.message
      else root.formError = root.shell.lastError
    }
    function onActionFailed() { if (root.saving) root.saveFailed = true }
    // Something deleted elsewhere (or here): drop what pointed at it.
    function onAllClientsChanged() { root.dropMissing() }
    function onAllProjectsChanged() { root.dropMissing() }
  }

  function clientById(id) {
    var cs = shell.allClients || []
    for (var i = 0; i < cs.length; i++) if (cs[i].id === id) return cs[i]
    return null
  }

  function projectById(id) {
    var ps = shell.allProjects || []
    for (var i = 0; i < ps.length; i++) if (ps[i].id === id) return ps[i]
    return null
  }

  function dropMissing() {
    if (expandedId !== 0 && !clientById(expandedId)) expandedId = 0
    if (editorKind === "client" && editorTarget && !clientById(editorTarget.id)) closeEditor()
    else if (editorKind === "project" && editorTarget && !projectById(editorTarget.id)) closeEditor()
    else if (editorKind === "project" && !editorTarget && editorClient && !clientById(editorClient.id)) closeEditor()
  }

  function setCursor(i) {
    if (i < 0 || i >= items.length) return
    cursorActive = true
    selectedKey = items[i].key
    Qt.callLater(function() {
      var row = itemRepeater.itemAt(root.selectedIndex)
      if (row) root.shell.ensureVisible(row)
    })
  }

  function toggleExpand(client) {
    expandedId = expandedId === client.id ? 0 : client.id
  }

  function activate(item) {
    if (item.kind === "client") toggleExpand(item.client)
    else if (item.kind === "project") startProject(item.project)
    else if (item.kind === "addProject") openNewProject(item.client)
  }

  function startProject(project) {
    shell.startTask(project.id, "", "")
  }

  // ---------- forms ----------

  function _openEditor(kind, target, client, name, rate) {
    editorKind = kind
    editorTarget = target
    editorClient = client
    nameError = ""
    rateError = ""
    formError = ""
    saving = false
    saveFailed = false
    nameField.text = name
    rateField.text = rate
    Qt.callLater(function() { nameField.focusField() })
  }

  function openNewClient() {
    _openEditor("client", null, null, "", "")
  }

  function openEditClient(client) {
    var r = Number(client.hourlyRate) || 0
    _openEditor("client", client, null, client.name, r > 0 ? String(r) : "")
  }

  function openNewProject(client) {
    expandedId = client.id
    _openEditor("project", null, client, "", "")
  }

  function openEditProject(project) {
    _openEditor("project", project, clientById(project.clientId), project.name, "")
  }

  // The shell's restoreFocus while the form is open (a delete confirm
  // over it closed): back to Delete, which opened it, else the name.
  function focusEditor() {
    if (editorKind === "") return false
    if (deleteButton.visible) deleteButton.forceActiveFocus()
    else nameField.focusField()
    return true
  }

  // A text colour on the expanded client's tile: dim and accentText are
  // only checked against the plain background, so where one misses 4.5:1
  // on the tile the full text colour takes its place (Osaka Jade's dim is
  // 4.49:1 there, its accent 4.33:1).
  readonly property color _tileFlat: Model.over(Qt.rgba(theme.tile.r, theme.tile.g, theme.tile.b, 1), theme.tile.a, theme.background)
  function ink(c, onTile) {
    return onTile ? Model.readable([c, theme.text], _tileFlat, 4.5) : c
  }

  function closeEditor() {
    if (editorKind === "") return
    editorKind = ""
    editorTarget = null
    editorClient = null
    saving = false
    shell.restoreFocus()
  }

  function submitEditor() {
    if (saving) return
    formError = ""
    var name = nameField.text.trim()
    var argv
    if (editorKind === "client") {
      var others = (shell.allClients || []).filter(function(c) {
        return !root.editorTarget || c.id !== root.editorTarget.id
      }).map(function(c) { return c.name })
      nameError = Model.catalogNameError(name, others, Model.clientErrors.clientTaken)
      var rate = Model.parseRateInput(rateField.text)
      rateError = rate.ok ? "" : Model.clientErrors.rate
      if (nameError !== "" || rateError !== "") {
        if (nameError !== "") nameField.focusField()
        else rateField.focusField()
        return
      }
      argv = editorTarget
        ? ["notch", "clients", "edit", "--id", String(editorTarget.id), "--name", name, "--rate", rate.value]
        : ["notch", "clients", "add", "--name", name, "--rate", rate.value]
    } else {
      var clientId = editorTarget ? editorTarget.clientId : (editorClient ? editorClient.id : 0)
      var siblings = (shell.allProjects || []).filter(function(p) {
        return p.clientId === clientId && (!root.editorTarget || p.id !== root.editorTarget.id)
      }).map(function(p) { return p.name })
      nameError = Model.catalogNameError(name, siblings, Model.clientErrors.projectTaken)
      if (nameError !== "") {
        nameField.focusField()
        return
      }
      argv = editorTarget
        ? ["notch", "projects", "edit", "--id", String(editorTarget.id), "--name", name]
        : ["notch", "projects", "add", "--client", String(clientId), "--name", name]
    }
    if (shell.actionBusy) {
      formError = "Still finishing the last change. Try again in a moment."
      return
    }
    saving = true
    saveFailed = false
    shell.runAction(argv)
  }

  function confirmDeleteClient(client) {
    var msg = "“" + client.name + "”"
      + ((Number(client.hourlyRate) || 0) > 0 ? " (" + Model.formatRate(client.hourlyRate) + ")" : "")
      + ". Its projects and time entries go too. This can’t be undone."
    if (shell.running && shell.statusClientName === client.name) msg += " The running timer is one of them."
    shell.requestConfirm(msg, "Delete", ["notch", "clients", "delete", "--id", String(client.id), "--yes"],
      "Delete this client?")
  }

  function confirmDeleteProject(project) {
    var msg = "“" + project.name + "”. Its time entries go too. This can’t be undone."
    if (shell.running && shell.statusProjectId === project.id) msg += " The running timer is one of them."
    shell.requestConfirm(msg, "Delete", ["notch", "projects", "delete", "--id", String(project.id), "--yes"],
      "Delete this project?")
  }

  function confirmDeleteEditing() {
    if (!editorTarget) return
    if (editorKind === "client") confirmDeleteClient(editorTarget)
    else confirmDeleteProject(editorTarget)
  }

  // Caption-size text widths, for fitting amounts without cutting them.
  FontMetrics {
    id: captionMetrics
    font.family: root.theme.fontFamily
    font.pixelSize: root.theme.fontCaption
  }

  function fitsCaption(s, w) {
    return captionMetrics.advanceWidth(s) <= w
  }

  // ---------- the list ----------

  Column {
    id: list
    width: parent.width
    visible: root.editorKind === ""
    spacing: Style.spacing.xxs

    Item {
      width: parent.width
      height: addClientButton.height

      Text {
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: Model.clientsHeading(root.rows.length)
        color: root.theme.dim
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontCaption
        font.bold: true
        font.letterSpacing: root.theme.capsSpacing
        Accessible.role: Accessible.Heading
        Accessible.name: text
      }

      NotchButton {
        id: addClientButton
        theme: root.theme
        anchors.right: parent.right
        // Whole pixels, so the right border isn't cut at the body's edge.
        width: Math.ceil(implicitWidth)
        text: "+ Client"
        accessibleName: "Add a client"
        hint: ""
        onClicked: root.openNewClient()
      }
    }

    Text {
      visible: root.rows.length === 0
      width: parent.width
      topPadding: Style.spacing.lg
      bottomPadding: Style.spacing.lg
      textFormat: Text.PlainText
      text: "No clients yet. Press n to add one."
      color: root.theme.dim
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontSmall
      wrapMode: Text.Wrap
    }

    Repeater {
      id: itemRepeater
      model: root.items

      Item {
        id: row
        required property var modelData
        required property int index
        readonly property string kind: modelData.kind
        readonly property var client: modelData.client
        readonly property var project: modelData.project || null
        readonly property bool isClient: kind === "client"
        readonly property bool expanded: isClient && root.expandedId === client.id
        readonly property bool hasCursor: root.cursorActive && root.selectedIndex === index
        // Projects and + Add project sit under their client, past a rule.
        readonly property real indent: isClient ? 0 : Style.spacing.xxl * 2

        width: list.width
        height: isClient
          ? Math.max(root.theme.target, clientLabels.implicitHeight + Style.spacing.xl * 2)
          : root.theme.target

        Rectangle {
          anchors.fill: parent
          visible: row.expanded
          color: root.theme.tile
        }

        // The child rows' rule.
        Rectangle {
          visible: !row.isClient
          x: row.indent
          width: 1
          height: parent.height
          color: root.theme.line
        }

        FocusRing {
          theme: root.theme
          anchors.fill: parent
          anchors.leftMargin: row.indent
          visible: row.hasCursor
          z: 2
        }

        // ---------- a client ----------

        Column {
          id: clientLabels
          visible: row.isClient
          anchors.left: parent.left
          anchors.leftMargin: Style.spacing.rowPaddingX
          anchors.right: clientNumbers.left
          anchors.rightMargin: Style.spacing.lg
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.xxs

          Accessible.role: Accessible.StaticText
          Accessible.name: row.isClient
            ? row.client.name + ", " + Model.clientMeta(row.client.hourlyRate, root.rows[root.rowIndexOf(row.client.id)].projects.length)
              + ", " + Model.formatSeconds(row.client.monthSeconds) + " this month, "
              + ((Number(row.client.unbilled) || 0) > 0 ? Model.formatMoney(row.client.unbilled) + " unbilled" : "nothing unbilled")
            : ""

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: row.isClient ? row.client.name : ""
            color: root.theme.text
            font.family: root.theme.fontFamily
            font.pixelSize: root.theme.fontBody
            font.bold: true
            elide: Text.ElideRight
            Accessible.ignored: true
          }

          Text {
            width: parent.width
            textFormat: Text.PlainText
            text: row.isClient
              ? Model.clientMeta(row.client.hourlyRate, root.rows[root.rowIndexOf(row.client.id)].projects.length)
              : ""
            color: root.ink(root.theme.dim, row.expanded)
            font.family: root.theme.fontFamily
            font.pixelSize: root.theme.fontCaption
            elide: Text.ElideRight
            Accessible.ignored: true
          }
        }

        Column {
          id: clientNumbers
          visible: row.isClient
          // Room left for the amounts once the name keeps two targets'
          // width: fitMoney shortens an amount rather than cut it.
          readonly property real maxWidth: Math.max(0, row.width - Style.spacing.rowPaddingX
            - root.theme.target * 4 - Style.spacing.lg)
          readonly property real unbilledAmount: row.isClient ? (Number(row.client.unbilled) || 0) : 0
          anchors.right: clientEdit.left
          anchors.rightMargin: Style.spacing.sm
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.spacing.xxs
          Accessible.ignored: true

          Text {
            anchors.right: parent.right
            textFormat: Text.PlainText
            text: row.isClient ? Model.formatSeconds(row.client.monthSeconds) : ""
            color: root.theme.text
            font.family: root.theme.fontFamily
            font.pixelSize: root.theme.fontBody
            Accessible.ignored: true
          }

          Text {
            anchors.right: parent.right
            textFormat: Text.PlainText
            // Every month's unbilled money: it adds up to the UNBILLED stat.
            text: !row.isClient ? ""
              : clientNumbers.unbilledAmount > 0
                ? Model.fitMoney(clientNumbers.unbilledAmount, function(s) {
                    return root.fitsCaption(s + " unbilled", clientNumbers.maxWidth)
                  }) + " unbilled"
                : "— unbilled"
            color: root.ink(clientNumbers.unbilledAmount > 0 ? root.theme.accentText : root.theme.dim, row.expanded)
            font.family: root.theme.fontFamily
            font.pixelSize: root.theme.fontCaption
            Accessible.ignored: true
          }
        }

        NotchButton {
          id: clientEdit
          visible: row.isClient
          theme: root.theme
          variant: "plain"
          anchors.right: clientExpand.left
          anchors.verticalCenter: parent.verticalCenter
          iconText: "󰏫"
          iconSize: root.theme.fontBody
          accessibleName: row.isClient ? "Edit " + row.client.name : ""
          tooltipText: accessibleName
          onClicked: root.openEditClient(row.client)
        }

        NotchButton {
          id: clientExpand
          visible: row.isClient
          theme: root.theme
          variant: "plain"
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          iconText: row.expanded ? "󰅃" : "󰅀"
          iconSize: root.theme.fontBody
          accessibleName: row.isClient ? (row.expanded ? "Hide projects for " : "Show projects for ") + row.client.name : ""
          tooltipText: row.expanded ? "Hide projects" : "Show projects"
          onClicked: {
            root.selectedKey = row.modelData.key
            root.toggleExpand(row.client)
          }
        }

        // ---------- a project ----------

        Text {
          visible: row.kind === "project"
          anchors.left: parent.left
          anchors.leftMargin: row.indent + Style.spacing.rowPaddingX
          anchors.right: projectHours.left
          anchors.rightMargin: Style.spacing.lg
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: row.project ? row.project.name : ""
          color: root.theme.text
          font.family: root.theme.fontFamily
          font.pixelSize: root.theme.fontSmall
          elide: Text.ElideRight
          Accessible.role: Accessible.StaticText
          Accessible.name: row.project ? row.project.name + ", " + Model.formatSeconds(row.project.monthSeconds) + " this month" : ""
        }

        Text {
          id: projectHours
          visible: row.kind === "project"
          anchors.right: projectStart.left
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: row.project ? Model.formatSeconds(row.project.monthSeconds) : ""
          color: root.theme.dim
          font.family: root.theme.fontFamily
          font.pixelSize: root.theme.fontSmall
          Accessible.ignored: true
        }

        NotchButton {
          id: projectStart
          visible: row.kind === "project"
          theme: root.theme
          variant: "plain"
          anchors.right: projectRename.left
          anchors.verticalCenter: parent.verticalCenter
          iconText: "󰐊"
          iconSize: root.theme.fontBody
          accessibleName: row.project ? "Start a timer on " + row.project.name : ""
          tooltipText: accessibleName
          onClicked: root.startProject(row.project)
        }

        NotchButton {
          id: projectRename
          visible: row.kind === "project"
          theme: root.theme
          variant: "plain"
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          iconText: "󰏫"
          iconSize: root.theme.fontBody
          accessibleName: row.project ? "Rename " + row.project.name : ""
          tooltipText: accessibleName
          onClicked: root.openEditProject(row.project)
        }

        // ---------- + Add project ----------

        NotchButton {
          visible: row.kind === "addProject"
          theme: root.theme
          variant: "plain"
          anchors.left: parent.left
          anchors.leftMargin: row.indent + 1
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          leftAlign: true
          text: "+ Add project"
          fontSize: root.theme.fontSmall
          foreground: root.theme.accentText
          accessibleName: "Add a project to " + row.client.name
          onClicked: root.openNewProject(row.client)
        }
      }
    }
  }

  function rowIndexOf(clientId) {
    for (var i = 0; i < rows.length; i++) if (rows[i].client.id === clientId) return i
    return 0
  }

  // ---------- the form ----------

  Column {
    id: editor
    width: parent.width
    visible: root.editorKind !== ""
    spacing: Style.spacing.xxl

    // Esc goes back to the list instead of closing the panel (the shell's
    // key catcher is blocked while the form is open).
    Keys.onPressed: function(event) {
      if (event.key === Qt.Key_Escape) {
        root.closeEditor()
        event.accepted = true
      }
    }

    Row {
      spacing: Style.spacing.lg

      NotchButton {
        theme: root.theme
        variant: "plain"
        iconText: "󰁍"
        iconSize: root.theme.fontIcon
        accessibleName: "Back to clients (esc)"
        tooltipText: accessibleName
        onClicked: root.closeEditor()
      }

      Text {
        anchors.verticalCenter: parent.verticalCenter
        textFormat: Text.PlainText
        text: root.editorTitle
        color: root.theme.text
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontStat
        font.bold: true
        Accessible.role: Accessible.Heading
        Accessible.name: text
      }
    }

    NotchField {
      id: nameField
      theme: root.theme
      width: parent.width
      label: "Name"
      errorText: root.nameError
      onTextEdited: root.nameError = ""
      onAccepted: root.editorKind === "client" ? rateField.focusField() : root.submitEditor()
    }

    NotchField {
      id: rateField
      visible: root.editorKind === "client"
      theme: root.theme
      width: parent.width
      label: "Hourly rate"
      placeholderText: "0"
      errorText: root.rateError
      onTextEdited: root.rateError = ""
      onAccepted: root.submitEditor()
    }

    Text {
      visible: root.editorKind === "client" && root.editorTarget !== null
      width: parent.width
      textFormat: Text.PlainText
      text: "Changing the rate updates earnings on past entries too."
      color: root.theme.dim
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontSmall
      wrapMode: Text.Wrap
    }

    Text {
      visible: root.formError !== ""
      width: parent.width
      textFormat: Text.PlainText
      text: "✕ " + root.formError
      color: root.theme.errorText
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontSmall
      wrapMode: Text.Wrap
      Accessible.role: Accessible.AlertMessage
      Accessible.name: text
    }

    Row {
      id: editorButtons
      width: parent.width
      spacing: Style.spacing.lg

      NotchButton {
        theme: root.theme
        variant: "primary"
        bold: true
        text: "Save"
        busy: root.saving
        width: editorButtons.width - cancelButton.width - (deleteButton.visible ? deleteButton.width + editorButtons.spacing : 0) - editorButtons.spacing
        onClicked: root.submitEditor()
      }

      NotchButton {
        id: cancelButton
        theme: root.theme
        width: Math.ceil(implicitWidth)
        text: "Cancel"
        onClicked: root.closeEditor()
      }

      NotchButton {
        id: deleteButton
        visible: root.editorTarget !== null
        theme: root.theme
        width: Math.ceil(implicitWidth)
        variant: "danger"
        text: "Delete"
        accessibleName: root.editorTarget
          ? (root.editorKind === "client" ? "Delete client " : "Delete project ") + root.editorTarget.name
          : "Delete"
        onClicked: root.confirmDeleteEditing()
      }
    }
  }
}
