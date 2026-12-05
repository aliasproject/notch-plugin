"use strict"
const test = require("node:test")
const assert = require("node:assert/strict")
const { execFileSync } = require("node:child_process")
const fs = require("node:fs")
const os = require("node:os")
const path = require("node:path")
const Model = require("./load-model")()

const at = (y, mo, d, h = 0, mi = 0) => new Date(y, mo - 1, d, h, mi).getTime()
const iso = (ms) => new Date(ms).toISOString()

test("rangeDates follows the TUI's presets", () => {
  const now = at(2026, 12, 5, 14, 30) // a Saturday
  assert.deepEqual({ ...Model.rangeDates("today", now) }, { from: "2026-12-05", to: "2026-12-05" })
  assert.deepEqual({ ...Model.rangeDates("week", now) }, { from: "2026-11-30", to: "2026-12-05" })
  assert.deepEqual({ ...Model.rangeDates("month", now) }, { from: "2026-12-01", to: "2026-12-05" })
  assert.deepEqual({ ...Model.rangeDates("all", now) }, { from: "", to: "" })
  assert.deepEqual({ ...Model.rangeDates("custom", now, "2026-11-01", "") }, { from: "2026-11-01", to: "" })
  // Sunday is the end of its week, not the start of the next.
  assert.equal(Model.rangeDates("week", at(2026, 12, 6, 9)).from, "2026-11-30")
})

test("entriesCommand leaves an open side out", () => {
  assert.deepEqual([...Model.entriesCommand({ from: "2026-12-01", to: "2026-12-05" })],
    ["notch", "entries", "-json", "--from", "2026-12-01", "--to", "2026-12-05"])
  assert.deepEqual([...Model.entriesCommand({ from: "", to: "" })], ["notch", "entries", "-json"])
})

test("parseDate takes real dates only", () => {
  assert.equal(Model.parseDate("2026-12-01"), "2026-12-01")
  assert.equal(Model.parseDate(" 2026-2-3 "), "2026-02-03")
  assert.equal(Model.parseDate("2026-02-30"), "")
  assert.equal(Model.parseDate("12/01/2026"), "")
  assert.equal(Model.parseDate(""), "")
})

test("dayHeading names today and yesterday, else the date in caps", () => {
  const now = at(2026, 12, 5, 10)
  assert.equal(Model.dayHeading(at(2026, 12, 5), now), "TODAY")
  assert.equal(Model.dayHeading(at(2026, 12, 4), now), "YESTERDAY")
  assert.equal(Model.dayHeading(at(2026, 11, 30), now), "MON NOV 30")
})

function entry(id, task, projectId, start, end, extra = {}) {
  return {
    id, task, projectId, projectName: "P" + projectId, clientName: "C", startTime: iso(start),
    ...(end ? { endTime: iso(end) } : {}),
    durationSeconds: end ? (end - start) / 1000 : 0, hourlyRate: 100, earned: end ? (end - start) / 36000 : 0,
    invoiced: false, paid: false, ...extra
  }
}

test("groupEntries groups by start day, then by task, newest first", () => {
  const entries = [
    entry(5, "Pricing", 3, at(2026, 12, 5, 11), null),
    entry(4, "Logo", 1, at(2026, 12, 5, 9), at(2026, 12, 5, 10, 30)),
    entry(3, "Pricing", 3, at(2026, 12, 5, 8), at(2026, 12, 5, 9)),
    entry(2, "Sync", 2, at(2026, 12, 4, 9), at(2026, 12, 4, 12, 20), { hourlyRate: 0, earned: 0 }),
  ]
  const days = Model.groupEntries(entries)
  assert.equal(days.length, 2)
  assert.deepEqual([...days[0].rows.map((r) => r.task)], ["Pricing", "Logo"])
  const pricing = days[0].rows[0]
  assert.deepEqual([...pricing.entries.map((e) => e.id)], [5, 3])
  assert.equal(pricing.runningEntry.id, 5)
  // The running entry's time isn't in the totals; the list adds it live.
  assert.equal(pricing.seconds, 3600)
  assert.equal(days[0].seconds, 3600 + 5400)
  assert.equal(days[0].earned, 250)
  assert.equal(days[0].hasRate, true)
  assert.equal(days[1].hasRate, false)
  assert.equal(Model.daySubtotal(days[1].seconds, days[1].earned, days[1].hasRate), "3:20:00 · —")
  assert.equal(Model.daySubtotal(15226, 520.03, true), "4:13:46 · $520.03")
})

test("runningSeconds counts from the start", () => {
  const e = entry(1, "x", 1, at(2026, 12, 5, 9), null)
  assert.equal(Model.runningSeconds(e, at(2026, 12, 5, 10, 23) + 46000), 5026)
  assert.equal(Model.runningSeconds(null, 0), 0)
})

test("rowStatus is running, else the least billed session", () => {
  const done = (inv, paid) => ({ endTime: "x", invoiced: inv, paid })
  assert.equal(Model.rowStatus([{}, done(true, true)]).text, "▶ Running")
  assert.equal(Model.rowStatus([done(true, true), done(false, false)]).text, "○ Unbilled")
  assert.equal(Model.rowStatus([done(true, true), done(true, false)]).text, "◐ Invoiced")
  assert.equal(Model.rowStatus([done(true, true)]).text, "● Paid")
})

