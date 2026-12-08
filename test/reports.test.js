"use strict"
const test = require("node:test")
const assert = require("node:assert/strict")
const Model = require("./load-model")()

const sample = JSON.stringify({
  from: "2026-11-30", to: "2026-12-05", seconds: 27300, entries: 4, invoiced: 2, paid: 1,
  earned: 847.5, averageRate: 111.76, outstanding: 400, unbilled: 352.5, unbilledEntries: 2,
  days: [{ date: "2026-11-30", seconds: 0 }, { date: "2026-12-02", seconds: 3600 }],
  clients: [{ id: 1, name: "Harbor & Pine", hourlyRate: 120, seconds: 18300, entries: 2, invoiced: 1, paid: 0, earned: 610, projects: [] }]
})

test("parseReport reads report -json and fills gaps", () => {
  const r = Model.parseReport(sample)
  assert.equal(r.from, "2026-11-30")
  assert.equal(r.outstanding, 400)
  assert.equal(r.unbilledEntries, 2)
  assert.equal(r.days.length, 2)
  assert.equal(r.clients[0].name, "Harbor & Pine")
  assert.equal(r.clients[0].invoiced, 1)
  const empty = Model.parseReport('{"from":"","to":""}')
  assert.equal(empty.seconds, 0)
  assert.equal(empty.days.length, 0)
  assert.equal(empty.clients.length, 0)
  assert.equal(Model.parseReport("Error: unknown command"), null)
  assert.equal(Model.parseReport("[]"), null)
})

test("reportRangeLabel names ranges like the TUI", () => {
  assert.equal(Model.reportRangeLabel("2026-11-30", "2026-12-03"), "Nov 30 – Dec 3, 2026")
  assert.equal(Model.reportRangeLabel("2026-12-03", "2026-12-03"), "Dec 3, 2026")
  assert.equal(Model.reportRangeLabel("2025-12-30", "2026-01-02"), "Dec 30, 2025 – Jan 2, 2026")
  assert.equal(Model.reportRangeLabel("2026-12-01", ""), "From Dec 1, 2026")
  assert.equal(Model.reportRangeLabel("", "2026-12-01"), "Up to Dec 1, 2026")
  assert.equal(Model.reportRangeLabel("", ""), "All time")
})

test("checkReportRange uses the TUI's checks and messages", () => {
  assert.equal(Model.checkReportRange("2026-12-01", "2026-12-07").ok, true)
  assert.equal(Model.checkReportRange(" ", "").ok, true)
  const bad = Model.checkReportRange("12/01", "2026-02-30")
  assert.equal(bad.ok, false)
  assert.equal(bad.fromError, "Use a date like 2026-12-03, or leave it blank")
  assert.equal(bad.toError, "Use a date like 2026-12-03, or leave it blank")
  const order = Model.checkReportRange("2026-12-07", "2026-12-01")
  assert.equal(order.fromError, "")
  assert.equal(order.toError, "The last day can’t be before the first")
})

test("reportRangeArgs: a preset is --range, custom is the dates given", () => {
  assert.deepEqual([...Model.reportRangeArgs("week", "x", "y")], ["--range", "week"])
  assert.deepEqual([...Model.reportRangeArgs("custom", "2026-12-01", "")], ["--from", "2026-12-01"])
})

// The CLI reads no range as this month; the TUI reads a blank custom
// range as all time, so the panel asks for all time by name.
test("reportRangeArgs: custom with both dates blank is all time", () => {
  assert.deepEqual([...Model.reportRangeArgs("custom", "", "")], ["--range", "all"])
})

test("reportExportArgs: the shown range as dates, or all time when it has none", () => {
  assert.deepEqual([...Model.reportExportArgs("2026-12-01", "2026-12-05")], ["--from", "2026-12-01", "--to", "2026-12-05"])
  assert.deepEqual([...Model.reportExportArgs("", "2026-12-05")], ["--to", "2026-12-05"])
  assert.deepEqual([...Model.reportExportArgs("", "")], ["--range", "all"])
})

test("counts and durations", () => {
  assert.equal(Model.countText(1), "1 entry")
  assert.equal(Model.countText(7), "7 entries")
  assert.equal(Model.formatHoursMinutes(24600), "6:50")
  assert.equal(Model.formatHoursMinutes(24659), "6:50")
  assert.equal(Model.hoursLabel(0), "—")
  assert.equal(Model.hoursLabel(9000), "2.5h")
  assert.equal(Model.hoursLabel(36000), "10h")
  assert.equal(Model.spokenDuration(9000), "2 hours 30 minutes")
  assert.equal(Model.spokenDuration(0), "no time")
  assert.equal(Model.billingCounts({ entries: 3, invoiced: 2, paid: 0 }), "◐ 2/3 invoiced · ● 0/3 paid")
})

