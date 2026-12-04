import QtQuick
import qs.Commons
import "Model.js" as Model

// The Clients tab body. Coming in ALI-2621: expandable clients with their
// projects and an edit client form with a rate error (the RdBarClients and
// RdBarClientEdit boards).
//
// Until then it isn't ready, so the shell shows the Clients tab disabled and
// never opens it. Build it against the tab contract in README's "Panel
// layout": the same properties and functions TimersTab.qml has. Reads go
// through `notch clients -json` and `notch projects -json` (the shell
// already loads both as shell.allClients and shell.allProjects, and
// refreshes them with shell.refreshCatalog()); writes are
// `notch clients add|edit|delete` and `notch projects add|edit|delete`, run
// with shell.runAction(argv) and gated on shell.features.catalog (v0.11.0).
Item {
  id: root

  required property var shell
  required property NotchTheme theme
  property bool active: false
  // false until ALI-2621 lands: the shell disables the tab.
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
