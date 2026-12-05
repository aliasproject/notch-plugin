import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import "Model.js" as Model

// The Reports tab body (the RdBarReports board): range chips and the
// range's dates, four stats (hours, earned, outstanding, unbilled), hours
// by day, a row per client with an hours bar and its invoiced and paid
// counts, and Export CSV.
//
// Everything comes from `notch report -json` (notch v0.11.0,
// shell.features.report), run in this file's own Process on each open, on
// each range change and on the shell's refreshed(). The TUI's Reports tab
// builds its cards, bars and table from the same internal/report code, so
// for the same range the numbers match. Presets go to notch as --range,
// which notch works out from its clock on every run.
//
// Export CSV saves `notch report --csv` for the range shown, as the TUI's
// e does: to $XDG_DOWNLOAD_DIR, XDG_DOWNLOAD_DIR in user-dirs.dirs,
// ~/Downloads, then home, as a new 0600 file that never replaces another
// (" (2)", " (3)"…), and says where it went.
Item {
  id: root

  required property var shell
  required property NotchTheme theme
  property bool active: false
  readonly property bool ready: true
  // The custom range's date fields hold the keys while they're open.
  readonly property bool blocksKeys: customOpen
  readonly property var shortcuts: [
    { key: "t w m y", label: "Today, week, month, year" },
    { key: "f", label: "Custom range" },
    { key: "e", label: "Export CSV" }
  ]

  implicitHeight: column.implicitHeight

  // ---------- state ----------

  // A Model.reportPresets id.
  property string preset: "week"
  // The applied custom range (either side may be blank: open).
  property string customFrom: ""
  property string customTo: ""
  // The custom range's fields are showing.
  property bool customOpen: false
  property string fromError: ""
  property string toError: ""

  // The last report that landed (Model.parseReport), or null.
  property var report: null
  property string loadError: ""
  // Today's date when the report landed, for the today bar.
  property string todayIso: ""
  // A load asked for while one runs: run again when it exits, so the tab
  // shows the latest range and the latest writes.
  property bool reloadPending: false

  // Export CSV's last result: a "where it went" line, or an error.
  property string exportMessage: ""
  property bool exportFailed: false

  readonly property var chartBars: report
    ? Model.reportChartBars(Model.reportChartDays(report.days, preset), Math.max(1, chart.width / Math.max(1, charMetrics.charWidth)), todayIso,
        chart.spacing / Math.max(1, charMetrics.charWidth))
    : []
  readonly property real chartMaxSeconds: chartBars.reduce(function(m, b) { return Math.max(m, b.seconds) }, 0)
  readonly property real clientMaxSeconds: report
    ? report.clients.reduce(function(m, c) { return Math.max(m, c.seconds) }, 0) : 0

  // ---------- tab contract ----------

  function panelOpened() {
    exportMessage = ""
    load()
  }

  function panelClosed() {
    closeCustom()
  }

  function keyMove(dx, dy) {}
  function keyActivate() { return false }
  function keyDelete() { return false }

  function keyText(t) {
    var k = String(t).toLowerCase()
    for (var i = 0; i < Model.reportPresets.length; i++) {
      var p = Model.reportPresets[i]
      if (p.key !== k) continue
      choosePreset(p.id)
      return true
    }
    if (k === "e") { exportCsv(); return true }
    return false
  }

  // Tab order: the chips, the custom range's fields and buttons while
  // they're open, then Export CSV.
  function _stops() {
    var stops = []
    for (var i = 0; i < chipRepeater.count; i++) stops.push(chipRepeater.itemAt(i))
    if (customOpen) stops.push(fromField, toField, applyButton, cancelButton)
    stops.push(exportButton)
    return stops.filter(function(s) { return s && s.visible && s.enabled })
  }

  function _focus(item) {
    if (item === fromField || item === toField) item.focusField()
    else item.forceActiveFocus()
    root.shell.ensureVisible(item)
  }

  function focusFirst() {
    var s = _stops()
    if (s.length === 0) return false
    _focus(s[0])
    return true
  }

  function focusLast() {
    var s = _stops()
    if (s.length === 0) return false
    _focus(s[s.length - 1])
    return true
  }

  function focusNext(direction) {
    var s = _stops()
    var current = -1
    for (var i = 0; i < s.length; i++) if (s[i].activeFocus) current = i
    var next = Model.nextFocusStop(s.map(function() { return true }), current, direction)
    if (next < 0) return false
    _focus(s[next])
    return true
  }

  onActiveChanged: if (active) load()
  else closeCustom()

  Connections {
    target: root.shell
    function onRefreshed() { if (root.active) root.load() }
  }

  // ---------- actions ----------

  function _rangeArgs() {
    return Model.reportRangeArgs(preset, customFrom, customTo)
  }

  function load() {
    if (!root.shell.features.report) return
    if (reportProc.running) { reloadPending = true; return }
    reportProc.command = ["notch", "report", "-json"].concat(_rangeArgs())
    reportProc.running = true
  }

  function choosePreset(id) {
    if (id === "custom") { openCustom(); return }
    closeCustom()
    preset = id
    exportMessage = ""
    load()
  }

  function openCustom() {
    fromError = ""
    toError = ""
    // On the dates shown now, as the TUI's custom range opens.
    fromField.text = report ? report.from : customFrom
    toField.text = report ? report.to : customTo
    customOpen = true
    Qt.callLater(function() { fromField.focusField() })
  }

  function closeCustom() {
    if (!customOpen) return
    customOpen = false
    fromError = ""
    toError = ""
    root.shell.restoreFocus()
  }

  function applyCustom() {
    var r = Model.checkReportRange(fromField.text, toField.text)
    fromError = r.fromError
    toError = r.toError
    if (!r.ok) {
      if (r.fromError !== "") fromField.focusField()
      else toField.focusField()
      return
    }
    customFrom = r.from
    customTo = r.to
    preset = "custom"
    exportMessage = ""
    closeCustom()
    load()
  }

  function exportCsv() {
    if (exportProc.running || !report) return
    exportFailed = false
    if (report.entries <= 0) {
      exportFailed = true
      exportMessage = "Nothing to export: no finished entries in this range"
      return
    }
    var home = Quickshell.env("HOME") || ""
    var dirs = Model.exportDirs(Quickshell.env("XDG_DOWNLOAD_DIR") || "", userDirs.loaded ? userDirs.text() : "", home)
    // The range shown, as dates, so the file holds what the tab shows.
    var args = Model.reportExportArgs(report.from, report.to)
    exportProc.count = report.entries
    exportProc.command = ["bash", "-c", exportScript, "notch-export",
      Model.exportName(report.from, report.to)].concat(dirs, ["--"], args)
    exportProc.running = true
  }

  // Writes `notch report --csv "$@"` to a new file in the first of the
  // folders that takes it: $1 is the name without ".csv", then the
  // folders, then "--" and the report's arguments. noclobber makes the
  // create exclusive (O_EXCL), so it never writes over a file, even one
  // made a moment before; umask 077 makes the file 0600, since it holds
  // clients' earnings and notes. Prints the path. Every value is an
  // argument, never part of the script.
  readonly property string exportScript: "
set -u
umask 077
base=$1; shift
dirs=()
while (($#)) && [[ $1 != -- ]]; do dirs+=(\"$1\"); shift; done
(($#)) && shift
for dir in \"${dirs[@]}\"; do
  [[ -d $dir ]] || continue
  for ((n = 1; n < 1000; n++)); do
    name=\"$base.csv\"
    ((n > 1)) && name=\"$base ($n).csv\"
    path=\"$dir/$name\"
    if (set -C; : >\"$path\") 2>/dev/null; then
      if notch report --csv \"$@\" >>\"$path\"; then
        printf '%s\\n' \"$path\"
        exit 0
      fi
      rm -f -- \"$path\"
      exit 1
    fi
    [[ -e $path || -L $path ]] || break
  done
done
echo \"no downloads or home folder to save to\" >&2
exit 1
"

  // ---------- reads ----------

  Process {
    id: reportProc
    property string err: ""
    stdout: StdioCollector {
      id: reportOut
      waitForEnd: true
    }
    stderr: StdioCollector {
      id: reportErr
      waitForEnd: true
    }
    onExited: function(code) {
      var parsed = code === 0 ? Model.parseReport(reportOut.text) : null
      if (parsed) {
        root.todayIso = Model.localIsoDate(Date.now())
        root.report = parsed
        root.loadError = ""
      } else {
        // The last report was for another range: drop it, so the chips
        // and the export never stand for numbers they didn't load.
        root.report = null
        root.loadError = String(reportErr.text || "").trim() || "notch report didn't answer"
      }
      if (root.reloadPending) {
        root.reloadPending = false
        Qt.callLater(root.load)
      }
    }
  }

  Process {
    id: exportProc
    property int count: 0
    stdout: StdioCollector { id: exportOut; waitForEnd: true }
    stderr: StdioCollector { id: exportErr; waitForEnd: true }
    onExited: function(code) {
      var path = String(exportOut.text || "").trim()
      if (code === 0 && path !== "") {
        root.exportFailed = false
        root.exportMessage = "Exported " + Model.countText(exportProc.count) + " to "
          + Model.tildePath(path, Quickshell.env("HOME") || "")
      } else {
        root.exportFailed = true
        root.exportMessage = "Export failed: " + (String(exportErr.text || "").trim() || "notch report --csv failed")
      }
    }
  }

  // XDG_DOWNLOAD_DIR from user-dirs.dirs, read (never run) on each open.
  FileView {
    id: userDirs
    property bool loaded: false
    path: (Quickshell.env("XDG_CONFIG_HOME") || ((Quickshell.env("HOME") || "") + "/.config")) + "/user-dirs.dirs"
    watchChanges: false
    printErrors: false
    onLoaded: loaded = true
    onLoadFailed: loaded = false
  }

  // One character's width in the chart's caption font, to count how many
  // bar labels fit.
  FontMetrics {
    id: charMetrics
    readonly property real charWidth: advanceWidth("0")
    font.family: root.theme.fontFamily
    font.pixelSize: root.theme.fontCaption
  }

  // ---------- body ----------

  Column {
    id: column
    width: parent.width
    spacing: Style.spacing.panelGap

    // Range chips, then the range's dates.
    Column {
      width: parent.width
      spacing: Style.spacing.sm

      Row {
        spacing: Style.spacing.xxs
        Repeater {
          id: chipRepeater
          model: Model.reportPresets
          NotchChip {
            required property var modelData
            theme: root.theme
            text: modelData.label
            checked: root.preset === modelData.id
            accessibleName: modelData.label + " range"
            tooltipText: modelData.label + " (" + modelData.key + ")"
            onClicked: root.choosePreset(modelData.id)
          }
        }
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: root.report ? Model.reportRangeLabel(root.report.from, root.report.to) : ""
        visible: text !== ""
        color: root.theme.dim
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontSmall
        Accessible.role: Accessible.StaticText
        Accessible.name: "Range: " + text
      }
    }

    // The custom range: two dates, either one blank for an open side,
    // with the TUI's checks and messages under each field.
    Column {
      id: customForm
      visible: root.customOpen
      width: parent.width
      spacing: Style.spacing.lg

      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Escape) {
          root.closeCustom()
          event.accepted = true
        }
      }

      Row {
        width: parent.width
        spacing: Style.spacing.lg

        NotchField {
          id: fromField
          theme: root.theme
          width: (parent.width - parent.spacing) / 2
          label: "From"
          placeholderText: "2026-12-01"
          errorText: root.fromError
          onTextEdited: root.fromError = ""
          onAccepted: toField.focusField()
        }

        NotchField {
          id: toField
          theme: root.theme
          width: (parent.width - parent.spacing) / 2
          label: "To"
          placeholderText: "2026-12-07"
          errorText: root.toError
          onTextEdited: root.toError = ""
          onAccepted: root.applyCustom()
        }
      }

      Row {
        spacing: Style.spacing.lg
        NotchButton {
          id: applyButton
          theme: root.theme
          text: "Apply"
          onClicked: root.applyCustom()
        }
        NotchButton {
          id: cancelButton
          theme: root.theme
          text: "Cancel"
          variant: "plain"
          onClicked: root.closeCustom()
        }
      }
    }

    Text {
      visible: root.loadError !== ""
      width: parent.width
      textFormat: Text.PlainText
      text: "Couldn't load the report: " + root.loadError
      color: root.theme.errorText
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontSmall
      wrapMode: Text.Wrap
      Accessible.role: Accessible.AlertMessage
      Accessible.name: text
    }

    // Four stats, two by two.
    Grid {
      id: stats
      visible: root.report !== null
      width: parent.width
      columns: 2
      spacing: Style.spacing.xxs

      Repeater {
        model: root.report ? [
          { label: "HOURS", name: "Hours", value: Model.formatSeconds(root.report.seconds), money: false,
            sub: Model.countText(root.report.entries), accent: false },
          { label: "EARNED", name: "Earned", value: root.report.earned, money: true,
            sub: root.report.seconds > 0 ? "avg " + Model.formatRate(root.report.averageRate) : "avg —", accent: false },
          { label: "OUTSTANDING", name: "Outstanding", value: root.report.outstanding, money: true,
            sub: "invoiced, not paid", accent: true },
          { label: "UNBILLED", name: "Unbilled", value: root.report.unbilled, money: true,
            sub: Model.countText(root.report.unbilledEntries), accent: false }
        ] : []

        Rectangle {
          id: tile
          required property var modelData
          width: (stats.width - stats.spacing) / 2
          height: tileColumn.implicitHeight + Style.spacing.xl * 2
          radius: root.theme.radius
          color: root.theme.tile

          readonly property string valueText: modelData.money
            ? Model.fitMoney(modelData.value, function(s) { return valueMetrics.advanceWidth(s) <= tileColumn.width })
            : modelData.value

          Accessible.role: Accessible.StaticText
          Accessible.name: modelData.name + ": " + valueText + ", " + modelData.sub

          FontMetrics {
            id: valueMetrics
            font.family: root.theme.fontFamily
            font.pixelSize: root.theme.fontTitle
            font.bold: true
          }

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
              text: tile.modelData.label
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
              text: tile.valueText
              color: tile.modelData.accent ? root.theme.accentText : root.theme.text
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontTitle
              font.bold: true
              Accessible.ignored: true
            }
            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: tile.modelData.sub
              color: root.theme.dim
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontCaption
              elide: Text.ElideRight
              Accessible.ignored: true
            }
          }
        }
      }
    }

    // Hours by day: a bar each, today's in the accent with its day in
    // bold, and every bar's hours written under it, so neither the length
    // nor the colour is the only sign.
    Column {
      visible: root.report !== null && root.chartBars.length > 0
      width: parent.width
      spacing: Style.spacing.lg

      Text {
        textFormat: Text.PlainText
        text: "HOURS BY DAY"
        color: root.theme.dim
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontCaption
        font.bold: true
        font.letterSpacing: root.theme.capsSpacing
        Accessible.role: Accessible.Heading
        Accessible.name: "Hours by day"
      }

      Row {
        id: chart
        width: parent.width
        spacing: Style.spacing.md

        Repeater {
          model: root.chartBars
          Column {
            id: barColumn
            required property var modelData
            width: (chart.width - chart.spacing * (root.chartBars.length - 1)) / Math.max(1, root.chartBars.length)
            spacing: Style.spacing.sm

            Accessible.role: Accessible.StaticText
            Accessible.name: modelData.name + ": " + Model.spokenDuration(modelData.seconds)
              + (modelData.today ? ", today" : "")

            Item {
              width: parent.width
              height: root.theme.chartHeight
              Rectangle {
                anchors.bottom: parent.bottom
                width: parent.width
                // An empty day is a hairline, so the slot still reads.
                height: barColumn.modelData.seconds > 0 && root.chartMaxSeconds > 0
                  ? Math.max(root.theme.focusWidth, parent.height * barColumn.modelData.seconds / root.chartMaxSeconds)
                  : root.theme.focusWidth
                color: barColumn.modelData.seconds <= 0 ? root.theme.line
                  : barColumn.modelData.today ? root.theme.accentText : root.theme.text
              }
            }
            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              textFormat: Text.PlainText
              text: barColumn.modelData.label
              color: barColumn.modelData.today ? root.theme.text : root.theme.dim
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontCaption
              font.bold: barColumn.modelData.today
              Accessible.ignored: true
            }
            Text {
              anchors.horizontalCenter: parent.horizontalCenter
              textFormat: Text.PlainText
              text: Model.hoursLabel(barColumn.modelData.seconds)
              color: root.theme.dim
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontCaption
              Accessible.ignored: true
            }
          }
        }
      }
    }

    // By client: name, hours and earned, an hours bar against the busiest
    // client, then the invoiced and paid counts.
    Column {
      visible: root.report !== null
      width: parent.width

      Text {
        textFormat: Text.PlainText
        text: "BY CLIENT"
        color: root.theme.dim
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontCaption
        font.bold: true
        font.letterSpacing: root.theme.capsSpacing
        Accessible.role: Accessible.Heading
        Accessible.name: "By client"
      }

      Text {
        visible: root.report !== null && root.report.clients.length === 0
        topPadding: Style.spacing.xl
        width: parent.width
        textFormat: Text.PlainText
        text: "No time tracked in this range."
        color: root.theme.dim
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontSmall
      }

      // The earned column: room for "$10,000.00"; a bigger amount drops
      // its cents, then shortens (Model.fitMoney), never cut.
      FontMetrics {
        id: earnedMetrics
        readonly property real column: advanceWidth("$10,000.00")
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontBody
      }

      Repeater {
        model: root.report ? root.report.clients : []

        Item {
          id: clientRow
          required property var modelData
          width: parent.width
          height: clientColumn.implicitHeight + Style.spacing.xl * 2

          readonly property string earnedText: modelData.earned === 0 ? "—"
            : Model.fitMoney(modelData.earned, function(s) { return earnedMetrics.advanceWidth(s) <= earnedMetrics.column })

          Accessible.role: Accessible.StaticText
          Accessible.name: modelData.name + ": " + Model.spokenDuration(modelData.seconds) + ", earned "
            + (modelData.earned === 0 ? "nothing" : earnedText) + ", "
            + modelData.invoiced + " of " + modelData.entries + " invoiced, "
            + modelData.paid + " of " + modelData.entries + " paid"

          Column {
            id: clientColumn
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: Style.spacing.md

            Row {
              width: parent.width
              spacing: Style.spacing.xl
              Text {
                width: parent.width - hoursText.width - earnedText.width - parent.spacing * 2
                textFormat: Text.PlainText
                text: clientRow.modelData.name
                color: root.theme.text
                font.family: root.theme.fontFamily
                font.pixelSize: root.theme.fontBody
                font.bold: true
                elide: Text.ElideRight
                Accessible.ignored: true
              }
              Text {
                id: hoursText
                textFormat: Text.PlainText
                text: Model.formatHoursMinutes(clientRow.modelData.seconds)
                color: root.theme.text
                font.family: root.theme.fontFamily
                font.pixelSize: root.theme.fontBody
                Accessible.ignored: true
              }
              Text {
                id: earnedText
                width: Math.max(implicitWidth, earnedMetrics.column)
                horizontalAlignment: Text.AlignRight
                textFormat: Text.PlainText
                text: clientRow.earnedText
                color: root.theme.text
                font.family: root.theme.fontFamily
                font.pixelSize: root.theme.fontBody
                Accessible.ignored: true
              }
            }

            Rectangle {
              width: parent.width
              height: root.theme.meterHeight
              color: root.theme.tile
              Rectangle {
                height: parent.height
                width: root.clientMaxSeconds > 0 ? parent.width * clientRow.modelData.seconds / root.clientMaxSeconds : 0
                color: root.theme.text
              }
            }

            Text {
              width: parent.width
              textFormat: Text.PlainText
              text: Model.billingCounts(clientRow.modelData)
              color: root.theme.dim
              font.family: root.theme.fontFamily
              font.pixelSize: root.theme.fontCaption
              elide: Text.ElideRight
              Accessible.ignored: true
            }
          }

          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: root.theme.line
          }
        }
      }
    }

    Column {
      visible: root.report !== null
      width: parent.width
      spacing: Style.spacing.sm

      NotchButton {
        id: exportButton
        theme: root.theme
        width: parent.width
        text: "Export CSV"
        hint: "e"
        busy: exportProc.running
        accessibleDescription: "Saves this range's entries as a CSV file in your downloads folder"
        onClicked: root.exportCsv()
      }

      // Where the file went, or why it didn't save. Read out when it
      // changes.
      Text {
        visible: root.exportMessage !== ""
        width: parent.width
        textFormat: Text.PlainText
        text: root.exportMessage
        color: root.exportFailed ? root.theme.errorText : root.theme.dim
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontSmall
        wrapMode: Text.WrapAnywhere
        // Both outcomes are announced: where the file went matters too.
        Accessible.role: Accessible.AlertMessage
        Accessible.name: text
      }
    }
  }
}
