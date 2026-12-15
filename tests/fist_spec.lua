-- Specs for the f:st bridge (lua/lib/fist.lua and scripts/fist-open).
--
-- Run from the nvim config root:
--   nvim --clean -l tests/fist_spec.lua
--
-- The bridge has one contract, verified against the real `fs` binary in
-- /tmp during design: `fs --opener <program>` invokes the program with exactly
-- one argument (the absolute path) and inherits fs's cwd. The program must get
-- that path back into the running Neovim without ever putting it on a command
-- line, because `#`, `%` and `$` are interpreted there.
--
-- Everything here is asserted through the public interface: `M.cmd()`,
-- `M.accept()` and the real `scripts/fist-open` process talking to a real
-- Neovim server. No module internals are inspected.
--
-- Not covered here, because it needs the real `fs` binary and a live TUI: the
-- final acceptance run, done once by hand and recorded here for reproduc­ibility.
-- Under the full config, in a scratch directory holding one file:
--   require("lib.fist").open({ dir = <dir> })
--   vim.wait(3000, function() return false end)   -- vim.uv.sleep blocks the
--                                                 -- event loop and the pty is
--                                                 -- never drained, which makes
--                                                 -- this look broken
--   vim.api.nvim_chan_send(vim.b.terminal_job_id, "\r")
--   vim.wait(4000, function() return false end)
-- Expect: the buffer becomes the chosen file (buftype ""), the file's lines are
-- there and no floating window remains. Observed result: 21 painted lines in
-- the float, file opened, 0 floats left.

vim.opt.rtp:prepend(vim.fn.getcwd())

local failures, total = {}, 0

local function eq(actual, expected, name)
  total = total + 1
  if vim.deep_equal(actual, expected) then
    return true
  end
  failures[#failures + 1] = string.format(
    "%s\n  --- expected ---\n%s\n  --- actual ---\n%s",
    name,
    vim.inspect(expected),
    vim.inspect(actual)
  )
  return false
end

