"use strict"
const test = require("node:test")
const assert = require("node:assert/strict")
const Model = require("./load-model")()

// The panel shortens amounts as the TUI does (notch internal/ui/views/money.go).
test("compactMoney shortens to thousands or millions", () => {
  assert.equal(Model.compactMoney(0), "$0")
  assert.equal(Model.compactMoney(950), "$950")
  assert.equal(Model.compactMoney(999.4), "$999")
  assert.equal(Model.compactMoney(999.6), "$1k")
  assert.equal(Model.compactMoney(123456.78), "$123k")
  assert.equal(Model.compactMoney(1234567), "$1.2M")
  assert.equal(Model.compactMoney(1000000), "$1M")
  assert.equal(Model.compactMoney(12345678), "$12M")
  assert.equal(Model.compactMoney(-2600), "-$3k")
})

test("fitMoney never cuts: cents, then whole dollars, then compact", () => {
  const width = (n) => (s) => s.length <= n
  assert.equal(Model.fitMoney(123456.78, width(20)), "$123,456.78")
  assert.equal(Model.fitMoney(123456.78, width(8)), "$123,457")
  assert.equal(Model.fitMoney(123456.78, width(4)), "$123k")
  assert.equal(Model.fitMoney(5, null), "$5.00")
})

test("formatRate and fitRate drop .00 and shorten like money", () => {
  assert.equal(Model.formatRate(120), "$120/h")
  assert.equal(Model.formatRate(92.5), "$92.50/h")
  assert.equal(Model.fitRate(92.5, (s) => s.length <= 6), "$93/h")
  assert.equal(Model.fitRate(1260000, (s) => s.length <= 6), "$1.3M/h")
})
