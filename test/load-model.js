// Loads Model.js (a QML ".pragma library" script) into Node: drops the
// pragma line and evaluates the rest in a fresh context, returning its
// top-level functions and vars.
"use strict"
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

module.exports = function loadModel() {
  const file = path.join(__dirname, "..", "Model.js")
  const src = fs.readFileSync(file, "utf8").replace(/^\.pragma library\s*$/m, "")
  const ctx = vm.createContext({})
  vm.runInContext(src, ctx, { filename: file })
  return ctx
}