local function ok(cond, name, detail)
  total = total + 1
  if cond then
    return true
  end
  failures[#failures + 1] = detail and (name .. "\n  --- detail ---\n" .. tostring(detail)) or name
  return false
end

local function write_file(path, contents)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile({ contents }, path)
end

local function wait_for_socket(sock, ms)
  local deadline = vim.uv.now() + ms
  while vim.uv.now() < deadline do
    if vim.uv.fs_stat(sock) then
      return true
    end
    vim.uv.sleep(50)
  end
  return false
end

local root = vim.fn.getcwd()
local wrapper = root .. "/scripts/fist-open"
local fist = require("lib.fist")

-- ── S1: the fs invocation never puts a path on the command line ───────────
do
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  local spec = fist.cmd({ dir = dir })

  eq(spec.cwd, dir, "S1 cwd is the directory fs may browse")
  ok(vim.fs.basename(spec.argv[1]) == "fs", "S1 the binary is fs", vim.inspect(spec.argv))
  ok(
    vim.tbl_contains(spec.argv, "--opener"),
    "S1 --opener is passed so fs returns the selection",
    vim.inspect(spec.argv)
  )
  local opener
  for i, a in ipairs(spec.argv) do
    if a == "--opener" then
      opener = spec.argv[i + 1]
    end
  end
  eq(opener, wrapper, "S1 the opener is the shipped wrapper")
  ok(
    vim.fn.filereadable(opener) == 1,
    "S1 the wrapper exists and is a file",
    opener
  )
  ok(
    vim.fn.executable(opener) == 1,
    "S1 the wrapper is executable",
    opener
  )
  ok(
    not vim.iter(spec.argv):any(function(a)
      return a == dir
    end),
    "S1 the browsed directory is cwd, not a positional (which fs may read as a pattern)",
    vim.inspect(spec.argv)
  )
end

-- ── S2: pane subcommands go through, as `fs` subcommands ──────────────────
do
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  eq(
    fist.cmd({ dir = dir, args = { ":fd" } }).argv,
    { "fs", "--opener", wrapper, ":fd" },
    "S2 the find pane is requested with the fs :fd subcommand"
  )
  eq(
    fist.cmd({ dir = dir, args = { ":rg" } }).argv,
    { "fs", "--opener", wrapper, ":rg" },
    "S2 the search pane is requested with the fs :rg subcommand"
  )
end

-- ── S3: accepting a choice my-way-or-highway filename works ──────────────
do
  local choice = vim.fn.tempname() .. ".choice"
  local hostile = vim.fn.tempname() .. "/con#nu%me$ro 'x' (1) & [2].txt"
  write_file(hostile, "hostile")
  vim.fn.writefile({ hostile }, choice)
  vim.env.FIST_CHOICE_FILE = choice

  local okaccept, result = pcall(fist.accept)
  ok(okaccept, "S3 accept does not throw on a host filename", tostring(result))
  eq(result, hostile, "S3 accept returns the chosen path")
  eq(vim.api.nvim_buf_get_name(0), hostile, "S3 accept edits that exact file")
  eq(vim.bo.buftype, "", "S3 the file lands in a normal buffer, not a terminal")
end

-- ── S4: no choice file means no crash ────────────────────────────────────
do
  vim.env.FIST_CHOICE_FILE = vim.fn.tempname() .. ".missing"
  local before = vim.api.nvim_buf_get_name(0)
  local okaccept, result = pcall(fist.accept)
  ok(okaccept, "S4 accept does not throw when the choice file is missing", tostring(result))
  eq(result, nil, "S4 accept reports no choice instead of inventing one")
  eq(vim.api.nvim_buf_get_name(0), before, "S4 a failed accept leaves the current buffer alone")
end

-- ── S5: end to end, the real wrapper reaches a real Neovim server ────────
do
  local choice = vim.fn.tempname() .. ".choice"
  local sock = vim.fn.tempname() .. ".sock"
  -- The probe server carries FIST_CHOICE_FILE because in production the
  -- process that spawns fs *is* the server: lua/lib/fist.lua sets the variable
  -- with vim.env, so the parent, the float and the wrapper all share it.
  local server = vim.fn.jobstart({
    "nvim",
    "--headless",
    "--listen",
    sock,
    "-u",
    "NONE",
    "--cmd",
    "set rtp+=" .. root,
  }, { env = { FIST_CHOICE_FILE = choice } })
  ok(server > 0, "S5 the probe server started", tostring(server))
  ok(wait_for_socket(sock, 10000), "S5 the probe server is listening", sock)

  local dir = vim.fn.tempname()
  local hostile = dir .. "/con#nu%me$ro 'x'.txt"
  write_file(hostile, "end to end")

  local job = vim.fn.jobstart({ wrapper, hostile }, {
    env = { NVIM = sock, FIST_CHOICE_FILE = choice },
  })
  local code = vim.fn.jobwait({ job }, 15000)[1]
  eq(code, 0, "S5 the wrapper exits 0")

  eq(
    vim.fn.readfile(choice)[1],
    hostile,
    "S5 the wrapper handed the exact path to Neovim through the choice file"
  )

  vim.uv.sleep(300)
  local opened = vim.fn.system({ "nvim", "--server", sock, "--remote-expr", 'expand("%:p")' })
  eq(vim.trim(opened), hostile, "S5 the server opened that exact file, not a truncated or expanded one")

  vim.fn.jobstop(server)
  vim.fn.jobwait({ server }, 3000)
end

-- ── S6: the wrapper degrades without a server instead of failing silently ─
do
  local choice = vim.fn.tempname() .. ".choice"
  local dir = vim.fn.tempname()
  local target = dir .. "/plain.txt"
  write_file(target, "plain")
  local job = vim.fn.jobstart({ wrapper, target }, {
    env = { NVIM = "", FIST_CHOICE_FILE = choice },
  })
  local code = vim.fn.jobwait({ job }, 10000)[1]
  ok(code ~= 0, "S6 without a server the wrapper does not pretend success", tostring(code))
  ok(
    vim.fn.filereadable(choice) == 0,
    "S6 without a server no choice file is written for nobody to read",
    choice
  )
end

-- ── S7: window style is configurable and never mutates the caller ──────────
do
  -- The module default is no longer empty: it owns the keys that must always
  -- work (S8). What must stay untouched is the *style*, which is what the user
  -- configures in lua/plugins/fist.lua.
  local defaults = fist.win_config()
  ok(
    defaults.border == nil and defaults.title == nil and defaults.width == nil,
    "S7 with no style the float keeps the snacks window defaults",
    vim.inspect(vim.tbl_keys(defaults))
  )

  local resolved = fist.win_config({ win = { border = "double", title = " f:st " } })
  eq(resolved.border, "double", "S7 an explicit border reaches the window config")
  eq(resolved.title, " f:st ", "S7 an explicit title reaches the window config")

  -- The module default is a floor, not a replacement: uncommenting one key in
  -- the shipped default must not drop the ones a call passes.
  local before = vim.deepcopy(fist.win)
  fist.win = { wo = { winblend = 0 }, border = "rounded" }
  local merged = fist.win_config({ win = { border = "double", wo = { wrap = false } } })
  eq(merged.border, "double", "S7 the call wins over the module default")
  eq(merged.wo.winblend, 0, "S7 the module default survives a nested call override")
  eq(merged.wo.wrap, false, "S7 nested call keys are merged, not replaced")
  fist.win = before

  local caller = { border = "double", wo = { wrap = false } }
  local snapshot = vim.deepcopy(caller)
  fist.win_config({ win = caller })
  eq(caller, snapshot, "S7 resolving the style leaves the caller's table untouched")
end

-- ── S8: one key kills the process and closes the float ────────────────────
-- Esc inside fs quits fs but leaves the floating window holding a dead
-- terminal, so a second Esc is needed to get rid of it. The default therefore
-- carries a terminal-mode key that does both, and the module exposes M.kill.
do
  local kill_spec
  for _, spec in ipairs(fist.win.keys or {}) do
    if spec[1] == "<C-t>" then
      kill_spec = spec
    end
  end
  ok(kill_spec ~= nil, "S8 the module default maps a single kill-and-close key", vim.inspect(fist.win))
  eq(kill_spec and kill_spec.mode, "t", "S8 that key lives in terminal mode, where fs owns the keyboard")
  eq(type(kill_spec and kill_spec[2]), "function", "S8 that key runs a command, not a bare action name")

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_call(buf, function()
    vim.fn.termopen({ "sleep", "30" })
  end)
  vim.wait(1500, function()
    return vim.b[buf].terminal_job_id ~= nil
  end, 20)
  local job = vim.b[buf].terminal_job_id
  ok(job ~= nil, "S8 a terminal job is running for the kill check", tostring(job))

  local closed = false
  local okkill, killerr = pcall(fist.kill, { buf = buf, close = function()
    closed = true
  end })
  ok(okkill, "S8 kill does not throw", tostring(killerr))
  ok(closed, "S8 kill closes the window it was given")
  vim.wait(1000, function()
    return false
  end, 20)
  local alive = pcall(vim.fn.jobpid, job) and vim.fn.jobpid(job) or 0
  eq(alive, 0, "S8 kill stopped the process")
end

-- ── S9: setup_explorer disables netrw and leaves regular files alone ───────
do
  local regular = vim.fn.tempname() .. "/plain.lua"
  write_file(regular, "return 1")
  vim.cmd.edit(vim.fn.fnameescape(regular))
  local regular_buf = vim.api.nvim_get_current_buf()

  fist.setup_explorer({ win = { border = "rounded" } })
  fist.setup_explorer({ win = { border = "rounded" } })

  eq(vim.g.loaded_netrw, 1, "S9 setup_explorer disables netrw")
  eq(vim.g.loaded_netrwPlugin, 1, "S9 setup_explorer disables netrwPlugin")
  eq(fist.dir_buffer(regular_buf), nil, "S9 dir_buffer returns nil for a regular file")

  local orig_open = fist.open
  local called = false
  fist.open = function()
    called = true
  end

  local other = vim.fn.tempname() .. "/other.lua"
  write_file(other, "return 2")
  vim.cmd.edit(vim.fn.fnameescape(other))
  vim.wait(100, function()
    return called
  end, 10)
  fist.open = orig_open

  eq(called, false, "S9 opening a regular file does not trigger f:st")
end

-- ── S10: startup directory buffer (`nvim <dir>`) is hijacked before VimEnter ─
do
  local base = vim.fn.tempname()
  local work_cwd = base .. "/cwd"
  local dir = base .. "/startup_dir"
  local init_lua = base .. "/init.lua"
  local out_file = base .. "/result.json"

  vim.fn.mkdir(work_cwd, "p")
  vim.fn.mkdir(dir, "p")
  local norm_dir = vim.fs.normalize(vim.fn.fnamemodify(dir, ":p"))

  local init_src = ([[
vim.opt.rtp:prepend(%q)
vim.cmd.cd(%q)
local fist = require("lib.fist")
local did_enter_at_setup = vim.v.vim_did_enter
local opened = nil
local opened_before_vim_enter = false
fist.open = function(o)
  opened = o
end
fist.setup_explorer({ win = { border = "rounded" } })

vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    opened_before_vim_enter = (opened ~= nil)
    vim.schedule(function()
      vim.wait(300, function()
        return opened ~= nil
      end, 10)
      local dir_buf_deleted = true
      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(b) and fist.dir_buffer(b) == %q then
          dir_buf_deleted = false
        end
      end
      local report = {
        did_enter_at_setup = did_enter_at_setup,
        opened_before_vim_enter = opened_before_vim_enter,
        cwd_is_startup = vim.fs.normalize(vim.fn.getcwd()) == %q,
        dir_buf_deleted = dir_buf_deleted,
        cur_buf_is_dir = fist.dir_buffer(vim.api.nvim_get_current_buf()) ~= nil,
        opened_dir = opened and opened.dir or nil,
        opened_border = opened and opened.win and opened.win.border or nil,
      }
      vim.fn.writefile({ vim.json.encode(report) }, %q)
      vim.cmd("qa!")
    end)
  end,
})
]]):format(root, work_cwd, norm_dir, norm_dir, out_file)

  vim.fn.writefile(vim.split(init_src, "\n", { plain = true }), init_lua)

  local job = vim.fn.jobstart({
    "nvim",
    "--headless",
    "--clean",
    "-u",
    init_lua,
    dir,
  })
  local code = vim.fn.jobwait({ job }, 10000)[1]
  eq(code, 0, "S10 headless startup-dir child exited cleanly")

  local raw = vim.fn.filereadable(out_file) == 1 and vim.fn.readfile(out_file)[1] or "{}"
  local decoded_ok, report = pcall(vim.json.decode, raw)
  ok(decoded_ok, "S10 child wrote valid JSON report", raw)
  report = type(report) == "table" and report or {}

  eq(report.did_enter_at_setup, 0, "S10 setup_explorer ran before VimEnter")
  eq(report.opened_before_vim_enter, false, "S10 f:st waits until VimEnter before opening")
  eq(report.cwd_is_startup, true, "S10 startup directory hijack updates cwd")
  eq(report.dir_buf_deleted, true, "S10 directory buffer is deleted after hijack")
  eq(report.cur_buf_is_dir, false, "S10 current buffer is not a directory buffer")
  eq(report.opened_dir, norm_dir, "S10 VimEnter passes the startup directory to f:st")
  eq(report.opened_border, "rounded", "S10 VimEnter forwards the configured window options")
