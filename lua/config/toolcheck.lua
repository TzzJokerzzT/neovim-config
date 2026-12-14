-- External tools this configuration needs, and how to report the missing ones.
--
-- lazy.nvim installs Neovim plugins only. `f:st` is the external `fs` binary
-- (a Rust TUI, here ~/.cargo/bin/fs), and it shells out to `fd` for its Find
-- pane and `rg` for its Search pane. A fresh machine can therefore have the
-- `<leader>fo` keymap and no working f:st at all.
--
-- M.required is what M.missing() reports. M.optional is documentation-in-code
-- for tools that improve the result but never block it, so the list has one
-- source of truth in the repository. Install commands and the machine-specific
-- traps live in doc/external-dependencies.md.
--
-- Called once at VimEnter from lua/config/autocmds.lua; specs in
-- tests/toolcheck_spec.lua.

local M = {}

---Tools without which f:st cannot work, in the order they are reported.
---@type string[]
M.required = { "fs", "fd", "rg" }

---Tools that improve the experience but never block anything. M.missing()
---ignores this table; it exists so the optional dependencies are documented in
---the same place as the required ones.
---@type table<string, string>
M.optional = {
  bat = "syntax-highlighted file previews in f:st",
  eza = "directory listings with icons in f:st previews",
  mm = "matchmaker fuzzy matching in the f:st prompt",
  kreuzberg = "text extraction for document previews in f:st",
  mediainfo = "media metadata in f:st previews",
  ["wl-copy"] = "remote clipboard copy on Wayland (lua/config/remote_clipboard.lua)",
  ["wl-paste"] = "remote clipboard read on Wayland (lua/config/remote_clipboard.lua)",
  mpv = "pomodoro break sound (lua/lib/pomodoro.lua)",
  playerctl = "spotify controls (lua/plugins/spotify.lua)",
}

---Which required tools are absent.
---@param check? fun(cmd: string): boolean returns true when the tool exists
---@return string[] missing tool names, in M.required order, empty when complete
function M.missing(check)
  if check == nil then
    check = function(cmd)
      return vim.fn.executable(cmd) == 1
    end
  end

  local missing = {}
  for _, cmd in ipairs(M.required) do
    if not check(cmd) then
      missing[#missing + 1] = cmd
    end
  end
  return missing
end

---The single line to show when tools are missing.
---@param missing string[] as returned by M.missing()
---@return string|nil message, or nil when nothing is missing
function M.message(missing)
  if missing == nil or #missing == 0 then
    return nil
  end

  return ("external tools missing: %s — `<leader>fo` will not open f:st; install them (see doc/external-dependencies.md)"):format(
    table.concat(missing, ", ")
  )
end

local reported = false

---Warn once per session when a required tool is missing. Never blocks startup.
---@return nil
function M.report()
  if reported then
    return
  end
  reported = true

  local message = M.message(M.missing())
  if message then
    vim.notify(message, vim.log.levels.WARN, { title = "f:st: external tools" })
  end
end

return M