test("taskStatus reads tasks -json's counts", () => {
  assert.equal(Model.taskStatus({ entryCount: 2, invoicedCount: 2, paidCount: 2 }).text, "● Paid")
  assert.equal(Model.taskStatus({ entryCount: 2, invoicedCount: 2, paidCount: 1 }).text, "◐ Invoiced")
  assert.equal(Model.taskStatus({ entryCount: 2, invoicedCount: 1, paidCount: 0 }).text, "○ Unbilled")
  assert.equal(Model.taskStatus({}).text, "○ Unbilled")
})

test("billingToggle turns on unless all are on, and skips the running entry", () => {
  const e = (id, inv, paid, end = "x") => ({ id, endTime: end, invoiced: inv, paid })
  let t = Model.billingToggle([e(1, false, false), e(2, true, false)], "invoiced")
  assert.deepEqual([...t.flags], ["--invoiced=true"]); assert.deepEqual([...t.ids], [1, 2])
  t = Model.billingToggle([e(1, true, false), e(2, true, true)], "invoiced")
  assert.deepEqual([...t.flags], ["--invoiced=false"])
  t = Model.billingToggle([e(1, true, false)], "paid")
  assert.deepEqual([...t.flags], ["--invoiced=true", "--paid=true"])
  t = Model.billingToggle([e(1, true, true), e(2, false, false, null)], "paid")
  assert.deepEqual([...t.flags], ["--paid=false"]); assert.deepEqual([...t.ids], [1])
  assert.equal(Model.billingToggle([e(1, false, false, null)], "paid"), null)
})

test("eachEntryCommand is plain for one id and loops in sh for more", () => {
  assert.deepEqual([...Model.eachEntryCommand("edit", [7], ["--invoiced=true"])],
    ["notch", "edit", "--id", "7", "--invoiced=true"])
  assert.deepEqual([...Model.eachEntryCommand("delete", [7])], ["notch", "delete", "--id", "7"])
  // Run the sh form with a stand-in notch that logs its arguments.
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), "notch-each-"))
  const log = path.join(dir, "log")
  fs.writeFileSync(path.join(dir, "notch"), `#!/bin/sh\necho "$*" >> "${log}"\n[ "$3" = 9 ] && exit 1\nexit 0\n`, { mode: 0o755 })
  const env = { ...process.env, PATH: dir + ":" + process.env.PATH }
  const run = (argv) => { try { execFileSync(argv[0], argv.slice(1), { env }); return 0 } catch (e) { return e.status } }
  assert.equal(run(Model.eachEntryCommand("edit", [1, 2], ["--invoiced=true", "--paid=true"])), 0)
  assert.equal(run(Model.eachEntryCommand("delete", [3, 9, 4])), 1)
  assert.deepEqual(fs.readFileSync(log, "utf8").trim().split("\n"), [
    "edit --id 1 --invoiced=true --paid=true",
    "edit --id 2 --invoiced=true --paid=true",
    "delete --id 3",
    "delete --id 9",
  ])
  fs.rmSync(dir, { recursive: true })
})

// The same cases as notch's internal/quickadd tests.
test("parseQuickAdd reads placement as notch does", () => {
  const cases = {
    "Logo explorations @Fieldnote Studio/Brand refresh": ["Logo explorations", "Fieldnote Studio", "Brand refresh"],
    "Logo explorations @Fieldnote Studio": ["Logo explorations", "Fieldnote Studio", ""],
    "  Pricing page  @ Harbor & Pine / Website rebuild ": ["Pricing page  @ Harbor & Pine / Website rebuild", "", ""],
    "Pricing page @Harbor & Pine / Website rebuild ": ["Pricing page", "Harbor & Pine", "Website rebuild"],
    "@Acme/Web": ["", "Acme", "Web"],
    "Email bob@example.com": ["Email bob@example.com", "", ""],
    "Email bob@example.com @Acme": ["Email bob@example.com", "Acme", ""],
    "Ask @sam then @Acme/Web": ["Ask @sam then", "Acme", "Web"],
    "Meet @ 3pm": ["Meet @ 3pm", "", ""],
    "Trailing @": ["Trailing @", "", ""],
    "No client @/Web": ["No client @/Web", "", ""],
    "Paths @Acme/Web/v2": ["Paths", "Acme", "Web/v2"],
    "Tab\t@Acme": ["Tab", "Acme", ""],
    "Unicode café @Société/Café": ["Unicode café", "Société", "Café"],
    "Empty project @Acme/": ["Empty project", "Acme", ""],
    "Double slash @Acme//Web": ["Double slash", "Acme", "Web"],
    "Only slashes @Acme/ /": ["Only slashes", "Acme", ""],
    "": ["", "", ""],
    "Plain task": ["Plain task", "", ""],
  }
  for (const [input, [task, client, project]] of Object.entries(cases)) {
    assert.deepEqual({ ...Model.parseQuickAdd(input) }, { task, client, project }, input)
  }
})

test("quickAddHint says what Enter does", () => {
  assert.equal(Model.quickAddHint("Pric", true), "↵ start “Pric” as a new task · add @client/project to place it")
  assert.equal(Model.quickAddHint("Logo @Fieldnote Studio/Brand refresh", true), "↵ start “Logo” in Fieldnote Studio › Brand refresh")
  assert.equal(Model.quickAddHint("Kickoff @Acme", true), "↵ start “Kickoff” in Acme › Acme")
  assert.equal(Model.quickAddHint("Logo @Acme", false), "↵ start “Logo @Acme” as a new task")
  assert.equal(Model.quickAddHint("  ", true), "")
})
