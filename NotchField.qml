import QtQuick
import qs.Commons
import qs.Ui

// A labelled text field with an error line under it: 44 px tall, its label
// is its accessible name, and the error is both drawn under it and read as
// its description, so the message stays tied to the field.
//
//   NotchField { id: rate; theme: shell.theme; label: "Rate ($/h)"
//                text: "85"; errorText: rateError }
//
// `label` is drawn above the field unless showLabel is false (a field whose
// placeholder already says what it is, like quick add); it's still the
// accessible name. `input` is the inner qs.Ui TextField, for focus and
// selection: `rate.input.forceActiveFocus()`.
FocusScope {
  id: root

  required property NotchTheme theme

  property string label: ""
  property bool showLabel: true
  property alias text: field.text
  property alias placeholderText: field.placeholderText
  property string errorText: ""
  property string hintText: ""
  readonly property alias input: field

  signal accepted()
  signal textEdited(string text)

  implicitWidth: Style.space(200)
  implicitHeight: column.implicitHeight

  function focusField() { field.forceActiveFocus() }

  Column {
    id: column
    width: parent.width
    spacing: Style.spacing.sm

    Text {
      visible: root.showLabel && root.label !== ""
      textFormat: Text.PlainText
      text: root.label
      color: root.theme.dim
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontSmall
      Accessible.ignored: true
    }

    Item {
      width: parent.width
      height: Math.max(root.theme.target, field.implicitHeight)

      TextField {
        id: field
        anchors.fill: parent
        focus: true
        foreground: root.theme.text
        font.family: root.theme.fontFamily
        font.pixelSize: root.theme.fontBody
        onTextEdited: root.textEdited(text)
        onAccepted: root.accepted()
        // Focus selects the whole value, so typing replaces it.
        onActiveFocusChanged: if (activeFocus) Qt.callLater(function() { field.selectAll() })

        Accessible.role: Accessible.EditableText
        Accessible.name: root.label
        Accessible.description: root.errorText !== "" ? root.errorText : root.hintText
      }

      // The 0.55 ring on focus; urgent while the field has an error. Drawn
      // over the field's own border, which uses the shell's fainter one.
      Rectangle {
        anchors.fill: parent
        color: "transparent"
        radius: root.theme.radius
        visible: field.activeFocus || root.errorText !== ""
        border.width: root.theme.focusWidth
        border.color: root.errorText !== "" ? root.theme.errorText : root.theme.focusRing
      }
    }

    Text {
      visible: text !== ""
      width: parent.width
      textFormat: Text.PlainText
      text: root.errorText !== "" ? root.errorText : root.hintText
      color: root.errorText !== "" ? root.theme.errorText : root.theme.dim
      font.family: root.theme.fontFamily
      font.pixelSize: root.theme.fontSmall
      wrapMode: Text.Wrap
      Accessible.role: Accessible.StaticText
      Accessible.name: text
    }
  }
}
