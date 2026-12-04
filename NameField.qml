import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Lightweight typeahead text field: type to filter existing options,
// click a match to select it, or just leave your own text as-is to
// create something new -- this only handles input + suggestion display,
// the caller decides what "new" means (here, notch's own
// --client-name/--project-name flags resolve-or-create). Modeled after
// notch's TUI new-timer form (client/project fields with live-filtered
// matches and a synthetic "+ Create X" hint), simplified for the popout:
// an inline suggestion list under the field rather than a floating popup
// with keyboard list-navigation -- qs.Ui's own SearchableDropdown is
// pick-an-existing-option only (no way to submit free text), which is
// exactly the gap this fills.
//
// Its own file now (it used to be an inline component in BarWidget.qml):
// the shell loads a plugin's entry point from a file:// URL, so sibling
// .qml files in the plugin directory resolve as types.
Item {
  id: nameFieldRoot

  property string text: ""
  property var options: []   // [{id, name, ...}, ...] -- name is matched on
  property string placeholderText: ""
  property color foreground: Commons.Color.foreground
  property color accent: Commons.Color.accent
  property string fontFamily: Style.font.family

  signal textEdited(string text)
  signal optionSelected(var option)
  // Enter with no suggestion highlighted -- the caller decides what
  // "next" means (this component has no idea what field follows it).
  signal advanceRequested()

  // Not an override of Item's own forceActiveFocus() (redeclaring an
  // inherited method's name is asking for trouble this can't be tested
  // for ahead of time) -- a distinctly-named function that redirects
  // focus to the actual input, since a plain Item can't itself hold
  // text-editing focus.
  function focusField() { nameFieldInput.forceActiveFocus() }

  // -1 = nothing highlighted (typing, mouse not hovering a row).
  property int currentIndex: -1

  readonly property string _query: text.trim().toLowerCase()
  readonly property bool _hasExactMatch: options.some(function(o) { return o.name.toLowerCase() === nameFieldRoot._query })
  readonly property var _matches: {
    if (nameFieldRoot._query === "") return []
    var out = []
    for (var i = 0; i < options.length; i++) {
      if (options[i].name.toLowerCase().indexOf(nameFieldRoot._query) !== -1) {
        out.push(options[i])
        if (out.length >= 5) break
      }
    }
    return out
  }
  readonly property bool _showCreateHint: nameFieldRoot._query !== "" && !nameFieldRoot._hasExactMatch
  // Only while this field has focus: otherwise a value written into it
  // from outside (the project auto-filled after a client change) or
  // left behind on moving to the next field kept its list open under a
  // field you weren't using. Clicking a suggestion doesn't steal focus
  // (its MouseArea isn't focusable), so the list stays up for the click.
  readonly property bool _showSuggestions: nameFieldInput.activeFocus
    && (nameFieldRoot._matches.length > 0 || nameFieldRoot._showCreateHint)

  // Resets whenever the search text changes, which is the only thing
  // that meaningfully invalidates a stale highlighted index (_matches
  // is entirely derived from text).
  onTextChanged: currentIndex = -1

  implicitWidth: Style.space(200)
  implicitHeight: nameFieldColumn.implicitHeight

  Column {
    id: nameFieldColumn
    width: parent.width
    spacing: Style.space(4)

    TextField {
      id: nameFieldInput
      // Focus selects the whole value, so typing a new name replaces
      // the old one instead of appending to it.
      onActiveFocusChanged: if (activeFocus) Qt.callLater(function() { nameFieldInput.selectAll() })
      width: parent.width
      // A 44 px target, like every control in the panel.
      height: Math.max(Style.spacing.touchTarget, implicitHeight)
      placeholderText: nameFieldRoot.placeholderText
      text: nameFieldRoot.text
      Accessible.role: Accessible.EditableText
      Accessible.name: nameFieldRoot.placeholderText
      foreground: nameFieldRoot.foreground
      accent: nameFieldRoot.accent
      font.family: nameFieldRoot.fontFamily
      onTextChanged: {
        nameFieldRoot.text = text
        nameFieldRoot.textEdited(text)
      }

      // Arrow-key/Enter navigation over _matches -- mirrors
      // SearchableDropdown's own search-field-drives-a-result-list
      // shape (qs.Ui), just inline instead of in a floating popup.
      // Falls through (event left unaccepted) for anything not
      // explicitly handled here, e.g. Left/Right/Backspace edit the
      // text normally, and Tab moves to the next field via the
      // standard focus chain once PanelKeyCatcher is blocked.
      Keys.onPressed: function(event) {
        if (event.key === Qt.Key_Down) {
          if (nameFieldRoot._matches.length === 0) return
          nameFieldRoot.currentIndex = Math.min(nameFieldRoot.currentIndex + 1, nameFieldRoot._matches.length - 1)
          event.accepted = true
        } else if (event.key === Qt.Key_Up) {
          if (nameFieldRoot.currentIndex < 0) return
          nameFieldRoot.currentIndex -= 1
          event.accepted = true
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
          if (nameFieldRoot.currentIndex >= 0 && nameFieldRoot.currentIndex < nameFieldRoot._matches.length) {
            var opt = nameFieldRoot._matches[nameFieldRoot.currentIndex]
            nameFieldRoot.text = opt.name
            nameFieldRoot.optionSelected(opt)
            nameFieldRoot.currentIndex = -1
          } else {
            nameFieldRoot.advanceRequested()
          }
          event.accepted = true
        } else if (event.key === Qt.Key_Escape && nameFieldRoot.currentIndex >= 0) {
          nameFieldRoot.currentIndex = -1
          event.accepted = true
        }
      }
    }

    Column {
      width: parent.width
      visible: nameFieldRoot._showSuggestions
      spacing: Style.space(2)

      Repeater {
        model: nameFieldRoot._matches
        Rectangle {
          id: matchRow
          required property var modelData
          required property int index
          width: parent.width
          height: Math.max(Style.spacing.touchTarget, matchLabel.implicitHeight + Style.space(10))
          Accessible.role: Accessible.Button
          Accessible.name: "Use " + matchRow.modelData.name
          Accessible.onPressAction: {
            nameFieldRoot.text = matchRow.modelData.name
            nameFieldRoot.optionSelected(matchRow.modelData)
          }
          radius: Style.cornerRadius
          color: (matchMouse.containsMouse || index === nameFieldRoot.currentIndex)
            ? Style.hoverFillFor(nameFieldRoot.foreground, nameFieldRoot.accent) : "transparent"

          Behavior on color { ColorAnimation { duration: 120 } }

          Text {
            id: matchLabel
            textFormat: Text.PlainText
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.leftMargin: Style.space(8)
            anchors.rightMargin: Style.space(8)
            text: matchRow.modelData.name
            color: nameFieldRoot.foreground
            font.family: nameFieldRoot.fontFamily
            font.pixelSize: Style.font.body
            elide: Text.ElideRight
          }

          MouseArea {
            id: matchMouse
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onEntered: nameFieldRoot.currentIndex = matchRow.index
            onClicked: {
              nameFieldRoot.text = matchRow.modelData.name
              nameFieldRoot.optionSelected(matchRow.modelData)
            }
          }
        }
      }

      // Purely a hint, not a distinct action -- leaving the typed text
      // as it is already means "create new" once the form submits
      // (notch start --client-name/--project-name resolve-or-create),
      // so there's nothing this row needs to do beyond confirming
      // that's what'll happen.
      Text {
        visible: nameFieldRoot._showCreateHint
        textFormat: Text.PlainText
        leftPadding: Style.space(8)
        text: "+ Create “" + nameFieldRoot.text.trim() + "”"
        color: nameFieldRoot.accent
        font.family: nameFieldRoot.fontFamily
        font.pixelSize: Style.font.bodySmall
        font.italic: true
        elide: Text.ElideRight
        width: parent.width
      }
    }
  }
}
