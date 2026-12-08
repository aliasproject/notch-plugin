// Parsing/formatting helpers for notch's "-json" output (status, tasks,
// summary, entries, projects, clients), kept out of BarWidget.qml the same
// way every first-party panel (e.g. shell/plugins/panels/weather/Model.js)
// keeps its parsing separate from layout. The parsers fail closed to a safe default
// rather than throwing, since they run on whatever a Process happened to
// print (an unbuilt/old notch binary, a transient empty stdout on process
// spawn, etc).

.pragma library

function parseStatus(raw) {
  var fallback = {
    text: "", tooltip: "No timer running", class: "idle",
    task: "", notes: "", startTime: "", projectId: 0, projectName: "", clientName: "", entryId: 0
  }
  if (!raw) return fallback
  try {
    var parsed = JSON.parse(raw)
    return {
      text: typeof parsed.text === "string" ? parsed.text : "",
      tooltip: typeof parsed.tooltip === "string" ? parsed.tooltip : fallback.tooltip,
      class: typeof parsed.class === "string" ? parsed.class : "idle",
      task: typeof parsed.task === "string" ? parsed.task : "",
      notes: typeof parsed.notes === "string" ? parsed.notes : "",
      startTime: typeof parsed.startTime === "string" ? parsed.startTime : "",
      projectId: typeof parsed.projectId === "number" ? parsed.projectId : 0,
      projectName: typeof parsed.projectName === "string" ? parsed.projectName : "",
      clientName: typeof parsed.clientName === "string" ? parsed.clientName : "",
      entryId: typeof parsed.entryId === "number" ? parsed.entryId : 0
    }
  } catch (e) {
    return fallback
  }
}

// "notch projects -json" -- every project, for the "add a timer" picker
// (which needs to offer projects that have no recent-task history yet,
// unlike the recency-ordered list "notch tasks -json" drives).
function parseProjects(raw) {
  if (!raw) return []
  try {
    var parsed = JSON.parse(raw)
    if (!Array.isArray(parsed)) return []
    return parsed.filter(function(p) {
      return p && typeof p.id === "number" && typeof p.name === "string"
    })
  } catch (e) {
    return []
  }
}

// "notch clients -json" -- for the Add Timer form's client picker, which
// narrows the project picker to that client's own projects (see notch's
// TUI: task, then client, then project).
function parseClients(raw) {
  if (!raw) return []
  try {
    var parsed = JSON.parse(raw)
    if (!Array.isArray(parsed)) return []
    return parsed.filter(function(c) {
      return c && typeof c.id === "number" && typeof c.name === "string"
    })
  } catch (e) {
    return []
  }
}

function parseTasks(raw) {
  if (!raw) return []
  try {
    var parsed = JSON.parse(raw)
    if (!Array.isArray(parsed)) return []
    return parsed.filter(function(t) {
      return t && typeof t.projectId === "number" && typeof t.projectName === "string"
    })
  } catch (e) {
    return []
  }
}

// "notch summary -json" -- today's and this week's finished-entry totals.
// null (not zeros) when unavailable, e.g. a notch older than the summary
// command: that falls through to launching the TUI, which fails with no
// TTY and prints nothing on stdout, and the popout hides the stats strip
// rather than showing a misleading 0:00:00. v0.11.0 adds money
// (earnedToday, earnedWeek, unbilled, outstanding); hasMoney says whether
// this notch sent it, so the unbilled tile hides on v0.10.
function parseSummary(raw) {
  if (!raw) return null
  try {
    var parsed = JSON.parse(raw)
    if (!parsed || typeof parsed.todaySeconds !== "number" || typeof parsed.weekSeconds !== "number") return null
    var num = function(v) { return typeof v === "number" && isFinite(v) ? v : 0 }
    return {
      todaySeconds: parsed.todaySeconds,
      weekSeconds: parsed.weekSeconds,
      hasMoney: typeof parsed.unbilled === "number",
      earnedToday: num(parsed.earnedToday),
      earnedWeek: num(parsed.earnedWeek),
      unbilled: num(parsed.unbilled),
      outstanding: num(parsed.outstanding)
    }
  } catch (e) {
    return null
  }
}

// ---------- Version gating ----------
//
// An unknown subcommand on an old notch falls through to the TUI, which
// exits 1 with no TTY and prints nothing. So the panel asks "notch version
// -json" once (v0.9.0 and later answer it) and hides what this notch can't
// do, instead of running a command that fails.

// "notch version -json" ({"version":"0.11.0",...}) or the plain line
// ("notch v0.11.0 (...) linux/amd64"). Returns {major, minor, patch, dev}
// or null when it can't tell (no output: a notch older than v0.9.0, or no
// notch at all). A local build reports "dev" and is treated as the newest.
function parseVersion(raw) {
  var text = String(raw || "").trim()
  if (text === "") return null
  var v = text
  try {
    var parsed = JSON.parse(text)
    if (parsed && typeof parsed.version === "string") v = parsed.version
    else return null
  } catch (e) {
    var m = text.match(/^notch\s+(\S+)/)
    if (!m) return null
    v = m[1]
  }
  if (v === "dev") return { major: 0, minor: 0, patch: 0, dev: true }
  var mv = String(v).match(/^v?(\d+)\.(\d+)\.(\d+)/)
  if (!mv) return null
  return { major: parseInt(mv[1], 10), minor: parseInt(mv[2], 10), patch: parseInt(mv[3], 10), dev: false }
}

// Whether version (from parseVersion) is at least "x.y.z". A dev build is;
// an unknown one (null) isn't.
function versionAtLeast(version, min) {
  if (!version) return false
  if (version.dev) return true
  var m = String(min).match(/^v?(\d+)\.(\d+)\.(\d+)/)
  if (!m) return false
  var want = [parseInt(m[1], 10), parseInt(m[2], 10), parseInt(m[3], 10)]
  var have = [version.major, version.minor, version.patch]
  for (var i = 0; i < 3; i++) {
    if (have[i] !== want[i]) return have[i] > want[i]
  }
  return true
}

// What the panel may call on this notch. Every flag names the CLI it
// unlocks, so a tab body can gate a control on exactly what it runs.
//   v0.10.0: summary, entries --project/--task, delete, edit --from-*
//            and --start/--end on an entry.
//   v0.11.0: money in summary and clients/projects -json, report,
//            entries --from/--to, clients/projects add/edit/delete,
//            edit --invoiced/--paid, start --start/--end and @placement.
function features(version) {
  var v10 = versionAtLeast(version, "0.10.0")
  var v11 = versionAtLeast(version, "0.11.0")
  return {
    summary: v10,
    sessions: v10,
    delete: v10,
    editTask: v10,
    money: v11,
    report: v11,
    entriesRange: v11,
    catalog: v11,
    billing: v11,
    logPast: v11,
    placement: v11
  }
}

