import QtQuick

// A toggle chip: one of a set where one is on (Timers' Today / Week / Month
// / All / Custom range, Reports' range chips). The checked chip is a solid
// foreground block with background-coloured bold text, as on the boards; the
// others are plain dim text. 44 px tall, announced as a checkable button.
//
//   NotchChip { theme: shell.theme; text: "Week"; checked: range === "week"
//               onClicked: range = "week" }
//
// The background colour on the foreground has the same contrast as body text
// on the background, so the checked label passes wherever body text does.
NotchButton {
  id: chip

  variant: "plain"
  checkable: true
  fontSize: theme.fontSmall
  minWidth: theme.target
  foreground: theme.dim
  checkedFill: theme.text
  checkedForeground: theme.background
}
