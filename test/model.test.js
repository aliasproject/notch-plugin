"use strict"
const test = require("node:test")
const assert = require("node:assert/strict")
const Model = require("./load-model")()

test("parseVersion reads version -json and the plain line", () => {
  assert.deepEqual({ ...Model.parseVersion('{"version":"0.11.0","go":"go1.25"}') },
    { major: 0, minor: 11, patch: 0, dev: false })
  assert.deepEqual({ ...Model.parseVersion("notch v0.10.2 (abc1234, 2026-11-01) linux/amd64") },
    { major: 0, minor: 10, patch: 2, dev: false })
  assert.equal(Model.parseVersion('{"version":"dev"}').dev, true)
  assert.equal(Model.parseVersion("notch dev (4bab88e-dirty) linux/amd64").dev, true)
})

test("parseVersion is null when an old notch prints nothing or junk", () => {
  assert.equal(Model.parseVersion(""), null)
  assert.equal(Model.parseVersion(null), null)
  assert.equal(Model.parseVersion("Error: could not open a new TTY"), null)
  assert.equal(Model.parseVersion('{"other":1}'), null)
})

test("versionAtLeast compares each part numerically", () => {
  const v = (s) => Model.parseVersion(s)
  assert.equal(Model.versionAtLeast(v('{"version":"0.11.0"}'), "0.11.0"), true)
  assert.equal(Model.versionAtLeast(v('{"version":"0.10.9"}'), "0.11.0"), false)
  assert.equal(Model.versionAtLeast(v('{"version":"0.12.0"}'), "0.11.3"), true)
  assert.equal(Model.versionAtLeast(v('{"version":"1.0.0"}'), "0.11.0"), true)
  assert.equal(Model.versionAtLeast(v('{"version":"0.9.10"}'), "0.10.0"), false)
  assert.equal(Model.versionAtLeast(null, "0.1.0"), false)
  assert.equal(Model.versionAtLeast(v('{"version":"dev"}'), "9.9.9"), true)
})

test("features gates on v0.10.0 and v0.11.0", () => {
  const f = (s) => ({ ...Model.features(Model.parseVersion(s)) })
  const none = f("")
  assert.ok(Object.values(none).every((x) => x === false))
  const v9 = f('{"version":"0.9.0"}')
  assert.equal(v9.summary, false)
  const v10 = f('{"version":"0.10.0"}')
  assert.equal(v10.summary, true)
  assert.equal(v10.sessions, true)
  assert.equal(v10.delete, true)
  assert.equal(v10.money, false)
  assert.equal(v10.report, false)
  const v11 = f('{"version":"0.11.0"}')
  assert.ok(Object.values(v11).every((x) => x === true))
  assert.ok(Object.values(f('{"version":"dev"}')).every((x) => x === true))
})

test("parseSummary keeps money from v0.11 and flags its absence on v0.10", () => {
  const s11 = Model.parseSummary('{"todaySeconds":5400,"weekSeconds":28800,"earnedToday":127.5,"earnedWeek":680,"unbilled":1240,"outstanding":360}')
  assert.equal(s11.hasMoney, true)
  assert.equal(s11.unbilled, 1240)
  assert.equal(s11.earnedToday, 127.5)
  const s10 = Model.parseSummary('{"todaySeconds":1,"weekSeconds":2}')
  assert.equal(s10.hasMoney, false)
  assert.equal(s10.unbilled, 0)
  assert.equal(Model.parseSummary(""), null)
  assert.equal(Model.parseSummary("not json"), null)
})

test("clientRate finds a client's rate by name", () => {
  const clients = [{ id: 1, name: "Harbor & Pine", hourlyRate: 120 }, { id: 2, name: "Fieldnote", hourlyRate: 95 }, { id: 3, name: "NoRate" }]
  assert.equal(Model.clientRate(clients, "Harbor & Pine"), 120)
  assert.equal(Model.clientRate(clients, "NoRate"), 0)
  assert.equal(Model.clientRate(clients, "Missing"), 0)
  assert.equal(Model.clientRate([], ""), 0)
})

