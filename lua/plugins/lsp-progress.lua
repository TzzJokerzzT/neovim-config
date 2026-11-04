-- Native, aggregated LSP loading progress (Neovim 0.12 progress-message API).
--
-- Neovim core forwards every LSP "$/progress" notification as an LspProgress
-- autocmd. One message per (client, token) shows several bars for what the user
-- perceives as one loading phase, so we keep the active tokens in a table and
-- synthesize ONE progress message:
--   * percent: average of the active tokens that report a percentage.
--   * text:    newest task descriptors, deduplicated, "+N" for the rest.
--   * title:   the client name, or "LSP" when several clients are loading.
--   * status:  running while any token is open, success at 100 when none is.

local ui = require("vim._core.ui2")
local api = vim.api

ui.enable({ enable = true })

local augroup = api.nvim_create_augroup("user.lsp_progress", { clear = true })

local MSG_ID = "lsp.progress.aggregate"
local MAX_DESCRIPTORS = 2

--- Title of the last non-empty snapshot, reused when the bar closes.
local last_title

--- Open progress tokens, keyed by "<client_id>:<token>".
--- @type table<string, { client_id: integer, seq: integer, title?: string, message?: string, percentage?: integer }>
local active = {}
local seq = 0

--- Human readable description of one token ("title: message" when both exist).
--- @param entry { title?: string, message?: string }
--- @return string?
local function descriptor(entry)
  if entry.title and entry.message then
    return ("%s: %s"):format(entry.title, entry.message)
  end
  return entry.message or entry.title
end

--- Aggregate the still-open tokens into what the single progress message shows.
--- @return { text: string, title: string, percent: integer?, running: boolean }
local function snapshot()
  local entries, names, stale = {}, {}, {}

  for key, entry in pairs(active) do
    -- A client that exited never sends the matching "end": drop its tokens.
    local client = vim.lsp.get_client_by_id(entry.client_id)
    if client then
      entries[#entries + 1] = entry
      names[client.name or "LSP"] = true
    else
      stale[#stale + 1] = key
    end
  end

  for _, key in ipairs(stale) do
    active[key] = nil
  end

  table.sort(entries, function(a, b)
    return a.seq > b.seq
  end)

  local parts, seen, sum, counted, hidden = {}, {}, 0, 0, 0

  for _, entry in ipairs(entries) do
    if entry.percentage then
      sum = sum + entry.percentage
      counted = counted + 1
    end
    local text = descriptor(entry)
    if text and not seen[text] then
      seen[text] = true
      if #parts < MAX_DESCRIPTORS then
        parts[#parts + 1] = text
      else
        hidden = hidden + 1
      end
    end
  end

  local text = table.concat(parts, ", ")
  if hidden > 0 then
    text = ("%s +%d"):format(text, hidden)
  end

  local unique_names = vim.tbl_keys(names)
  local title = #unique_names == 1 and unique_names[1] or "LSP"

  return {
    text = text ~= "" and text or title,
    title = title,
    percent = counted > 0 and math.floor(sum / counted + 0.5) or nil,
    running = #entries > 0,
  }
end

api.nvim_create_autocmd("LspProgress", {
  group = augroup,
  callback = function(ev)
    local params = ev.data.params
    local value = params.value
    -- LSP allows arbitrary values (string/number) without title or percentage.
    if type(value) ~= "table" then
      return
    end

    local key = ("%d:%s"):format(ev.data.client_id, tostring(params.token))
    local finished = value.kind == "end"

    if finished then
      active[key] = nil
    else
      seq = seq + 1
      -- Core carries a "begin" title over to its report/end messages.
      local entry = active[key] or { client_id = ev.data.client_id }
      entry.seq = seq
      entry.title = value.title or entry.title
      entry.message = value.message
      entry.percentage = value.percentage
      active[key] = entry
    end

    local snap = snapshot()
    local opts = {
      id = MSG_ID,
      kind = "progress",
      source = "vim.lsp",
      title = snap.title,
      percent = snap.percent,
    }

    if not snap.running then
      -- Nothing left: close the bar instead of leaving a stale message open.
      opts.status = "success"
      opts.percent = 100
      opts.title = last_title or snap.title
      api.nvim_echo({ { "done" } }, false, opts)
      return
    end

    last_title = snap.title
    opts.status = "running"
    api.nvim_echo({ { snap.text } }, false, opts)
  end,
})

-- This module is config, not a plugin; lazy.nvim still requires a table here.
return {}