end

-- ── S11: live session :edit <dir> after VimEnter keeps cwd and opens f:st ──
do
  local base = vim.fn.tempname()
  local work_cwd = base .. "/cwd"
  local target_dir = base .. "/sub"
  local file_in_cwd = work_cwd .. "/init.txt"
  local out_file = base .. "/result.json"
  local child_script = base .. "/child.lua"

  vim.fn.mkdir(work_cwd, "p")
  vim.fn.mkdir(target_dir, "p")
  write_file(file_in_cwd, "hello")

  local norm_cwd = vim.fs.normalize(vim.fn.fnamemodify(work_cwd, ":p"))
  local norm_target = vim.fs.normalize(vim.fn.fnamemodify(target_dir, ":p"))

  local script_src = ([[
vim.opt.rtp:prepend(%q)
vim.cmd.cd(%q)
local fist = require("lib.fist")
fist.setup_explorer({ win = { border = "rounded" } })

vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    vim.schedule(function()
      vim.cmd.edit(vim.fn.fnameescape(%q))
      local prev_buf = vim.api.nvim_get_current_buf()
      local opened = nil
      fist.open = function(o)
        opened = o
      end
      vim.cmd.edit(vim.fn.fnameescape(%q))
      vim.wait(300, function()
        return opened ~= nil
      end, 10)
      local dir_buf_deleted = true
      for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_is_valid(b) and fist.dir_buffer(b) == %q then
          dir_buf_deleted = false
        end
      end
      local report = {
        did_enter = vim.v.vim_did_enter,
        cwd_unchanged = vim.fs.normalize(vim.fn.getcwd()) == %q,
        restored_prev_buf = vim.api.nvim_get_current_buf() == prev_buf,
        dir_buf_deleted = dir_buf_deleted,
        opened_dir = opened and opened.dir or nil,
        opened_border = opened and opened.win and opened.win.border or nil,
      }
      vim.fn.writefile({ vim.json.encode(report) }, %q)
      vim.cmd("qa!")
    end)
  end,
})
]]):format(root, work_cwd, file_in_cwd, target_dir, norm_target, norm_cwd, out_file)

  vim.fn.writefile(vim.split(script_src, "\n", { plain = true }), child_script)

  local job = vim.fn.jobstart({
    "nvim",
    "--headless",
    "--clean",
    "-u",
    "NONE",
    "-S",
    child_script,
  })
  local code = vim.fn.jobwait({ job }, 10000)[1]
  eq(code, 0, "S11 headless live-session child exited cleanly")

  local raw = vim.fn.filereadable(out_file) == 1 and vim.fn.readfile(out_file)[1] or "{}"
  local decoded_ok, report = pcall(vim.json.decode, raw)
  ok(decoded_ok, "S11 child wrote valid JSON report", raw)
  report = type(report) == "table" and report or {}

  eq(report.did_enter, 1, "S11 child ran after VimEnter")
  eq(report.cwd_unchanged, true, "S11 live :edit <dir> does not change cwd")
  eq(report.restored_prev_buf, true, "S11 live :edit <dir> restores previous buffer")
  eq(report.dir_buf_deleted, true, "S11 live :edit <dir> deletes the directory buffer")
  eq(report.opened_dir, norm_target, "S11 live :edit <dir> opens f:st in the target directory")
  eq(report.opened_border, "rounded", "S11 live :edit <dir> preserves configured window style")
end

-- ── summary ───────────────────────────────────────────────────────────────
if #failures > 0 then
  print(("\n%d/%d checks failed\n"):format(#failures, total))
  for _, f in ipairs(failures) do
    print("✗ " .. f .. "\n")
  end
  os.exit(1)
end

print(("all %d checks passed"):format(total))
os.exit(0)
