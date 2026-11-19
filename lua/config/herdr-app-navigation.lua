-- Advertise this editor's RPC endpoint to the personal Herdr app navigation mod.
-- Core labels travel with the terminal, including over the Windows/WSL connection.
local M = {}
local registration
local pending = false
local sequence = 0

local function core(args)
  local argv = { "hc" }
  vim.list_extend(argv, args)
  local result = vim.system(argv, { text = true, timeout = 1500 }):wait()
  if result.code ~= 0 then
    error("Herdr navigation: " .. (result.stderr or "hc failed"))
  end
  return vim.json.decode(result.stdout)
end

function M.register()
  if registration then
    return true
  end
  if vim.env.HERDR_ENV == "1" or (vim.env.HERDR_PANE_ID or "") ~= "" then
    return false -- Keep the existing TUI integration independent.
  end
  local terminal = vim.env.HC_TERMINAL_ID
  if not terminal or terminal == "" then
    return false
  end
  local facts = core({ "get", terminal, "--json" })
  if not facts.labels or not facts.labels["herdr.space"] then
    return false -- A core terminal is not necessarily displayed in Herdr app.
  end
  local server = vim.v.servername
  if server == "" then
    server = vim.fn.serverstart()
  end
  core({ "label", terminal, "herdr.nvim.server=" .. server, "herdr.nvim.request=", "herdr.nvim.reply=" })
  registration = {
    terminal = terminal,
    server = server,
    previous = facts.labels["herdr.nvim.server"],
    previous_request = facts.labels["herdr.nvim.request"],
    previous_reply = facts.labels["herdr.nvim.reply"],
  }
  return true
end

function M.unregister()
  if not registration then
    return
  end
  local owned = registration
  registration = nil
  local facts = core({ "get", owned.terminal, "--json" })
  if facts.labels and facts.labels["herdr.nvim.server"] == owned.server then
    core({
      "label",
      owned.terminal,
      "herdr.nvim.server=" .. (owned.previous or ""),
      "herdr.nvim.request=" .. (owned.previous_request or ""),
      "herdr.nvim.reply=" .. (owned.previous_reply or ""),
    })
  end
end

local function safely(callback)
  local ok, err = pcall(callback)
  if not ok then
    vim.notify(tostring(err), vim.log.levels.WARN, { title = "Herdr navigation" })
  end
end

local function move(direction)
  if not registration or pending then
    return false
  end
  pending = true
  local ok, handled = pcall(function()
    sequence = sequence + 1
    local id = tostring(vim.fn.getpid()) .. ":" .. tostring(vim.uv.hrtime()) .. ":" .. sequence
    local request = { id = id, direction = direction, server = registration.server, at = os.time() * 1000 }
    core({ "label", registration.terminal, "herdr.nvim.request=" .. vim.json.encode(request) })
    local response
    local acknowledged = vim.wait(1000, function()
      local labels = core({ "get", registration.terminal, "--json" }).labels or {}
      local raw = labels["herdr.nvim.reply"]
      if raw then
        local reply = vim.json.decode(raw)
        if reply.id == id then
          response = reply
          return true
        end
      end
      return false
    end, 20)
    if not acknowledged then
      error("Herdr app did not acknowledge navigation; select the vim-aware layout")
    end
    return response.handled == true
  end)
  pending = false
  if not ok then
    vim.notify(tostring(handled), vim.log.levels.WARN, { title = "Herdr navigation" })
  end
  return ok and handled or false
end

-- Keep the community backend's detection, TUI support and health checks, but
-- use the controller's core connection for desktop moves. A Windows CLI
-- round-trip costs ~400ms here; an acknowledged core-label request avoids the
-- four CLI launches the upstream desktop move otherwise needs.
function M.backend(upstream)
  return {
    name = upstream.name .. "-core-transport",
    protocol_version = upstream.protocol_version,
    detect = upstream.detect,
    activate = upstream.activate,
    health = upstream.health,
    resize = upstream.resize,
    move = function(direction, opts)
      if upstream.mode() == "app" then
        return move(direction)
      end
      return upstream.move(direction, opts)
    end,
  }
end

function M.setup()
  if M.initialized then
    return
  end
  M.initialized = true
  local group = vim.api.nvim_create_augroup("HerdrAppNavigation", { clear = true })
  local function start()
    -- Headless configuration checks must not label the caller's live terminal.
    if #vim.api.nvim_list_uis() > 0 then
      safely(M.register)
    end
  end
  if vim.v.vim_did_enter == 1 then
    vim.schedule(start)
  else
    vim.api.nvim_create_autocmd("VimEnter", { group = group, once = true, callback = start })
  end
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = group,
    callback = function()
      safely(M.unregister)
    end,
  })
end

return M
