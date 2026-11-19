-- Run from the config root: nvim --headless -u NONE -l tests/herdr-navigation.lua
local root = vim.fn.getcwd()
vim.opt.rtp:prepend(root)
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/smart-splits.nvim")
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/smart-splits-herdr")
local directory = vim.fn.tempname()
vim.fn.mkdir(directory, "p")
local statefile = directory .. "/state.json"
for _, name in ipairs({ "hc", "herdr-app", "herdr" }) do
  vim.fn.writefile(vim.fn.readfile(root .. "/tests/fixtures/herdr-navigation-cli.py"), directory .. "/" .. name)
  vim.fn.setfperm(directory .. "/" .. name, "rwx------")
end
vim.env.PATH = directory .. ":" .. vim.env.PATH
vim.env.HERDR_NAV_TEST_STATE = statefile
vim.env.HC_TERMINAL_ID = "t-test"
vim.env.HERDR_ENV = nil
vim.env.HERDR_PANE_ID = nil
vim.env.HERDR_BIN_PATH = "herdr"
local function write(state)
  vim.fn.writefile({ vim.json.encode(state) }, statefile)
end
local function read()
  return vim.json.decode(table.concat(vim.fn.readfile(statefile), "\n"))
end
write({ labels = {}, focused_pane = "p1", moves = {}, tui_moves = {} })

local bridge = require("config.herdr-app-navigation")
assert(not bridge.register(), "a core terminal outside the app must not register")
local state = read()
state.labels["herdr.space"] = "sp-test"
state.labels["herdr.nvim.server"] = "/parent.sock"
write(state)
vim.env.HERDR_ENV = "1"
assert(not bridge.register(), "the old TUI must not register the app bridge")
vim.env.HERDR_ENV = nil
assert(bridge.register(), "an app terminal must register its Neovim server")
assert(read().labels["herdr.nvim.server"] == vim.v.servername)
bridge.unregister()
assert(read().labels["herdr.nvim.server"] == "/parent.sock", "nested editors must restore the previous registration")
assert(bridge.register())
state = read()
state.labels["herdr.nvim.server"] = "/newer-editor.sock"
write(state)
bridge.unregister()
assert(read().labels["herdr.nvim.server"] == "/newer-editor.sock", "exit must not erase a newer registration")
print("PASS: scoped RPC registration, TUI exclusion, nested restore, ownership-safe cleanup")

local splits = require("smart-splits")
local spec = dofile(root .. "/lua/plugins/smart-splits.lua")[2]
splits.setup({ mux = spec.opts.mux, move = { at_edge = "stop" } })
assert(bridge.register())
local mappings = {}
for _, map in ipairs(spec.keys) do
  mappings[map[1]] = map[2]
end
vim.cmd("vsplit")
vim.cmd("wincmd h")
local left = vim.api.nvim_get_current_win()
mappings["<C-l>"]()
assert(vim.api.nvim_get_current_win() ~= left, "C-l must move to the real Neovim split first")
assert(#read().moves == 0, "internal split movement must not call the desktop app")
mappings["<C-l>"]()
assert(vim.deep_equal(read().moves, { "right" }), "at an edge, C-l must hand off to the desktop backend")
vim.cmd("only")
for _, pair in ipairs({ { "<C-h>", "left" }, { "<C-j>", "down" }, { "<C-k>", "up" } }) do
  mappings[pair[1]]()
  assert(read().moves[#read().moves] == pair[2], "edge handoff has the wrong direction")
end
vim.env.HERDR_PANE_ID = "w1:p1"
mappings["<C-h>"]()
assert(vim.deep_equal(read().tui_moves, { "left" }), "the old TUI wrapper must keep its original CLI path")
print("PASS: real Neovim split movement, all desktop edge directions, old TUI fallback")
vim.env.HERDR_PANE_ID = nil
require("smart-splits-herdr").setup(spec.dependencies[1].opts)
vim.env.HERDR_NAV_TEST_DELAY = "0.35"
local count = #read().moves
local cli_calls = read().app_calls or 0
mappings["<C-l>"]()
assert(#read().moves == count + 1, "the configured backend timeout must tolerate the Windows/WSL CLI boundary")
assert((read().app_calls or 0) == cli_calls, "desktop edge handoff must not start the slow Windows CLI")
vim.env.HERDR_NAV_TEST_DELAY = nil
state = read()
state.reject_navigation = true
write(state)
count = #read().moves
mappings["<C-l>"]()
assert(#read().moves == count, "a rejected or stale edge request must not move another pane")
bridge.unregister()
print("PASS: core transport avoids Windows CLI latency and handles rejected edge requests")
vim.fn.delete(directory, "rf")
