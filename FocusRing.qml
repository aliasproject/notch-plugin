import QtQuick

// The panel's focus indicator: the theme's opaque ring (focusWidth), with
// a gap in the background colour (focusGap) just inside it. The ring meets
// the background on both edges, so it keeps its 3:1 against the background
// whatever fill the control has (NotchTheme.focusRing).
//
//   FocusRing { theme: root.theme; anchors.fill: parent; visible: hasFocus }
Item {
  id: root

  required property NotchTheme theme
  // Another colour for the ring (a field's error border keeps its own).
  property color ringColor: theme.focusRing
  property bool showGap: true

  Rectangle {
    anchors.fill: parent
    color: "transparent"
    radius: root.theme.radius
    border.width: root.theme.focusWidth
    border.color: root.ringColor
  }

  Rectangle {
    visible: root.showGap
    anchors.fill: parent
    anchors.margins: root.theme.focusWidth
    color: "transparent"
    radius: root.theme.radius
    border.width: root.theme.focusGap
    border.color: root.theme.background
  }
}