test("reportChartDays runs this week on to Sunday", () => {
  const days = [{ date: "2026-11-30", seconds: 1 }, { date: "2026-12-03", seconds: 2 }]
  const out = Model.reportChartDays(days, "week")
  assert.deepEqual([...out.map((d) => d.date)], ["2026-11-30", "2026-12-03", "2026-12-04", "2026-12-05", "2026-12-06"])
  assert.equal(Model.reportChartDays(days, "month").length, 2)
})

test("reportChartBars: day letters for a week, then weeks when days don't fit", () => {
  const week = []
  for (let d = 30; d <= 36; d++) {
    const date = d <= 30 ? "2026-11-30" : "2026-12-0" + (d - 30)
    week.push({ date, seconds: d === 33 ? 7200 : 0 })
  }
  const bars = Model.reportChartBars(week, 60, "2026-12-03")
  assert.deepEqual([...bars.map((b) => b.label)], ["M", "T", "W", "T", "F", "S", "S"])
  assert.equal(bars[3].today, true)
  assert.equal(bars[3].seconds, 7200)
  assert.equal(bars[3].name, "Thu Dec 3")
  const month = []
  for (let d = 1; d <= 31; d++) month.push({ date: "2026-12-" + String(d).padStart(2, "0"), seconds: 3600 })
  const weeks = Model.reportChartBars(month, 60, "")
  assert.equal(weeks.length, 5)
  assert.equal(weeks[0].label, "Dec 1")
  assert.equal(weeks[1].label, "Dec 7")
  assert.equal(weeks[0].seconds, 6 * 3600)
  assert.equal(weeks.reduce((s, b) => s + b.seconds, 0), 31 * 3600)
  assert.equal(Model.reportChartBars([], 60, "").length, 0)
})

// The gap between bars is Style.spacing.md pixels, not one character:
// when it's wider, fewer bars fit, so neighbouring labels never overlap.
test("reportChartBars counts the real gap between bars", () => {
  const month = []
  for (let d = 1; d <= 31; d++) month.push({ date: "2026-12-" + String(d).padStart(2, "0"), seconds: 3600 })
  // Five weeks fit 40 characters with one-character gaps...
  assert.equal(Model.reportChartBars(month, 40, "", 1).length, 5)
  // ...but not with four-character gaps (5 × 6 + 4 × 4 = 46): one month.
  const wide = Model.reportChartBars(month, 40, "", 4)
  assert.equal(wide.length, 1)
  assert.equal(wide[0].label, "Dec")
  // Whatever is kept fits: bars × slot + gaps ≤ width.
  const tight = Model.reportChartBars(month, 20, "", 1.5)
  const slot = Math.max(...tight.map((b) => Math.max(b.label.length, Model.hoursLabel(b.seconds).length)))
  assert.ok(tight.length * slot + (tight.length - 1) * 1.5 <= 20)
})

test("exportName names the file for its range, like the TUI", () => {
  assert.equal(Model.exportName("2026-11-30", "2026-12-03"), "notch-2026-11-30-to-2026-12-03")
  assert.equal(Model.exportName("2026-12-03", "2026-12-03"), "notch-2026-12-03")
  assert.equal(Model.exportName("2026-12-01", ""), "notch-from-2026-12-01")
  assert.equal(Model.exportName("", "2026-12-01"), "notch-to-2026-12-01")
  assert.equal(Model.exportName("", ""), "notch-all-time")
})

test("exportDirs: XDG_DOWNLOAD_DIR, user-dirs.dirs, ~/Downloads, home", () => {
  const userDirs = '# comment\nXDG_DESKTOP_DIR="$HOME/Desktop"\nXDG_DOWNLOAD_DIR="$HOME/Fetched"\n'
  assert.deepEqual([...Model.exportDirs("", userDirs, "/home/m")],
    ["/home/m/Fetched", "/home/m/Downloads", "/home/m"])
  assert.deepEqual([...Model.exportDirs("~/dl/", "", "/home/m")],
    ["/home/m/dl", "/home/m/Downloads", "/home/m"])
  // Relative paths are skipped, and a folder is listed once.
  assert.deepEqual([...Model.exportDirs("dl", "XDG_DOWNLOAD_DIR=/home/m/Downloads # x", "/home/m")],
    ["/home/m/Downloads", "/home/m"])
  assert.equal(Model.userDirsDownload("export XDG_DOWNLOAD_DIR='/data/dl'\n", "/h"), "/data/dl")
  assert.equal(Model.userDirsDownload("XDG_DOWNLOAD_DIR=a\nXDG_DOWNLOAD_DIR=/b\n", "/h"), "/b")
})

test("tildePath shortens paths under home", () => {
  assert.equal(Model.tildePath("/home/m/Downloads/x.csv", "/home/m"), "~/Downloads/x.csv")
  assert.equal(Model.tildePath("/home/mx/x.csv", "/home/m"), "/home/mx/x.csv")
  assert.equal(Model.tildePath("/home/m", "/home/m/"), "~")
})