// ---------- Money ----------

// A client's hourly rate from "notch clients -json" (v0.11.0), matched by
// name the way status reports it (client names are unique). 0 when the
// client isn't there or has no rate.
function clientRate(clients, clientName) {
  var name = String(clientName || "")
  if (!name || !clients) return 0
  for (var i = 0; i < clients.length; i++) {
    var c = clients[i]
    if (c && c.name === name) return typeof c.hourlyRate === "number" && isFinite(c.hourlyRate) ? c.hourlyRate : 0
  }
  return 0
}

// Seconds at an hourly rate, rounded to cents once, as notch does.
function earnedFor(seconds, rate) {
  var s = Number(seconds) || 0
  var r = Number(rate) || 0
  if (s <= 0 || r <= 0) return 0
  return Math.round(s / 3600 * r * 100) / 100
}

// "$1,057.50". notch has no currency setting; the TUI writes dollars too.
function formatMoney(amount) {
  var n = Number(amount)
  if (!isFinite(n)) n = 0
  var neg = n < 0
  var cents = Math.round(Math.abs(n) * 100)
  var whole = Math.floor(cents / 100)
  var frac = cents % 100
  var digits = String(whole).replace(/\B(?=(\d{3})+(?!\d))/g, ",")
  return (neg ? "-$" : "$") + digits + "." + (frac < 10 ? "0" : "") + frac
}

// ---------- Compact money ----------

// The TUI's rules for an amount in a tight spot (notch
// internal/ui/views/money.go), so the panel shows amounts as the Clients
// and Reports tabs there do: never cut an amount; try "$123,456.78", then
// without the cents, "$123,457", then compact, "$123k" or "$1.2M". fits(s)
// says whether s fits (a TextMetrics width check in QML).
function wholeMoney(amount) {
  return formatMoney(Math.round(Number(amount) || 0)).replace(/\.00$/, "")
}

// "$950", "$124k", "$1.2M", "$12M".
function compactMoney(amount) {
  var x = Number(amount)
  if (!isFinite(x)) x = 0
  var sign = ""
  if (x < 0) { sign = "-"; x = -x }
  if (Math.round(x) < 1000) return sign + "$" + x.toFixed(0)
  if (Math.round(x / 1000) < 1000) return sign + "$" + (x / 1000).toFixed(0) + "k"
  if (x < 9.95e6) return sign + "$" + (x / 1e6).toFixed(1).replace(/\.0$/, "") + "M"
  return sign + "$" + (x / 1e6).toFixed(0) + "M"
}

function fitMoney(amount, fits) {
  var tries = [formatMoney(amount), wholeMoney(amount)]
  for (var i = 0; i < tries.length; i++) if (!fits || fits(tries[i])) return tries[i]
  return compactMoney(amount)
}

// "$120/h", "$92.50/h".
function formatRate(rate) {
  return formatMoney(rate).replace(/\.00$/, "") + "/h"
}

function fitRate(rate, fits) {
  var tries = [formatRate(rate), wholeMoney(rate) + "/h"]
  for (var i = 0; i < tries.length; i++) if (!fits || fits(tries[i])) return tries[i]
  return compactMoney(rate) + "/h"
}

// ---------- Colour ----------

