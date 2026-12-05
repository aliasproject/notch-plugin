import QtQuick
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

// The panel's colours and sizes, in one place. BarWidget makes one and hands
// it to every tab body and control as `theme`, so nothing below the shell
// writes a literal colour or size.
//
// Sizes come from notch's design/tokens.json (github.com/aliasproject/notch):
// panel-width 440, panel-target 44, panel-hero-button 52, panel-focus 0.55,
// radius-panel 0. They're scaled with Style.space() like every shell size.
//
// Colours come from the shell's palette (Commons.Color: foreground,
// background, accent, urgent) and its Style alphas, the way the design boards
// derive them ("Everything is derived from foreground, background, accent and
// urgent"), plus the theme's green for the running state, which the palette
// doesn't carry.
QtObject {
  id: theme

  // From the bar (root.bar.foreground and fontFamily), so the panel follows
  // the bar's own text colour and font like every first-party popout.
  property color foreground: Commons.Color.foreground
  property string fontFamily: Style.font.family

  readonly property color background: Commons.Color.popups.background
  readonly property color accent: Commons.Color.accent
  readonly property color urgent: Commons.Color.urgent

  // ---------- sizes (tokens.json) ----------

  // size.panel-width: the popout's outer width.
  readonly property int panelWidth: Style.space(440)
  // size.panel-target: every control's minimum target. The shell's
  // Style.spacing.touchTarget is the same 44, floored at 44.
  readonly property int target: Math.max(Style.spacing.touchTarget, Style.space(44))
  // size.panel-hero-button: the hero's stop/resume button.
  readonly property int heroButton: Style.space(52)
  // The Reports tab's hours-by-day chart height and a client row's hours
  // bar, from the RdBarReports board (64 and 4). Not in tokens.json yet.
  readonly property int chartHeight: Style.space(64)
  readonly property int meterHeight: Style.spacing.sm
  // radius.panel: square, like the rest of the shell.
  readonly property int radius: 0

  // ---------- focus ring ----------

  // opacity.panel-focus: the focus ring is the foreground at 0.55 over the
  // background, 4.98:1 on Night City. The shell's own focus border
  // (Style.focusBorderAlpha, 0.25 by default) is 1.92:1, under WCAG 2.2's
  // 3:1 for a focus indicator. It belongs in aliasOS's Style.qml too; until
  // then the plugin sets it here. A theme that asks for a stronger ring
  // keeps it.
  //
  // The alpha is raised, for each theme at runtime, until the ring reaches
  // 3:1 against the background and against every fill a focused control
  // sits on: hover (a list's cursor row), selected (the running row, a
  // checked button), pressed and the primary button's accent fill
  // (Model.focusAlphaFor). It is drawn opaque, the ring's colour over the
  // background, so the fill under the border can't shift it.
  readonly property color _focusColor: Style.focusStateColor(foreground, accent, urgent)
  readonly property real focusAlpha: Model.focusAlphaFor(_focusColor, background, [
    { color: Style.hoverStateColor(foreground, accent, urgent), alpha: Style.hoverFillAlpha },
    { color: Style.selectedStateColor(foreground, accent, urgent), alpha: Style.selectedFillAlpha },
    { color: Style.pressedStateColor(foreground, accent, urgent), alpha: Style.pressedFillAlpha },
    { color: accent, alpha: accentFillAlpha }
  ], 3, Math.max(0.55, Style.focusBorderAlpha))
  readonly property var _focusMix: Model.over(_focusColor, focusAlpha, background)
  readonly property color focusRing: _focusMix ? Qt.rgba(_focusMix.r, _focusMix.g, _focusMix.b, 1) : _focusColor
  // Two pixels, so focus differs from a bordered control's 1 px rest border
  // in width as well as tone.
  readonly property int focusWidth: Math.max(2, Style.focusBorderWidth)
  // A gap in the background colour inside the ring (FocusRing.qml), so the
  // ring meets the background on both edges whatever the fill: a theme
  // whose fills no ring alpha clears, or a solid checked chip, still keeps
  // the ring's 3:1 against the background.
  readonly property int focusGap: 2

  // ---------- text ----------

  readonly property color text: foreground
  // Secondary text: what the boards call dim (#97A1A3 on Night City is the
  // foreground darkened 1.4x, as the panel already drew its meta lines).
  readonly property color dim: Qt.darker(foreground, 1.4)

  // ---------- fills and lines (Style's alphas) ----------

  // Control borders and rules: the shell's normal border (0.4), raised
  // where that's under 3:1 on the background (Aether's is 2.87:1 at 0.4).
  readonly property color line: Util.alpha(Style.normalStateColor(foreground, accent, urgent),
    Model.alphaFor(Style.normalStateColor(foreground, accent, urgent), background, 3, Style.normalBorderAlpha))
  readonly property color tile: Util.alpha(foreground, 0.06)
  readonly property color hoverFill: Style.hoverFillFor(foreground, accent, urgent)
  readonly property color pressedFill: Style.pressedFillFor(foreground, accent, urgent)
  readonly property color selectedFill: Style.selectedFillFor(foreground, accent, urgent)
  // Secondary text on a selected row (the running task's row): dim where
  // it passes 4.5:1 on that fill, else the full text colour (Aether's dim
  // on its selected row is 3.87:1).
  readonly property color dimOnSelected: Model.readable([dim, text],
    Model.over(Style.selectedStateColor(foreground, accent, urgent), Style.selectedFillAlpha, background), 4.5)
  // The primary button's fill (the hero's stop button).
  readonly property real accentFillAlpha: 0.16
  readonly property color accentFill: Util.alpha(accent, accentFillAlpha)
  readonly property real disabledOpacity: Style.disabledOpacity

  // ---------- status colours, checked for contrast ----------

  // Text in these colours must reach 4.5:1 on the panel. A theme whose
  // accent or green is too faint falls back to the foreground rather than
  // drawing text nobody can read (Model.readable).
  readonly property color accentText: Model.readable([accent, foreground], background, 4.5)
  readonly property color errorText: Model.readable([urgent, foreground], background, 4.5)

  // The theme's green, for "TRACKING", the running row and the bar dot.
  property string _themeGreen: ""
  // The raw green, for checking against another background (the bar's).
  readonly property string themeGreen: _themeGreen
  readonly property color success: Model.readable([_themeGreen, accent, foreground], background, 4.5)

  // Reloaded on each open (reloadTheme), since a theme switch replaces the
  // file without the shell telling plugins.
  property FileView _colorsFile: FileView {
    path: Commons.Color.currentThemePath + "/colors.toml"
    watchChanges: false
    printErrors: false
    onLoaded: theme._themeGreen = Model.parseThemeGreen(text())
    onLoadFailed: theme._themeGreen = ""
  }

  function reloadTheme() {
    _colorsFile.reload()
  }

  // ---------- type (Style's scale) ----------

  readonly property int fontCaption: Style.font.caption       // 10: caps labels, key hints
  readonly property int fontSmall: Style.font.bodySmall       // 11: meta lines, cost
  readonly property int fontBody: Style.font.body             // 12: rows, buttons, tabs
  readonly property int fontStat: Style.font.subtitle         // 13: stat values
  readonly property int fontTitle: Style.font.title           // 14: hero task
  readonly property int fontIcon: Style.font.iconLarge        // 18: control glyphs
  readonly property int fontHeroIcon: Style.font.display      // 24: hero glyph
  readonly property int fontDisplay: Style.font.displayLarge  // 28: hero clock
  readonly property real capsSpacing: 1.2
}