test("earnedFor rounds to cents once", () => {
  // 1:23:46 at $120/h is the board's $167.53.
  assert.equal(Model.earnedFor(1 * 3600 + 23 * 60 + 46, 120), 167.53)
  assert.equal(Model.earnedFor(1800, 95), 47.5)
  assert.equal(Model.earnedFor(0, 120), 0)
  assert.equal(Model.earnedFor(100, 0), 0)
})

test("formatMoney groups thousands and keeps two decimals", () => {
  assert.equal(Model.formatMoney(1057.5), "$1,057.50")
  assert.equal(Model.formatMoney(0), "$0.00")
  assert.equal(Model.formatMoney(167.534), "$167.53")
  assert.equal(Model.formatMoney(1234567.891), "$1,234,567.89")
  assert.equal(Model.formatMoney(-5), "-$5.00")
  assert.equal(Model.formatMoney(0.1 + 0.2), "$0.30")
  assert.equal(Model.formatMoney("x"), "$0.00")
})

test("parseThemeGreen prefers green, then color2", () => {
  assert.equal(Model.parseThemeGreen('accent = "#E8CF45"\ncolor2 = "#63C98B"\n'), "#63C98B")
  assert.equal(Model.parseThemeGreen('green = "#99C2ED"\ncolor2 = "#000000"'), "#99C2ED")
  assert.equal(Model.parseThemeGreen("foreground = '#ffffff'"), "")
})

test("contrastRatio matches the WCAG formula", () => {
  assert.equal(Model.contrastRatio("#000000", "#ffffff").toFixed(2), "21.00")
  assert.equal(Model.contrastRatio("#ffffff", "#ffffff").toFixed(2), "1.00")
  // QML colours arrive as {r,g,b} in 0..1.
  assert.equal(Model.contrastRatio({ r: 0, g: 0, b: 0 }, "#ffffff").toFixed(2), "21.00")
})

test("the 0.55 focus ring reaches 4.98:1 on Night City, the shell's 0.25 does not", () => {
  const fg = "#D4E2E4", bg = "#0A0C10"
  assert.equal(Model.contrastRatio(Model.over(fg, 0.55, bg), bg).toFixed(2), "4.98")
  assert.equal(Model.contrastRatio(Model.over(fg, 0.25, bg), bg).toFixed(2), "1.92")
})

test("readable falls back when a colour is too faint", () => {
  assert.equal(Model.readable(["#63C98B", "#D4E2E4"], "#0A0C10", 4.5), "#63C98B")
  assert.equal(Model.readable(["#1A1C20", "#D4E2E4"], "#0A0C10", 4.5), "#D4E2E4")
  assert.equal(Model.readable(["", "#D4E2E4"], "#0A0C10", 4.5), "#D4E2E4")
})

test("tabIndexForKey maps 1, 2, 3", () => {
  assert.equal(Model.tabIndexForKey("1"), 0)
  assert.equal(Model.tabIndexForKey("3"), 2)
  assert.equal(Model.tabIndexForKey("4"), -1)
  assert.deepEqual(Array.from(Model.tabs, (t) => t.id), ["timers", "clients", "reports"])
})

test("existing helpers still behave", () => {
  assert.equal(Model.formatSeconds(5026), "1:23:46")
  assert.equal(Model.billingLabel({ entryCount: 3, invoicedCount: 3, paidCount: 3 }), "paid")
  assert.equal(Model.billingLabel({ entryCount: 3, invoicedCount: 2, paidCount: 0 }), "2/3 invoiced")
  assert.equal(Model.parseStatus("").class, "idle")
})

