-- f:st (fs) inside Neovim.
--
-- `fs` is an external TUI (https://squirreljetpack.github.io/fist-docs/). It
-- runs in a floating terminal, and on Accept it invokes whatever `--opener`
-- names with exactly one argument: the absolute path the user chose.
--
-- The path is never handed to a shell command line. `#`, `%` and `$` are
-- interpreted there, and `%` in particular fails silently (it expands to the
-- current buffer name and edits nothing). Instead the wrapper writes the path
-- into the choice file named by $FIST_CHOICE_FILE and calls back into this
-- Neovim with a fixed expression, which reads that file here.
--
-- Requires: fs in PATH, fd and rg for its Find/Search panes, snacks.nvim for
-- the float. Set up by lua/plugins/fist.lua; specs in tests/fist_spec.lua.

local M = {}

---Module default window style for the f:st float. Anything left unset falls
---back to the snacks `terminal` style, so an empty table changes nothing. The
---real configuration lives in lua/plugins/fist.lua, where every parameter is
---shipped commented out on purpose.
---Window style for the float, as a floor that lua/plugins/fist.lua may extend.
---What is not set falls back to the snacks `terminal` style. The keys here are
---the ones that must always work, so they are not left to configuration:
---fs owns the keyboard while it runs, so the escape hatch lives in terminal
---mode. `<C-t>` is free in f:st: its Ctrl keys cover 1-9, a-i, k, l, n-p, r,
---s, v, x, z, /, Esc and comma. Esc quits fs but leaves this window holding a dead terminal, which is
---why a second Esc used to be needed; this key kills the process and closes.
---@type snacks.win.Config
M.win = {
  keys = {
    {
      "<C-t>",
      function(self)
        M.kill(self)
      end,
      mode = "t",
      desc = "f:st: kill and close",
    },
  },
}

---Kill the fs process and close its window. Accepts a snacks window object or a
---plain window number, so it works both as a key handler and by hand.
---@param win? table|number
function M.kill(win)
  win = win or M._win

  local buf
  if type(win) == "table" then
    buf = win.buf
  elseif type(win) == "number" and vim.api.nvim_win_is_valid(win) then
    buf = vim.api.nvim_win_get_buf(win)
  end

  if buf and vim.api.nvim_buf_is_valid(buf) then
    local job = vim.b[buf].terminal_job_id
    if job then
      pcall(vim.fn.jobstop, job)
    end
  end

  if M._win == win then
    M._win = nil
  end
  if type(win) == "table" and type(win.close) == "function" then
    pcall(win.close, win)
  elseif type(win) == "number" and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

---Resolve the window config for one invocation: `opts.win` deep-merged over the
---module default, mutating neither.
---@param opts? { win?: table }
---@return table
function M.win_config(opts)
  return vim.tbl_deep_extend("force", {}, M.win, (opts and opts.win) or {})
end

local function wrapper()
  return vim.fs.joinpath(vim.fn.stdpath("config"), "scripts", "fist-open")
end

---The fs invocation, as data, so it can be asserted without spawning a TUI.
---@param opts? { dir?: string, args?: string[] }
---@return { argv: string[], cwd: string }
function M.cmd(opts)
  opts = opts or {}
  local argv = { "fs", "--opener", wrapper() }
  vim.list_extend(argv, opts.args or {})
  return { argv = argv, cwd = opts.dir or vim.fn.getcwd() }
end

---Directory to browse: the current file's directory when there is one,
---otherwise the working directory. `fs` reads a lone positional argument as a
---pattern, so the directory is always passed as cwd and never as an argument.
---@return string
function M.dir()
  local name = vim.api.nvim_buf_get_name(0)
  if name ~= "" and vim.uv.fs_stat(name) then
    return vim.fs.dirname(name)
  end
  return vim.fn.getcwd()
end

---@return string
local function choice_file()
  local path = vim.env.FIST_CHOICE_FILE
  if not path or path == "" then
    path = vim.fs.joinpath(vim.fn.stdpath("run"), "fist-choice-" .. vim.fn.getpid())
    vim.env.FIST_CHOICE_FILE = path
  end
  return path
end

---Close the float, if this module opened one that is still around.
function M.close()
  local win = M._win
  M._win = nil
  if win and vim.api.nvim_win_is_valid(win) then
    pcall(vim.api.nvim_win_close, win, true)
  end
end

---Read the accepted path and open it here. Called through `--remote-expr` from
---scripts/fist-open, so it must never throw: a broken bridge should leave the
---editor usable.
---@return string|nil opened path, or nil when there was nothing to open
function M.accept()
  M.close()

  local file = vim.env.FIST_CHOICE_FILE
  if not file or file == "" then
    return nil
  end
  local stat = vim.uv.fs_stat(file)
  if not stat or stat.size == 0 then
    return nil
  end

  local read_ok, lines = pcall(vim.fn.readfile, file, "b")
  if not read_ok or type(lines) ~= "table" or #lines == 0 then
    return nil
  end
  local chosen = lines[1]
  if not chosen or chosen == "" or not vim.uv.fs_stat(chosen) then
    return nil
  end

  local edit_ok, err = pcall(vim.cmd.edit, { args = { vim.fn.fnameescape(chosen) } })
  if not edit_ok then
    vim.notify("f:st: could not open " .. chosen .. ": " .. tostring(err), vim.log.levels.ERROR)
    return nil
  end
  return vim.api.nvim_buf_get_name(0)
end

---Open f:st in a floating terminal.
---@param opts? { dir?: string, args?: string[], win?: table }
---@return table|nil terminal handle
function M.open(opts)
  if vim.fn.executable("fs") ~= 1 then
    vim.notify("f:st: `fs` is not in PATH", vim.log.levels.WARN)
    return nil
  end

  local snacks_ok, Snacks = pcall(require, "snacks")
  if not snacks_ok then
    vim.notify("f:st: snacks.nvim is required for the floating terminal", vim.log.levels.ERROR)
    return nil
  end

  opts = opts or {}
  opts.dir = opts.dir or M.dir()

  local choice = choice_file()
  -- Truncate: a stale path from an earlier session must never be accepted.
  pcall(vim.fn.writefile, {}, choice)

  local spec = M.cmd(opts)
  M.close()

  local term = Snacks.terminal.open(spec.argv, {
    cwd = spec.cwd,
    env = { FIST_CHOICE_FILE = choice },
    interactive = true,
    win = M.win_config(opts),
  })
  M._win = (term and term.win) or vim.api.nvim_get_current_win()

  -- fs can also exit on its own (Esc, or a crash): close the window then too,
  -- so the float never stays behind holding a dead terminal. Accepting a file
  -- already went through M.accept(), which closed the window, so this is a
  -- no-op in that path.
  local win = M._win
  local buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_create_autocmd("TermClose", {
    buffer = buf,
    once = true,
    callback = function()
      if win and vim.api.nvim_win_is_valid(win) then
        pcall(vim.api.nvim_win_close, win, true)
      end
      if M._win == win then
        M._win = nil
      end
    end,
  })

  return term
end

---Return the normalized directory path if `buf` is a normal directory buffer,
---otherwise nil.
---@param buf integer
---@return string|nil
function M.dir_buffer(buf)
  if not buf or not vim.api.nvim_buf_is_valid(buf) then
    return nil
  end
  if vim.bo[buf].buftype ~= "" then
    return nil
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == "" or vim.fn.isdirectory(name) ~= 1 then
    return nil
  end
  return vim.fs.normalize(vim.fn.fnamemodify(name, ":p"))
end

local function replace_dir_buffer(buf)
  local target_win
  if vim.api.nvim_win_get_buf(0) == buf then
    target_win = vim.api.nvim_get_current_win()
  else
    target_win = vim.fn.bufwinid(buf)
  end

  if target_win > 0 and vim.api.nvim_win_is_valid(target_win) then
    local alt = vim.fn.bufnr("#")
    if alt > 0 and alt ~= buf and vim.api.nvim_buf_is_valid(alt) and vim.api.nvim_buf_is_loaded(alt) and not M.dir_buffer(alt) then
      vim.api.nvim_win_set_buf(target_win, alt)
    else
      local empty = vim.api.nvim_create_buf(true, false)
      vim.api.nvim_win_set_buf(target_win, empty)
    end
  end

  pcall(vim.api.nvim_buf_delete, buf, { force = true })
end

local function hijack_dir(buf, opts, group)
  local dir = M.dir_buffer(buf)
  if not dir then
    return false
  end

  replace_dir_buffer(buf)

  if vim.v.vim_did_enter == 0 then
    pcall(vim.cmd.cd, dir)
    vim.api.nvim_create_autocmd("VimEnter", {
      group = group,
      once = true,
      callback = function()
        vim.schedule(function()
          M.open({ dir = dir, win = opts.win })
        end)
      end,
    })
  else
    vim.schedule(function()
      M.open({ dir = dir, win = opts.win })
    end)
  end

  return true
end

---Register f:st as the default file explorer, disabling netrw and opening f:st
---whenever Neovim enters a directory buffer.
---@param opts? { win?: table }
function M.setup_explorer(opts)
  opts = opts or {}

  vim.g.loaded_netrw = 1
  vim.g.loaded_netrwPlugin = 1
  pcall(vim.api.nvim_del_augroup_by_name, "FileExplorer")

  local group = vim.api.nvim_create_augroup("fist_default_explorer", { clear = true })
  vim.api.nvim_create_autocmd("BufEnter", {
    group = group,
    callback = function(ev)
      hijack_dir(ev.buf, opts, group)
    end,
    desc = "f:st: open directory buffers in f:st",
  })

  hijack_dir(vim.api.nvim_get_current_buf(), opts, group)
end

return M
