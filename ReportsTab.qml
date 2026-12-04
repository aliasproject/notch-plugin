import QtQuick
import qs.Commons
import "Model.js" as Model

// The Reports tab body. Coming in ALI-2622: range chips, four stats, hours
// by day, per-client rows and CSV export (the RdBarReports board).
//
// Until then it isn't ready, so the shell shows the Reports tab disabled and
// never opens it. Build it against the tab contract in README's "Panel
// layout": the same properties and functions TimersTab.qml has. Reads go
// through `notch report -json [--range today|week|month|year|all]
// [--from D] [--to D]`, run in this file's own Process and parsed in
// Model.js; CSV export is `notch report --csv`. Gate it on
// shell.features.report (v0.11.0), and re-run on shell's refreshed() signal.
Item {
  id: root

  required property var shell
  required property NotchTheme theme
  property bool active: false
  // false until ALI-2622 lands: the shell disables the tab.
  readonly property bool ready: false
  readonly property bool blocksKeys: false
  readonly property var shortcuts: []

  implicitHeight: 0

  function panelOpened() {}
  function panelClosed() {}
  function keyMove(dx, dy) {}
  function keyActivate() { return false }
  function keyDelete() { return false }
  function keyText(t) { return false }
  function focusFirst() { return false }
  function focusLast() { return false }
  function focusNext(direction) { return false }
}