test("alphaFor keeps the shell's alpha where it passes and raises it where it doesn't", () => {
  // Night City: the 0.4 control border is 3.15:1 already.
  assert.equal(Model.alphaFor("#D4E2E4", "#0A0C10", 3, 0.4), 0.4)
  // Aether: 0.4 is 2.87:1, 0.45 passes.
  assert.equal(Model.alphaFor("#B7D2E5", "#0D171F", 3, 0.4), 0.45)
  assert.ok(Model.contrastRatio(Model.over("#B7D2E5", 0.45, "#0D171F"), "#0D171F") >= 3)
  // The 0.55 focus ring passes on both.
  assert.equal(Model.alphaFor("#D4E2E4", "#0A0C10", 3, 0.55), 0.55)
  assert.equal(Model.alphaFor("#B7D2E5", "#0D171F", 3, 0.55), 0.55)
  // Nothing reaches it: full strength.
  assert.equal(Model.alphaFor("#111111", "#101010", 3, 0.4), 1)
})

test("nextFocusStop walks available stops in order, -1 past the ends", () => {
  const all = [true, true, true]
  assert.equal(Model.nextFocusStop(all, -1, 1), 0)
  assert.equal(Model.nextFocusStop(all, -1, -1), 2)
  assert.equal(Model.nextFocusStop(all, 0, 1), 1)
  assert.equal(Model.nextFocusStop(all, 2, 1), -1)
  assert.equal(Model.nextFocusStop(all, 0, -1), -1)
  // The shell's order: hero button, hero edit (idle: off), tabs 1-3
  // (2 and 3 unavailable), the tab body, Open notch, ?.
  const shell = [true, false, true, false, false, true, true, true]
  const walk = (dir) => {
    const order = []
    let i = -1
    do { i = Model.nextFocusStop(shell, i, dir); order.push(i) } while (i !== -1)
    return order
  }
  assert.deepEqual(walk(1), [0, 2, 5, 6, 7, -1])
  assert.deepEqual(walk(-1), [7, 6, 5, 2, 0, -1])
  assert.equal(Model.nextFocusStop([false, false], -1, 1), -1)
  assert.equal(Model.nextFocusStop([], -1, 1), -1)
})

test("focusAlphaFor gives the ring 3:1 on the background and every fill, in every palette", () => {
  const palettes = {
    nightCity: { fg: "#D4E2E4", bg: "#0A0C10", accent: "#E8CF45", alpha: 0.6 },
    aether: { fg: "#B7D2E5", bg: "#0D171F", accent: "#91B0DE", alpha: 0.65 },
    lightSynthetic: { fg: "#2B2B2B", bg: "#F4F1EA", accent: "#2F5FA8", alpha: 0.7 },
    dimDarkSynthetic: { fg: "#9AA5A8", bg: "#1E2226", accent: "#C08A4A", alpha: 0.8 },
  }
  for (const [name, p] of Object.entries(palettes)) {
    // The shell's fill alphas: hover 0.08, selected 0.18, pressed 0.22,
    // and the plugin's primary (accent) fill 0.16.
    const fills = [
      { color: p.fg, alpha: 0.08 }, { color: p.fg, alpha: 0.18 },
      { color: p.fg, alpha: 0.22 }, { color: p.accent, alpha: 0.16 },
    ]
    const a = Model.focusAlphaFor(p.fg, p.bg, fills, 3, 0.55)
    assert.equal(a, p.alpha, name)
    const ring = Model.over(p.fg, a, p.bg)
    assert.ok(Model.contrastRatio(ring, p.bg) >= 3, name + " ring on background")
    for (const f of fills) {
      assert.ok(Model.contrastRatio(ring, Model.over(f.color, f.alpha, p.bg)) >= 3,
        name + " ring on fill " + f.color + "@" + f.alpha)
    }
  }
  // Aether's old 0.55 ring on its selected fill was under 3:1.
  const sel = Model.over("#B7D2E5", 0.18, "#0D171F")
  assert.ok(Model.contrastRatio(Model.over("#B7D2E5", 0.55, "#0D171F"), sel) < 3)
  // No alpha clears a fill as strong as the ring: 1, and the gap ring
  // keeps the ring against the background.
  assert.equal(Model.focusAlphaFor("#D4E2E4", "#0A0C10", [{ color: "#D4E2E4", alpha: 1 }], 3, 0.55), 1)
})
