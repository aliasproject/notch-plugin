import QtQuick
import qs.Commons
import qs.Ui

// The panel's one button: at least a 44 px target (theme.target), a real
// accessible button with a name, the panel's focus ring (FocusRing.qml),
// and hover and pressed fills. Glyph only (a square icon button), text only, or both, with an
// optional key hint on the right ("o").
//
//   NotchButton { theme: shell.theme; iconText: "󰆍"; text: "Open notch"; hint: "o"
//                 accessibleName: "Open notch"; onClicked: shell.openTui() }
//
// Children declared inside an instance draw over the surface, for a button
// with its own content (the hero's labels, a tab's underline).
//
// It doesn't take focus when clicked: the panel's keys go to the shell's key
// catcher, and a button holding focus would swallow them. Tab reaches it
// inside a form (where the key catcher is blocked), and Enter or Space then
// press it.
FocusScope {
  id: root

  required property NotchTheme theme

  property string text: ""
  property string iconText: ""
  property string hint: ""
  // A dim caption before the text (a tab's number key).
  property string prefix: ""
  // What a screen reader says. Defaults to the text; an icon-only button
  // must set it.
  property string accessibleName: text
  property string accessibleDescription: ""
  property string tooltipText: ""

  // "plain" (no border), "bordered" (1 px line), "primary" (accent fill
  // and border, as the hero's running stop button), "danger" (urgent text
  // and border, for delete).
  property string variant: "bordered"
  property bool leftAlign: false
  property bool busy: false
  // For toggles (a chip, a tab): announced as checked, and drawn selected.
  property bool checkable: false
  property bool checked: false

  property color foreground: variant === "danger" ? theme.errorText
    : variant === "primary" ? theme.accentText : theme.text
  // A checked toggle's fill and text (NotchChip draws a solid chip).
  property color checkedFill: theme.selectedFill
  property color checkedForeground: foreground
  readonly property color _ink: checked ? checkedForeground : foreground
  property real fontSize: theme.fontBody
  property real iconSize: theme.fontIcon
  property bool bold: false

  // Square by default when there's no text.
  property real minWidth: theme.target
  property real minHeight: theme.target

  signal clicked()
  signal middleClicked()

  readonly property bool hovered: mouse.containsMouse && enabled
  readonly property bool pressed: mouse.pressed && enabled
  // The keyboard cursor is on it without Qt focus (the confirm's selected
  // button, a list's cursor row): drawn with the same ring as focus.
  property bool hasCursor: false
  readonly property bool showFocus: (activeFocus || hasCursor) && enabled

  // Off for a button whose disabled state is still content worth reading
  // at full strength (the hero's labels while idle).
  property bool dimWhenDisabled: true

  activeFocusOnTab: enabled
  opacity: enabled || !dimWhenDisabled ? 1 : theme.disabledOpacity

  implicitWidth: Math.max(minWidth, content.implicitWidth + (text !== "" ? Style.spacing.xxl * 2 : 0))
  implicitHeight: Math.max(minHeight, content.implicitHeight + Style.spacing.controlPaddingY * 2)

  // A tab sets Accessible.PageTab.
  property int accessibleRole: checkable ? Accessible.CheckBox : Accessible.Button

  Accessible.role: root.accessibleRole
  Accessible.name: root.accessibleName
  Accessible.description: root.accessibleDescription !== "" ? root.accessibleDescription : root.tooltipText
  Accessible.checkable: root.checkable
  Accessible.checked: root.checked
  Accessible.focusable: true
  Accessible.focused: root.activeFocus
  Accessible.onPressAction: if (root.enabled) root.clicked()
  Accessible.onToggleAction: if (root.enabled) root.clicked()

  Keys.onReturnPressed: function(event) { if (root.enabled) { root.clicked(); event.accepted = true } }
  Keys.onEnterPressed: function(event) { if (root.enabled) { root.clicked(); event.accepted = true } }
  Keys.onSpacePressed: function(event) { if (root.enabled) { root.clicked(); event.accepted = true } }

  Rectangle {
    id: surface
    anchors.fill: parent
    radius: root.theme.radius
    // A checked toggle keeps its fill under the pointer: its text is drawn
    // for that fill (a chip's is the background colour).
    color: root.checked ? root.checkedFill
      : root.pressed ? root.theme.pressedFill
      : root.hovered ? root.theme.hoverFill
      : root.variant === "primary" ? root.theme.accentFill
      : "transparent"
    // Focused, FocusRing below draws the ring over this border.
    border.width: root.variant === "plain" ? 0 : 1
    border.color: root.variant === "primary" ? root.theme.accent
      : root.variant === "danger" ? root.theme.errorText
      : root.theme.line

    Behavior on color { ColorAnimation { duration: 120 } }
  }

  FocusRing {
    theme: root.theme
    anchors.fill: parent
    visible: root.showFocus
  }

  Row {
    id: content
    spacing: Style.spacing.controlGap
    anchors.verticalCenter: parent.verticalCenter
    anchors.left: root.leftAlign ? parent.left : undefined
    anchors.leftMargin: root.leftAlign ? Style.spacing.xxl : 0
    anchors.horizontalCenter: root.leftAlign ? undefined : parent.horizontalCenter

    Text {
      visible: root.prefix !== ""
      textFormat: Text.PlainText
      text: root.prefix
      color: root.theme.dim
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontCaption
      anchors.verticalCenter: parent.verticalCenter
      Accessible.ignored: true
    }

    Text {
      visible: root.iconText !== ""
      textFormat: Text.PlainText
      text: root.iconText
      color: root._ink
      font.family: root.theme.fontFamily
      font.pixelSize: root.iconSize
      anchors.verticalCenter: parent.verticalCenter
      Accessible.ignored: true
    }

    Text {
      visible: root.text !== ""
      textFormat: Text.PlainText
      text: root.busy ? root.text + "…" : root.text
      color: root._ink
      font.family: root.theme.fontFamily
      font.pixelSize: root.fontSize
      font.bold: root.bold || root.checked
      anchors.verticalCenter: parent.verticalCenter
      Accessible.ignored: true
    }
  }

  // The key that does the same thing, at the right edge (the boards' "o").
  Text {
    visible: root.hint !== ""
    textFormat: Text.PlainText
    text: root.hint
    color: root.theme.dim
    font.family: root.theme.fontFamily
    font.pixelSize: root.theme.fontCaption
    anchors.right: parent.right
    anchors.rightMargin: Style.spacing.xxl
    anchors.verticalCenter: parent.verticalCenter
    Accessible.ignored: true
  }

  MouseArea {
    id: mouse
    anchors.fill: parent
    enabled: root.enabled
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    acceptedButtons: Qt.LeftButton | Qt.MiddleButton
    onClicked: function(event) {
      if (event.button === Qt.MiddleButton) root.middleClicked()
      else root.clicked()
    }
  }

  PanelToolTip {
    visible: root.tooltipText !== "" && mouse.containsMouse
    text: root.tooltipText
    fontFamily: root.theme.fontFamily
  }
}
