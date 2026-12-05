"use strict"
const test = require("node:test")
const assert = require("node:assert/strict")
const Model = require("./load-model")()

const clients = [
  { id: 1, name: "Harbor & Pine", hourlyRate: 120, monthSeconds: 30900, unbilled: 610 },
  { id: 2, name: "Fieldnote Studio", hourlyRate: 95, monthSeconds: 9000, unbilled: 142.5 },
  { id: 3, name: "Internal", hourlyRate: 0, monthSeconds: 7800, unbilled: 0 }
]
const projects = [
  { id: 10, name: "Website rebuild", clientId: 1 },
  { id: 11, name: "Brand refresh", clientId: 2 },
  { id: 12, name: "Booking app", clientId: 1 },
  { id: 13, name: "Orphan", clientId: 99 }
]

test("clientRows groups projects under their client, in notch's order", () => {
  const rows = Model.clientRows(clients, projects)
  assert.deepEqual([...rows.map((r) => r.client.id)], [1, 2, 3])
  assert.deepEqual([...rows[0].projects.map((p) => p.id)], [10, 12])
  assert.deepEqual([...rows[2].projects.map((p) => p.id)], [])
  assert.deepEqual(Model.clientRows(null, null).length, 0)
})

test("clientsHeading and clientMeta read like the board", () => {
  assert.equal(Model.clientsHeading(3), "3 CLIENTS · THIS MONTH")
  assert.equal(Model.clientsHeading(1), "1 CLIENT · THIS MONTH")
  assert.equal(Model.clientMeta(120, 2), "$120/h · 2 projects")
  assert.equal(Model.clientMeta(92.5, 1), "$92.50/h · 1 project")
  assert.equal(Model.clientMeta(0, 1), "no rate · 1 project")
  assert.equal(Model.clientMeta(0, 0), "no rate · 0 projects")
})

test("clientListItems lists the expanded client's projects and + Add project", () => {
  const rows = Model.clientRows(clients, projects)
  assert.deepEqual([...Model.clientListItems(rows, 0).map((i) => i.key)], ["c:1", "c:2", "c:3"])
  assert.deepEqual([...Model.clientListItems(rows, 1).map((i) => i.key)],
    ["c:1", "p:10", "p:12", "a:1", "c:2", "c:3"])
  assert.deepEqual([...Model.clientListItems(rows, 3).map((i) => i.key)], ["c:1", "c:2", "c:3", "a:3"])
})

test("parseRateInput takes a plain number, like notch's --rate", () => {
  assert.deepEqual({ ...Model.parseRateInput("95") }, { ok: true, value: "95" })
  assert.deepEqual({ ...Model.parseRateInput(" 92.50 ") }, { ok: true, value: "92.5" })
  assert.deepEqual({ ...Model.parseRateInput("") }, { ok: true, value: "0" })
  assert.deepEqual({ ...Model.parseRateInput(".5") }, { ok: true, value: "0.5" })
  assert.deepEqual({ ...Model.parseRateInput("1000000") }, { ok: true, value: "1000000" })
  for (const bad of ["95/hr", "$95", "-5", "1e3", "abc", "1000000.01", "9,000", "Infinity"])
    assert.equal(Model.parseRateInput(bad).ok, false, bad)
})

test("catalogNameError: required, then taken exactly as typed", () => {
  const taken = "A client with that name already exists."
  assert.equal(Model.catalogNameError("  ", [], taken), "Enter a name.")
  assert.equal(Model.catalogNameError("Acme", ["Acme"], taken), taken)
  assert.equal(Model.catalogNameError(" Acme ", ["Acme"], taken), taken)
  assert.equal(Model.catalogNameError("acme", ["Acme"], taken), "")
  assert.equal(Model.catalogNameError("Globex", ["Acme"], taken), "")
})

test("catalogWriteError maps notch's name clashes to the name field", () => {
  // What notch prints (cli_catalog.go exitClientSave, exitProjectSave).
  assert.deepEqual({ ...Model.catalogWriteError('error: a client named "Acme" already exists\n') },
    { field: "name", message: "A client with that name already exists." })
  assert.deepEqual({ ...Model.catalogWriteError('error: Harbor & Pine already has a project named "Booking app"\n') },
    { field: "name", message: "That client already has a project with that name." })
  // A name that merely contains the words isn't a clash.
  assert.equal(Model.catalogWriteError('error saving client: disk full'), null)
  assert.equal(Model.catalogWriteError("database is locked"), null)
})
