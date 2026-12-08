import QtQuick
import qs.Commons

// A labelled on/off switch, 44 px tall, as on the editor board's Invoiced
// and Paid: the label on the left, a track on the right whose knob sits at
// the right when on. Announced as a checkable button with its state, and
// the knob's side shows the state without relying on colour.
//
//   NotchSwitch { theme: shell.theme; text: "Invoiced"; checked: invoiced
//                 onClicked: invoiced = !invoiced }
//
// The track's size follows the shell's own ToggleSwitch (qs.Ui), from
// Style.spacing.controlHeight. On, the track is the readable accent
// (theme.accentText, 4.5:1 or more on the background) with a knob in the
// background colour; off, it's the tile with a theme.line border (3:1) and
// a dim knob.
NotchButton {
  id: root

  variant: "bordered"
  checkable: true
  leftAlign: true
  // The switch draws its state in the track, so the button keeps its
  // plain fill when on.
  checkedFill: "transparent"
  dimWhenDisabled: true

  readonly property int trackHeight: Math.max(Style.space(20), Math.round(Style.spacing.controlHeight * 0.55))
  readonly property int trackWidth: Math.round(trackHeight * 1.9)
  readonly property int knobSize: Math.round(trackHeight * 0.72)
  readonly property int knobInset: Math.max(1, Math.round((trackHeight - knobSize) / 2))

  Rectangle {
    id: track
    width: root.trackWidth
    height: root.trackHeight
    anchors.right: parent.right
    anchors.rightMargin: Style.spacing.xxl
    anchors.verticalCenter: parent.verticalCenter
    radius: root.theme.radius
    color: root.checked ? root.theme.accentText : root.theme.tile
    border.width: 1
    border.color: root.checked ? root.theme.accentText : root.theme.line

    Rectangle {
      width: root.knobSize
      height: root.knobSize
      radius: root.theme.radius
      x: root.checked ? track.width - width - root.knobInset : root.knobInset
      anchors.verticalCenter: parent.verticalCenter
      color: root.checked ? root.theme.background : root.theme.dim
    }
  }
}