// The theme's green (colors.toml's "green" or "color2"), for the running
// state. The shell's palette has no green, so the panel reads the theme
// file itself. "" when there's none.
function parseThemeGreen(raw) {
  var lines = String(raw || "").split("\n")
  var named = {}
  for (var i = 0; i < lines.length; i++) {
    var m = lines[i].match(/^\s*([A-Za-z0-9_-]+)\s*=\s*["']?(#[0-9A-Fa-f]{6})/)
    if (m) named[m[1]] = m[2]
  }
  return named.green || named.color2 || ""
}

function _channels(c) {
  if (typeof c === "string") {
    var m = c.match(/^#?([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})([0-9A-Fa-f]{2})$/)
    if (!m) return null
    return { r: parseInt(m[1], 16) / 255, g: parseInt(m[2], 16) / 255, b: parseInt(m[3], 16) / 255 }
  }
  if (c && typeof c.r === "number") return { r: c.r, g: c.g, b: c.b }
  return null
}

function _lin(v) {
  return v <= 0.04045 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4)
}

// WCAG 2.x relative luminance of "#rrggbb" or a QML color ({r,g,b} 0..1).
function luminance(c) {
  var ch = _channels(c)
  if (!ch) return 0
  return 0.2126 * _lin(ch.r) + 0.7152 * _lin(ch.g) + 0.0722 * _lin(ch.b)
}

function contrastRatio(a, b) {
  var la = luminance(a)
  var lb = luminance(b)
  var hi = Math.max(la, lb)
  var lo = Math.min(la, lb)
  return (hi + 0.05) / (lo + 0.05)
}

// fg at alpha over an opaque bg, as {r,g,b} 0..1 -- what a translucent
// fill or ring actually shows, for measuring its contrast. Rounded to 8
// bits a channel, as the screen draws it (#D4E2E4 at 0.55 over #0A0C10 is
// #798285, the ring on the design boards).
function over(fg, alpha, bg) {
  var f = _channels(fg)
  var b = _channels(bg)
  if (!f || !b) return null
  var a = Math.max(0, Math.min(1, Number(alpha)))
  var mix = function(x, y) { return Math.round((x * a + y * (1 - a)) * 255) / 255 }
  return { r: mix(f.r, b.r), g: mix(f.g, b.g), b: mix(f.b, b.b) }
}

// The first candidate colour that reaches min contrast on bg, else the
// last one (the caller's safe fallback, normally the foreground). Keeps a
// theme whose green or accent is too faint from drawing unreadable text.
function readable(candidates, bg, min) {
  for (var i = 0; i < candidates.length; i++) {
    var c = candidates[i]
    if (_channels(c) && contrastRatio(c, bg) >= min) return c
  }
  return candidates[candidates.length - 1]
}

// Quick-add's live filter over the recent-timers list: a case-insensitive
// substring match on task, project, or client, so typing a name you've
// used before surfaces the existing row to restart instead of creating a
// duplicate on Uncategorized.
function filterTasks(tasks, query) {
  var q = String(query || "").trim().toLowerCase()
  if (q === "") return tasks
  return tasks.filter(function(t) {
    return (t.task || "").toLowerCase().indexOf(q) !== -1
      || (t.projectName || "").toLowerCase().indexOf(q) !== -1
      || (t.clientName || "").toLowerCase().indexOf(q) !== -1
  })
}

// Local midnight today / on this week's Monday, in ms -- the same
// boundaries notch's status.StartOfDay/StartOfWeek use, so the running
// entry's live contribution is clipped exactly where the finished-entry
// totals from "notch summary" are.
function startOfDayMs(nowMs) {
  var d = new Date(nowMs)
  d.setHours(0, 0, 0, 0)
  return d.getTime()
}

// Midnight of the calendar day after dayStartMs. By date, not +24h, so a
// DST change that night doesn't shift it an hour.
function nextDayStartMs(dayStartMs) {
  var d = new Date(dayStartMs)
  d.setDate(d.getDate() + 1)
  d.setHours(0, 0, 0, 0)
  return d.getTime()
}

function startOfWeekMs(nowMs) {
  var d = new Date(startOfDayMs(nowMs))
  var weekday = d.getDay() === 0 ? 7 : d.getDay()
  d.setDate(d.getDate() - (weekday - 1))
  return d.getTime()
}

// Identity of one recent-timers row: notch groups entries by exact
// (project, task), so that pair is the key everywhere -- pinning, stable
// ordering, and which row is expanded. NUL can't appear in either part.
function taskKey(t) {
  return t.projectId + "\u0000" + t.task
}

// "notch entries -json" -- one task's sessions, newest first.
function parseEntries(raw) {
  if (!raw) return []
  try {
    var parsed = JSON.parse(raw)
    if (!Array.isArray(parsed)) return []
    return parsed.filter(function(e) {
      return e && typeof e.id === "number" && typeof e.startTime === "string"
    })
  } catch (e) {
    return []
  }
}

var _weekdays = ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"]
var _months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

function _clock(d) {
  var h = d.getHours() % 12 || 12
  var m = d.getMinutes()
  return h + ":" + (m < 10 ? "0" : "") + m
}

function _meridiem(d) {
  return d.getHours() < 12 ? "AM" : "PM"
}

// A session's "when": "Today 9:00–9:40 AM", "Yesterday 4:50 PM–12:10 AM",
// "Mon Sep 22 9:00–9:40 AM", or "Today 9:00 AM–now" while running. The
// meridiem is written once when both ends share it.
function formatSessionLabel(startIso, endIso, nowMs) {
  var start = new Date(startIso)
  if (isNaN(start.getTime())) return ""
  var dayMs = startOfDayMs(start.getTime())
  var todayMs = startOfDayMs(nowMs)
  var day
  if (dayMs === todayMs) day = "Today"
  else if (dayMs === startOfDayMs(todayMs - 1)) day = "Yesterday"
  else day = _weekdays[start.getDay()] + " " + _months[start.getMonth()] + " " + start.getDate()

  if (!endIso) return day + " " + _clock(start) + " " + _meridiem(start) + "–now"
  var end = new Date(endIso)
  if (isNaN(end.getTime())) return day + " " + _clock(start) + " " + _meridiem(start)
  if (_meridiem(start) === _meridiem(end))
    return day + " " + _clock(start) + "–" + _clock(end) + " " + _meridiem(end)
  return day + " " + _clock(start) + " " + _meridiem(start) + "–" + _clock(end) + " " + _meridiem(end)
}

// A session's start or end as typed into the edit form: "9", "9:05",
// "905", "9:05pm", "9:05 PM", "21:05". Returns ms on the local day that
// dayStartMs begins, or NaN if unreadable. Without am/pm, an hour of 1-11
// keeps the AM/PM of meridiemFromMs (the time the field was pre-filled
// with), so retyping "2:00 PM" as "2:15" stays in the afternoon; with no
// meridiemFromMs it's taken as written ("9" is 9 AM). A bare 12 is noon,
// unless the field was pre-filled with a 12 AM time (12:40 AM retyped as
// "12:30" stays just after midnight). 0 and 13-23 are always 24-hour.
function parseClockTime(text, dayStartMs, meridiemFromMs) {
  var m = String(text || "").trim().toLowerCase().match(/^(\d{1,2})(?::?(\d{2}))?\s*(a|am|p|pm)?$/)
  if (!m) return NaN
  var h = parseInt(m[1], 10)
  var min = m[2] ? parseInt(m[2], 10) : 0
  var ampm = m[3] ? m[3][0] : ""
  if (min > 59) return NaN
  if (ampm) {
    if (h < 1 || h > 12) return NaN
    if (h === 12) h = 0
    if (ampm === "p") h += 12
  } else if (h > 23) {
    return NaN
  } else if (meridiemFromMs !== undefined && !isNaN(meridiemFromMs)) {
    var hintHour = new Date(meridiemFromMs).getHours()
    if (h >= 1 && h <= 11 && hintHour >= 12) h += 12
    else if (h === 12 && hintHour === 0) h = 0
  }
  var d = new Date(dayStartMs)
  d.setHours(h, min, 0, 0)
  return d.getTime()
}

// "9:05 AM" -- how the edit form pre-fills a session's times.
function formatClockTime(ms) {
  var d = new Date(ms)
  return _clock(d) + " " + _meridiem(d)
}

// RFC3339 without milliseconds, for "notch edit --start/--end".
function toRfc3339(ms) {
  return new Date(ms).toISOString().replace(/\.\d{3}Z$/, "Z")
}

// A task row's billing summary from "tasks -json"'s counts: "" when none
// is invoiced, "paid"/"invoiced" when all are, else "2/3 invoiced" (paid
// counts as invoiced -- notch only allows paid on an invoiced entry).
function billingLabel(t) {
  var n = t.entryCount || 0
  var inv = t.invoicedCount || 0
  var paid = t.paidCount || 0
  if (n === 0 || inv === 0) return ""
  if (paid === n) return "paid"
  if (inv === n) return "invoiced"
  return inv + "/" + n + " invoiced"
}

// Re-applies a fresh "notch tasks -json" response onto the currently
// displayed row order instead of just replacing it outright. The server
// always sorts by most-recent-use, so a plain replace reshuffles the whole
// list -- including rows that didn't change at all -- every time a
// start/stop refresh lands while the popout is open (starting or stopping
// a task changes exactly its own recency, which is enough to move it,
// which shifts every row after it). This keeps each row's position fixed
// once shown, refreshing only its data in place; rows the server dropped
// (aged out of its own limit) are simply left off, and any row the server
// reports that wasn't already on screen is appended at the end. Call this
// for refreshes that happen *while already open* -- use the raw parsed
// list instead (a real re-sort) when the popout freshly opens, so it's
// still accurate whenever you deliberately go look at it.
function reorderTasksInPlace(previous, incoming) {
  var key = taskKey
  var incomingByKey = {}
  for (var i = 0; i < incoming.length; i++) incomingByKey[key(incoming[i])] = incoming[i]

  var seen = {}
  var merged = []
  for (var j = 0; j < previous.length; j++) {
    var k = key(previous[j])
    if (incomingByKey.hasOwnProperty(k)) {
      merged.push(incomingByKey[k])
      seen[k] = true
    }
  }
  for (var m = 0; m < incoming.length; m++) {
    var k2 = key(incoming[m])
    if (!seen[k2]) merged.push(incoming[m])
  }
  return merged
}

// After a whole-task edit (rename and/or move to another client/project)
// the row comes back from "notch tasks" under a different taskKey, which
// reorderTasksInPlace would treat as a brand-new row and append at the
// bottom. This swaps the edited row's old entry in `previous` for its new
// one in `incoming`, so the stable merge keeps it where it was. The new
// row is the incoming one that wasn't already shown, with the new task
// name, in the same project when the task wasn't moved, or under the
// project (and client, if one was given) it was moved to. If there's none
// (the edit merged into a task already on screen) the old row is just
// dropped and the merged-into row keeps its place.
// `rename` is {oldKey, newTask, projectId, projectName, clientName}.
// Returns {previous, newKey}; newKey is "" when there's nothing to follow.
function applyTaskRename(previous, incoming, rename) {
  var shown = {}
  for (var i = 0; i < previous.length; i++) shown[taskKey(previous[i])] = true
  var same = function(a, b) { return String(a || "").toLowerCase() === String(b || "").toLowerCase() }
  var landed = function(t) {
    if (rename.projectId > 0) return t.projectId === rename.projectId
    return same(t.projectName, rename.projectName)
      && (rename.clientName === "" || same(t.clientName, rename.clientName))
  }
  var replacement = null
  for (var j = 0; j < incoming.length; j++) {
    var t = incoming[j]
    if (t.task === rename.newTask && !shown[taskKey(t)] && landed(t)) {
      replacement = t
      break
    }
  }
  var out = []
  for (var k = 0; k < previous.length; k++) {
    if (taskKey(previous[k]) === rename.oldKey) {
      if (replacement) out.push(replacement)
    } else {
      out.push(previous[k])
    }
  }
  return { previous: out, newKey: replacement ? taskKey(replacement) : "" }
}

// "H:MM:SS", matching notch's own model.FormatDuration so the bar/popout
// never disagrees with the TUI's own formatting.
function formatSeconds(totalSeconds) {
  var s = Math.max(0, Math.floor(Number(totalSeconds) || 0))
  var h = Math.floor(s / 3600)
  var m = Math.floor((s % 3600) / 60)
  var sec = s % 60
  return h + ":" + (m < 10 ? "0" : "") + m + ":" + (sec < 10 ? "0" : "") + sec
}

// The least alpha, from `from` up in steps of 0.05, at which fg over bg
// reaches min contrast against bg; 1 if none does. Keeps a translucent
// line (a control border, the focus ring) at the shell's alpha where that
// passes, and strengthens it on a theme where it wouldn't.
function alphaFor(fg, bg, min, from) {
  var a = Math.max(0, Math.min(1, Number(from) || 0))
  for (; a < 1; a = Math.round((a + 0.05) * 100) / 100) {
    var mixed = over(fg, a, bg)
    if (mixed && contrastRatio(mixed, bg) >= min) return a
  }
  return 1
}

// The focus ring's alpha: the lowest, from `from` up in 0.05 steps, at
// which the ring (ring at alpha over bg) reaches min contrast against bg
// and against every fill a focused control can sit on. fills is a list of
// {color, alpha}, each drawn over bg (the hover, selected, pressed and
// primary fills). Where no alpha clears them all, 1: the strongest ring,
// and the gap ring in the background colour that NotchButton draws inside
// it keeps the ring itself against the background (3:1 from alphaFor).
function focusAlphaFor(ring, bg, fills, min, from) {
  var a = Math.max(0, Math.min(1, Number(from) || 0))
  var under = (fills || []).map(function(f) { return over(f.color, f.alpha, bg) })
  for (;; a = Math.min(1, Math.round((a + 0.05) * 100) / 100)) {
    var mixed = over(ring, a, bg)
    var ok = mixed && contrastRatio(mixed, bg) >= min
    for (var i = 0; ok && i < under.length; i++)
      ok = under[i] !== null && contrastRatio(mixed, under[i]) >= min
    if (ok || a >= 1) return a
  }
}

// ---------- Focus order ----------

// Tab and Shift+Tab through the panel's controls. `available` is one flag
// per focus stop, in visual order; `current` is the stop holding focus, or
// -1 for none (focus on the panel itself). Returns the next available stop
// in `direction` (1 or -1), or -1 past the last (or before the first): the
// shell then hands Tab on to the bar's next panel, as it did before the
// panel had controls on the Tab path. From none, Tab goes to the first
// stop and Shift+Tab to the last.
function nextFocusStop(available, current, direction) {
  var n = available ? available.length : 0
  var step = direction < 0 ? -1 : 1
  var i = current < 0 || current >= n ? (step > 0 ? -1 : n) : current
  for (i += step; i >= 0 && i < n; i += step) {
    if (available[i]) return i
  }
  return -1
}

// ---------- Timers tab ----------

// "2026-12-05": a local calendar date, as `notch entries --from/--to` and
// the range chips use.
function localDate(ms) {
  var d = new Date(ms)
  var m = d.getMonth() + 1
  var day = d.getDate()
  return d.getFullYear() + "-" + (m < 10 ? "0" : "") + m + "-" + (day < 10 ? "0" : "") + day
}

// A typed "YYYY-MM-DD" (Custom's From and To), as itself when it's a real
// date, else "". "" stays "" (an open side).
function parseDate(text) {
  var m = String(text || "").trim().match(/^(\d{4})-(\d{1,2})-(\d{1,2})$/)
  if (!m) return ""
  var y = parseInt(m[1], 10), mo = parseInt(m[2], 10), d = parseInt(m[3], 10)
  var dt = new Date(y, mo - 1, d)
  if (dt.getFullYear() !== y || dt.getMonth() !== mo - 1 || dt.getDate() !== d) return ""
  return localDate(dt.getTime())
}

// The Timers range chips, in order, with the key each has in the TUI.
var timerRanges = [
  { id: "today", label: "Today", key: "t" },
  { id: "week", label: "Week", key: "w" },
  { id: "month", label: "Month", key: "m" },
  { id: "all", label: "All", key: "a" },
  { id: "custom", label: "Custom", key: "f" }
]

// A preset's {from, to} on nowMs's clock, the TUI's rules: Today is today,
// Week is Monday to today, Month the 1st to today, All open on both sides.
// Custom keeps what was typed (customFrom, customTo; "" for an open side).
function rangeDates(id, nowMs, customFrom, customTo) {
  var today = localDate(nowMs)
  if (id === "today") return { from: today, to: today }
  if (id === "week") return { from: localDate(startOfWeekMs(nowMs)), to: today }
  if (id === "month") return { from: today.slice(0, 8) + "01", to: today }
  if (id === "custom") return { from: customFrom || "", to: customTo || "" }
  return { from: "", to: "" }
}

// `notch entries` for a range, newest first.
function entriesCommand(range) {
  var cmd = ["notch", "entries", "-json"]
  if (range.from) cmd.push("--from", range.from)
  if (range.to) cmd.push("--to", range.to)
  return cmd
}

// A day group's heading: "TODAY", "YESTERDAY", "MON NOV 30" (the TUI's
// friendly day, in the board's caps).
function dayHeading(dayMs, nowMs) {
  var today = startOfDayMs(nowMs)
  if (dayMs === today) return "TODAY"
  if (dayMs === startOfDayMs(today - 1)) return "YESTERDAY"
  var d = new Date(dayMs)
  return (_weekdays[d.getDay()] + " " + _months[d.getMonth()] + " " + d.getDate()).toUpperCase()
}

// The list: entries (newest first, as `notch entries` gives them) grouped
// by the local day each started on, and within a day by task, so a task
// worked on twice that day is one row with two sessions. Days and rows
// keep the newest-first order. Seconds and earnings here are finished
// entries' only; a row or day with the running entry adds its live time
// itself (runningEntry), so the list can tick without regrouping.
//
//   [{key, dayMs, seconds, earned, hasRate, runningEntry,
//     rows: [{key, dayMs, projectId, projectName, clientName, task,
//             entries, seconds, earned, runningEntry}]}]
function groupEntries(entries) {
  var days = []
  var dayIndex = {}
  for (var i = 0; i < entries.length; i++) {
    var e = entries[i]
    var startMs = Date.parse(e.startTime)
    if (isNaN(startMs)) continue
    var dayMs = startOfDayMs(startMs)
    var day = dayIndex[dayMs]
    if (!day) {
      day = { key: String(dayMs), dayMs: dayMs, seconds: 0, earned: 0, hasRate: false, runningEntry: null, rows: [], _rows: {} }
      dayIndex[dayMs] = day
      days.push(day)
    }
    var k = taskKey(e)
    var row = day._rows[k]
    if (!row) {
      row = { key: dayMs + "\u0000" + k, dayMs: dayMs, projectId: e.projectId, projectName: e.projectName || "",
        clientName: e.clientName || "", task: e.task || "", entries: [], seconds: 0, earned: 0, runningEntry: null }
      day._rows[k] = row
      day.rows.push(row)
    }
    row.entries.push(e)
    if ((Number(e.hourlyRate) || 0) > 0) day.hasRate = true
    if (!e.endTime) {
      row.runningEntry = e
      day.runningEntry = e
      continue
    }
    var secs = Number(e.durationSeconds) || 0
    var earned = Number(e.earned) || 0
    row.seconds += secs
    row.earned += earned
    day.seconds += secs
    day.earned += earned
  }
  for (var j = 0; j < days.length; j++) {
    delete days[j]._rows
    days[j].earned = Math.round(days[j].earned * 100) / 100
    for (var r = 0; r < days[j].rows.length; r++)
      days[j].rows[r].earned = Math.round(days[j].rows[r].earned * 100) / 100
  }
  return days
}

// The running entry's seconds counted on its start day: from its start to
// nowMs. Its whole run counts on the day it started, as `notch entries`
// and the TUI's list count it.
function runningSeconds(entry, nowMs) {
  if (!entry) return 0
  var startMs = Date.parse(entry.startTime)
  if (isNaN(startMs)) return 0
  return Math.max(0, Math.floor((nowMs - startMs) / 1000))
}

// A day heading's subtotal, "4:13:46 · $520.03", or "1:00:00 · —" when no
// entry that day has a rate (the TUI's rule).
function daySubtotal(seconds, earned, hasRate) {
  return formatSeconds(seconds) + " · " + (hasRate ? formatMoney(earned) : "—")
}

// A row's status, as a glyph and a word so colour is never the only sign
// (the TUI's ○ unbilled, ◐ invoiced, ● paid, ▶ running): running when one
// of its sessions runs; otherwise the least-billed of its sessions, so a
// row reads Paid only when every session is paid.
function rowStatus(entries) {
  var running = false, unbilled = false, invoiced = false
  for (var i = 0; i < entries.length; i++) {
    var e = entries[i]
    if (!e.endTime) running = true
    else if (!e.invoiced) unbilled = true
    else if (!e.paid) invoiced = true
  }
  if (running) return { kind: "running", text: "▶ Running" }
  if (unbilled) return { kind: "unbilled", text: "○ Unbilled" }
  if (invoiced) return { kind: "invoiced", text: "◐ Invoiced" }
  return { kind: "paid", text: "● Paid" }
}

function entryStatus(e) {
  return rowStatus([e])
}

// A recent task's status (quick add's matches), from `tasks -json`'s
// counts of its finished entries, by the same least-billed rule.
function taskStatus(t) {
  var n = t.entryCount || 0
  if (n > 0 && (t.paidCount || 0) === n) return { kind: "paid", text: "● Paid" }
  if (n > 0 && (t.invoicedCount || 0) === n) return { kind: "invoiced", text: "◐ Invoiced" }
  return { kind: "unbilled", text: "○ Unbilled" }
}

// i and p on a row or a session: the `notch edit` flags that toggle its
// finished entries, and their ids. Invoiced turns on unless every one is
// already invoiced (off clears paid too); paid likewise, and turning paid on
// invoices as well (notch pays only an invoiced entry). A running entry
// can't be billed, so it's left out; null when nothing is left.
function billingToggle(entries, which) {
  var done = entries.filter(function(e) { return !!e.endTime })
  if (done.length === 0) return null
  var ids = done.map(function(e) { return e.id })
  if (which === "invoiced") {
    var allInvoiced = done.every(function(e) { return e.invoiced })
    return { ids: ids, flags: [allInvoiced ? "--invoiced=false" : "--invoiced=true"], on: !allInvoiced }
  }
  var allPaid = done.every(function(e) { return e.paid })
  return { ids: ids, flags: allPaid ? ["--paid=false"] : ["--invoiced=true", "--paid=true"], on: !allPaid }
}

// One notch write over several entries: `notch <verb> --id <n> <flags>`
// for each id. One id is a plain notch argv; more run in one sh, which
// stops at the first that fails. The ids and fixed flags are passed as
// arguments, never written into the script.
function eachEntryCommand(verb, ids, flags) {
  flags = flags || []
  if (ids.length === 1) return ["notch", verb, "--id", String(ids[0])].concat(flags)
  var script = 'verb=$1; nflags=$2; shift 2; i=0; flags=""; '
    + 'while [ "$i" -lt "$nflags" ]; do flags="$flags $1"; shift; i=$((i+1)); done; '
    + 'for id in "$@"; do notch "$verb" --id "$id" $flags || exit 1; done'
  return ["sh", "-c", script, "sh", verb, String(flags.length)].concat(flags, ids.map(String))
}

// Quick add's text split into the task and where it goes, as notch's
// internal/quickadd reads it for `start --task`: the last "@" that starts
// a word and is followed by a name begins the placement, "client" or
// "client/project". An "@" inside a word (bob@example.com) or before a
// space stays in the task.
function parseQuickAdd(text) {
  var s = String(text || "")
  var at = -1
  for (var i = s.lastIndexOf("@"); i >= 0; i = i > 0 ? s.lastIndexOf("@", i - 1) : -1) {
    var before = s.slice(0, i)
    var after = s.slice(i + 1)
    var startsWord = before === "" || /\s$/.test(before)
    if (startsWord && after !== "" && after[0] !== "/" && !/^\s/.test(after)) { at = i; break }
  }
  if (at < 0) return { task: s.trim(), client: "", project: "" }
  var rest = s.slice(at + 1)
  var slash = rest.indexOf("/")
  var client = slash < 0 ? rest : rest.slice(0, slash)
  var project = slash < 0 ? "" : rest.slice(slash + 1)
  return { task: s.slice(0, at).trim(), client: client.trim(), project: project.replace(/^[\s\/]+|[\s\/]+$/g, "") }
}

// The quick-add hint under the matches: what Enter will do with the text.
// "↵ start “Pric” as a new task · add @client/project to place it", or, with a
// placement, where it goes ("in Harbor & Pine › Website rebuild"; a
// client alone files it under a project of the client's name, as notch
// does). placement is false on a notch without `@client/project`.
function quickAddHint(text, placement) {
  if (!placement) {
    var plain = String(text || "").trim()
    return plain === "" ? "" : "↵ start “" + plain + "” as a new task"
  }
  var q = parseQuickAdd(text)
  if (q.client === "") return q.task === "" ? "" : "↵ start “" + q.task + "” as a new task · add @client/project to place it"
  var where = q.client + " › " + (q.project !== "" ? q.project : q.client)
  return "↵ start “" + (q.task !== "" ? q.task : where) + "” in " + where
}

// ---------- Tabs ----------

// The panel's tabs, in order, with the number key that opens each. The
// shell draws the tab row from this; each id has a matching *Tab.qml.
var tabs = [
  { id: "timers", label: "Timers", key: "1" },
  { id: "clients", label: "Clients", key: "2" },
  { id: "reports", label: "Reports", key: "3" }
]

// Index into tabs for a typed key ("1", "2", "3"), or -1.
function tabIndexForKey(text) {
  for (var i = 0; i < tabs.length; i++) {
    if (tabs[i].key === text) return i
  }
  return -1
}

// ---------- Reports tab ----------

// The Reports tab's range chips: notch report's --range presets, which
// notch works out from its clock on each run, then a custom range. The
// RdBarReports board has these five; "all" stays a CLI and TUI preset.
var reportPresets = [
  { id: "today", label: "Today", key: "t" },
  { id: "week", label: "Week", key: "w" },
  { id: "month", label: "Month", key: "m" },
  { id: "year", label: "Year", key: "y" },
  { id: "custom", label: "Custom", key: "f" }
]

// "notch report -json", or null when it isn't JSON (an older notch, or
// an error). Every number defaults to 0 and every list to [], so the tab
// never draws "undefined".
function parseReport(raw) {
  var o
  try { o = JSON.parse(String(raw || "")) } catch (e) { return null }
  if (!o || typeof o !== "object" || Array.isArray(o)) return null
  var num = function(v) { var n = Number(v); return isFinite(n) ? n : 0 }
  var counts = function(c) {
    return {
      seconds: num(c.seconds), entries: num(c.entries), invoiced: num(c.invoiced),
      paid: num(c.paid), earned: num(c.earned)
    }
  }
  var out = counts(o)
  out.from = typeof o.from === "string" ? o.from : ""
  out.to = typeof o.to === "string" ? o.to : ""
  out.averageRate = num(o.averageRate)
  out.outstanding = num(o.outstanding)
  out.unbilled = num(o.unbilled)
  out.unbilledEntries = num(o.unbilledEntries)
  out.days = (Array.isArray(o.days) ? o.days : []).filter(function(d) {
    return d && typeof d.date === "string"
  }).map(function(d) { return { date: d.date, seconds: num(d.seconds) } })
  out.clients = (Array.isArray(o.clients) ? o.clients : []).filter(function(c) { return c && typeof c === "object" })
    .map(function(c) {
      var r = counts(c)
      r.id = num(c.id)
      r.name = typeof c.name === "string" ? c.name : ""
      r.hourlyRate = num(c.hourlyRate)
      return r
    })
  return out
}

function _parseDate(s) {
  var m = /^(\d{4})-(\d{2})-(\d{2})$/.exec(String(s || ""))
  if (!m) return null
  var d = new Date(Number(m[1]), Number(m[2]) - 1, Number(m[3]))
  // 2026-02-30 rolls over to March: not a real date.
  if (d.getFullYear() !== Number(m[1]) || d.getMonth() !== Number(m[2]) - 1 || d.getDate() !== Number(m[3])) return null
  return d
}

function _monthDay(d) { return _months[d.getMonth()] + " " + d.getDate() }
function _monthDayYear(d) { return _monthDay(d) + ", " + d.getFullYear() }

// A range's dates, as the TUI names them (rangeLabel): "Nov 30 – Dec 3,
// 2026", "Dec 3, 2026" for one day, "From …" or "Up to …" for an open
// side, or "All time".
function reportRangeLabel(from, to) {
  var f = _parseDate(from), t = _parseDate(to)
  if (!f && !t) return "All time"
  if (!f) return "Up to " + _monthDayYear(t)
  if (!t) return "From " + _monthDayYear(f)
  if (from === to) return _monthDayYear(t)
  if (f.getFullYear() === t.getFullYear()) return _monthDay(f) + " – " + _monthDayYear(t)
  return _monthDayYear(f) + " – " + _monthDayYear(t)
}

// Checks a custom range's two dates, with the TUI's messages. Either side
// can be blank, which leaves it open. {ok, from, to, fromError, toError}.
var reportDateError = "Use a date like 2026-12-03, or leave it blank"
var reportOrderError = "The last day can’t be before the first"
function checkReportRange(from, to) {
  var f = String(from || "").trim(), t = String(to || "").trim()
  var out = { ok: false, from: f, to: t, fromError: "", toError: "" }
  if (f !== "" && !_parseDate(f)) out.fromError = reportDateError
  if (t !== "" && !_parseDate(t)) out.toError = reportDateError
  if (out.fromError === "" && out.toError === "" && f !== "" && t !== "" && f > t) out.toError = reportOrderError
  out.ok = out.fromError === "" && out.toError === ""
  return out
}

// The notch report arguments for a preset or a custom range.
function reportRangeArgs(preset, from, to) {
  if (preset !== "custom") return ["--range", preset]
  return reportExportArgs(from, to)
}

// The dates given as --from/--to. Both blank is all time, as in the TUI:
// it's asked for by name, since `notch report` with no range reads this
// month.
function reportExportArgs(from, to) {
  if (!from && !to) return ["--range", "all"]
  var args = []
  if (from) args.push("--from", from)
  if (to) args.push("--to", to)
  return args
}

// "7 entries", "1 entry".
function countText(n) {
  n = Number(n) || 0
  return n + (n === 1 ? " entry" : " entries")
}

// A client row's hours, "6:50": whole minutes, as on the board.
function formatHoursMinutes(seconds) {
  var m = Math.floor(Math.max(0, Number(seconds) || 0) / 60)
  var mm = m % 60
  return Math.floor(m / 60) + ":" + (mm < 10 ? "0" : "") + mm
}

// A bar's value, as the TUI writes it under each bar: "—" for none,
// "2.5h" under ten hours, then whole hours.
function hoursLabel(seconds) {
  var s = Number(seconds) || 0
  var h = s / 3600
  if (s <= 0) return "—"
  if (h < 9.95) return h.toFixed(1) + "h"
  return h.toFixed(0) + "h"
}

// A bar's value for a screen reader: "2 hours 30 minutes", "no time".
function spokenDuration(seconds) {
  var m = Math.round(Math.max(0, Number(seconds) || 0) / 60)
  if (m === 0) return "no time"
  var h = Math.floor(m / 60), mm = m % 60
  var parts = []
  if (h > 0) parts.push(h + (h === 1 ? " hour" : " hours"))
  if (mm > 0) parts.push(mm + (mm === 1 ? " minute" : " minutes"))
  return parts.join(" ")
}

// "◐ 2/3 invoiced · ● 0/3 paid": the glyphs are the Timers tab's billing
// marks, and the words say it, so the glyph is never the only sign.
function billingCounts(c) {
  var n = Number(c && c.entries) || 0
  return "◐ " + (Number(c && c.invoiced) || 0) + "/" + n + " invoiced · ● "
    + (Number(c && c.paid) || 0) + "/" + n + " paid"
}

// A Date's local "2026-12-03", as notch's report dates are.
function _isoDate(d) {
  return localDate(d.getTime())
}

// The report's days for the bars. This week runs to today, as in notch
// report; its bars run on to Sunday, empty, so the week always reads Mon
// to Sun (the TUI's chartDays).
function reportChartDays(days, preset) {
  days = days || []
  if (preset !== "week" || days.length === 0) return days
  var last = _parseDate(days[days.length - 1].date)
  if (!last) return days
  var out = days.slice()
  for (var d = new Date(last.getFullYear(), last.getMonth(), last.getDate() + 1);
       d.getDay() !== 1; d = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1))
    out.push({ date: _isoDate(d), seconds: 0 })
  return out
}

var _dayLetters = ["S", "M", "T", "W", "T", "F", "S"]

// The TUI's chartBars for the panel: one bar a day when they fit, else
// one a week, a month or a year, keeping the latest bars when even years
// don't fit. Fit is counted in characters: a slot holds the wider of its
// label and its hours label; maxChars is the chart's width and gapChars
// the space between bars (Style.spacing.md), both in characters and either
// fractional (default gap: one character). A week or less is labelled with the day's letter ("M"), as
// on the board. Each bar: {label, name (spoken), seconds, today}.
function reportChartBars(days, maxChars, today, gapChars) {
  days = days || []
  var gap = gapChars === undefined || gapChars === null ? 1 : Math.max(0, Number(gapChars) || 0)
  if (days.length === 0) return []
  var dates = days.map(function(d) { return _parseDate(d.date) })
  if (dates.some(function(d) { return !d })) return []
  var oneYear = dates[0].getFullYear() === dates[dates.length - 1].getFullYear()
  var short = days.length <= 7
  var weekStart = function(d) {
    var back = (d.getDay() + 6) % 7
    return new Date(d.getFullYear(), d.getMonth(), d.getDate() - back)
  }
  var levels = [
    { key: function(d) { return _isoDate(d) },
      label: function(d) { return short ? _dayLetters[d.getDay()] : _monthDay(d) },
      name: function(d) { return _weekdays[d.getDay()] + " " + _monthDay(d) } },
    { key: function(d) { return _isoDate(weekStart(d)) },
      label: function(d) { return _monthDay(d) },
      name: function(d) { return "Week of " + _monthDay(d) } },
    { key: function(d) { return d.getFullYear() + "-" + d.getMonth() },
      label: function(d) { return _months[d.getMonth()] + (oneYear ? "" : " '" + String(d.getFullYear()).slice(2)) },
      name: function(d) { return _months[d.getMonth()] + " " + d.getFullYear() } },
    { key: function(d) { return String(d.getFullYear()) },
      label: function(d) { return String(d.getFullYear()) },
      name: function(d) { return String(d.getFullYear()) } }
  ]
  var bars = [], slot = 1
  for (var l = 0; l < levels.length; l++) {
    var lv = levels[l]
    bars = []
    var last = ""
    for (var i = 0; i < days.length; i++) {
      var k = lv.key(dates[i])
      if (k !== last || bars.length === 0) {
        bars.push({ label: lv.label(dates[i]), name: lv.name(dates[i]), seconds: 0, today: false })
        last = k
      }
      var b = bars[bars.length - 1]
      b.seconds += days[i].seconds
      b.today = b.today || days[i].date === today
    }
    slot = 1
    for (var j = 0; j < bars.length; j++)
      slot = Math.max(slot, bars[j].label.length, hoursLabel(bars[j].seconds).length)
    if (bars.length * slot + (bars.length - 1) * gap <= maxChars) break
  }
  var n = Math.max(1, Math.floor((maxChars + gap) / (slot + gap)))
  if (bars.length > n) bars = bars.slice(bars.length - n)
  return bars
}

// ---------- CSV export ----------

// The file name for a range, without ".csv", as the TUI names it:
// notch-2026-11-30-to-2026-12-03, notch-2026-12-03 for one day,
// notch-from-… or notch-to-… for an open side, and notch-all-time.
function exportName(from, to) {
  if (!from && !to) return "notch-all-time"
  if (!from) return "notch-to-" + to
  if (!to) return "notch-from-" + from
  if (from === to) return "notch-" + from
  return "notch-" + from + "-to-" + to
}

// A leading $HOME, ${HOME} or ~ replaced with home.
function expandHome(p, home) {
  p = String(p || "")
  if (!home) return p
  var prefixes = ["$HOME", "${HOME}", "~"]
  for (var i = 0; i < prefixes.length; i++) {
    var pre = prefixes[i]
    if (p === pre || p.indexOf(pre + "/") === 0) return home + p.slice(pre.length)
  }
  return p
}

// The first word of a shell value: inside its quotes when quoted, else up
// to a space or #.
function _shellWord(v) {
  if (v !== "" && (v[0] === '"' || v[0] === "'")) {
    var end = v.indexOf(v[0], 1)
    return end >= 0 ? v.slice(1, end) : v.slice(1)
  }
  var m = /[ \t#]/.exec(v)
  return m ? v.slice(0, m.index) : v
}

// XDG_DOWNLOAD_DIR from user-dirs.dirs' text, or "". The last one wins,
// as in a shell. The file is never run, only read.
function userDirsDownload(text, home) {
  var found = ""
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim()
    if (line === "" || line[0] === "#") continue
    if (line.indexOf("export ") === 0) line = line.slice(7).trim()
    var eq = line.indexOf("=")
    if (eq < 0 || line.slice(0, eq).trim() !== "XDG_DOWNLOAD_DIR") continue
    found = expandHome(_shellWord(line.slice(eq + 1).trim()), home)
  }
  return found
}

// Where an export can go, in order, as in the TUI: $XDG_DOWNLOAD_DIR,
// then XDG_DOWNLOAD_DIR in user-dirs.dirs, then ~/Downloads, then home.
// Absolute paths only, without repeats; the save skips any that isn't a
// folder.
function exportDirs(envDir, userDirsText, home) {
  var candidates = []
  if (envDir) candidates.push(expandHome(envDir, home))
  var fromFile = userDirsDownload(userDirsText, home)
  if (fromFile) candidates.push(fromFile)
  if (home) candidates.push(home.replace(/\/+$/, "") + "/Downloads", home)
  var out = []
  for (var i = 0; i < candidates.length; i++) {
    var d = candidates[i]
    if (d.length > 1) d = d.replace(/\/+$/, "")
    if (d[0] !== "/" || out.indexOf(d) >= 0) continue
    out.push(d)
  }
  return out
}

// A path under home as ~/…
function tildePath(p, home) {
  p = String(p || "")
  if (!home) return p
  home = home.replace(/\/+$/, "")
  if (p === home) return "~"
  if (p.indexOf(home + "/") === 0) return "~" + p.slice(home.length)
  return p
}

// ---------- Clients tab ----------

// The Clients tab's messages: the TUI's (notch internal/ui/views/clients.go
// and projects.go), so the two say the same thing.
var clientErrors = {
  nameRequired: "Enter a name.",
  rate: "Enter a number, like 95 or 95.50.",
  clientTaken: "A client with that name already exists.",
  projectTaken: "That client already has a project with that name."
}

// Each client with its projects, in the order notch lists them:
// [{client, projects: [...]}]. Projects whose client isn't listed are
// left out.
function clientRows(clients, projects) {
  var byClient = {}
  var list = clients || []
  for (var i = 0; i < list.length; i++) byClient[list[i].id] = []
  var ps = projects || []
  for (var j = 0; j < ps.length; j++) {
    var p = ps[j]
    if (p && byClient[p.clientId]) byClient[p.clientId].push(p)
  }
  return list.map(function(c) { return { client: c, projects: byClient[c.id] } })
}

// The list's heading: "3 CLIENTS · THIS MONTH" (the hours are this
// month's; unbilled covers every month and says so on each row).
function clientsHeading(count) {
  var n = Number(count) || 0
  return n + (n === 1 ? " CLIENT" : " CLIENTS") + " · THIS MONTH"
}

// A client row's second line: "$120/h · 2 projects", "no rate · 1 project".
function clientMeta(rate, projectCount) {
  var r = Number(rate) || 0
  var n = Number(projectCount) || 0
  return (r > 0 ? formatRate(r) : "no rate") + " · " + n + (n === 1 ? " project" : " projects")
}

// The rows the keyboard cursor moves through, in the order they're drawn:
// every client, and under the expanded one its projects and "+ Add
// project". Each has a key that survives a reload.
function clientListItems(rows, expandedId) {
  var out = []
  for (var i = 0; i < (rows || []).length; i++) {
    var row = rows[i]
    out.push({ kind: "client", key: "c:" + row.client.id, client: row.client })
    if (row.client.id !== expandedId) continue
    for (var j = 0; j < row.projects.length; j++)
      out.push({ kind: "project", key: "p:" + row.projects[j].id, client: row.client, project: row.projects[j] })
    out.push({ kind: "addProject", key: "a:" + row.client.id, client: row.client })
  }
  return out
}

// The rate field: blank is no rate (0), like the TUI; otherwise a plain
// number from 0 to 1,000,000 (notch's --rate rule), no "$" or "/h".
// {ok, value} where value is the text to pass to --rate.
function parseRateInput(text) {
  var s = String(text === undefined || text === null ? "" : text).trim()
  if (s === "") return { ok: true, value: "0" }
  if (!/^(\d+(\.\d*)?|\.\d+)$/.test(s)) return { ok: false, value: "" }
  var n = Number(s)
  if (!isFinite(n) || n > 1000000) return { ok: false, value: "" }
  return { ok: true, value: String(n) }
}

// The name field's error, or "": empty, or the same as one of `taken`
// (the other clients' names, or the client's other projects'). notch's
// names are unique exactly as typed, after trimming.
function catalogNameError(name, taken, takenMessage) {
  var n = String(name || "").trim()
  if (n === "") return clientErrors.nameRequired
  for (var i = 0; i < (taken || []).length; i++) if (taken[i] === n) return takenMessage
  return ""
}

// A failed write's message (notch's stderr) as a field error, so a clash
// that only notch saw (another client added meanwhile) shows on the name
// field: {field: "name", message} or null.
function catalogWriteError(stderr) {
  // notch's own lines: `a client named "X" already exists` and
  // `<client> already has a project named "X"` (cli_catalog.go).
  var s = String(stderr || "")
  if (/(^|\n)error: a client named ".*" already exists\s*$/m.test(s)) return { field: "name", message: clientErrors.clientTaken }
  if (/(^|\n)error: .* already has a project named ".*"\s*$/m.test(s)) return { field: "name", message: clientErrors.projectTaken }
  return null
}
