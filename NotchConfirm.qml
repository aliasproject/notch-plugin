import QtQuick
import qs.Commons

// The panel's confirm, over the whole panel (the RdBarDelete board): a
// title ("Delete this entry?"), a message, and two 44 px buttons, a
// danger-styled confirm and Keep it. Keep it is selected when it opens,
// so a reflexive Enter doesn't delete tracked time.
//
// The shell owns the one instance; a tab body asks for it with
// shell.requestConfirm(message, confirmText, cmd, title) and the shell runs cmd
// (a notch argv) once confirmed. Keys arrive through handleKey(): Left,
// Right and Tab switch buttons, Enter picks, Escape cancels.
Item {
  id: root

  required property NotchTheme theme

  property bool opened: false
  property string title: ""
  property string message: ""
  property string cancelText: "Keep it"
  property string confirmText: "Delete"
  // 0 = Keep it, 1 = confirm.
  property int selectedIndex: 0

  signal canceled()
  signal confirmed()

  function handleKey(event) {
    if (!root.opened) return false
    if (event.key === Qt.Key_Escape) {
      root.canceled()
      return true
    }
    if (event.key === Qt.Key_Left || event.key === Qt.Key_Right
        || event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) {
      root.selectedIndex = root.selectedIndex === 0 ? 1 : 0
      return true
    }
    if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
      if (root.selectedIndex === 0) root.canceled()
      else root.confirmed()
      return true
    }
    return false
  }

  visible: opened

  Accessible.role: Accessible.AlertMessage
  Accessible.name: root.title !== "" ? root.title + " " + root.message : root.message

  // Scrim: dims the panel behind, and a click on it cancels.
  Rectangle {
    anchors.fill: parent
    color: Util.alpha(root.theme.background, 0.7)

    MouseArea { anchors.fill: parent; onClicked: root.canceled() }
  }

  Rectangle {
    id: card
    width: parent.width - Style.spacing.huge * 2
    height: body.implicitHeight + Style.spacing.huge * 2
    anchors.centerIn: parent
    color: root.theme.background
    radius: root.theme.radius
    border.width: root.theme.focusWidth
    border.color: root.theme.errorText

    MouseArea { anchors.fill: parent }

    Column {
      id: body
      anchors.fill: parent
      anchors.margins: Style.spacing.huge
      spacing: Style.spacing.huge

      Text {
        visible: root.title !== ""
        width: parent.width
        textFormat: Text.PlainText
        text: root.title
        color: root.theme.errorText
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontStat
        font.bold: true
        wrapMode: Text.WordWrap
        Accessible.ignored: true
      }

      Text {
        width: parent.width
        textFormat: Text.PlainText
        text: root.message
        color: root.theme.text
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontTitle
        wrapMode: Text.WordWrap
        Accessible.ignored: true
      }

      // Delete, then Keep it, each half the width, as on the board.
      Row {
        width: parent.width
        spacing: Style.spacing.lg

        NotchButton {
          theme: root.theme
          width: (parent.width - parent.spacing) / 2
          text: root.confirmText
          variant: "danger"
          bold: true
          hasCursor: root.selectedIndex === 1
          onClicked: root.confirmed()
        }

        NotchButton {
          theme: root.theme
          width: (parent.width - parent.spacing) / 2
          text: root.cancelText
          variant: "bordered"
          hasCursor: root.selectedIndex === 0
          onClicked: root.canceled()
        }
      }
    }
  }
}
