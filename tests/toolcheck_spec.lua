-- Specs for the external tool check (lua/config/toolcheck.lua).
--
-- Run from the nvim config root:
--   nvim --clean -l tests/toolcheck_spec.lua
--
-- lazy.nvim installs Neovim plugins only. `f:st` is the external `fs` binary,
-- and it shells out to `fd` for its Find pane and `rg` for its Search pane, so
-- a machine can have the keymap and no working `<leader>fo`. This pins the
-- startup check that warns once in that case: the declared list, the message,
-- and the once-per-session notification.
--
-- Everything is asserted through the public interface: `M.required`,
-- `M.missing(check)`, `M.message(missing)` and `M.report()`. No file is read or
-- written; the "nothing exists" cases come from passing a checker, and PATH is
-- emptied for the notification test so the real machine is never modified.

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

local toolcheck = require("config.toolcheck")

-- ── R1: a complete machine reports nothing ────────────────────────────────
do
  eq(
    toolcheck.missing(function()
      return true
    end),
    {},
    "R1 missing() is empty when every required tool exists"
  )
end

-- ── R2: an empty machine reports every required tool, in order ────────────
do
  local missing = toolcheck.missing(function()
    return false
  end)
  eq(missing, { "fs", "fd", "rg" }, "R2 missing() lists fs, fd and rg in the declared order")
  eq(toolcheck.required, { "fs", "fd", "rg" }, "R2 required is the f:st chain: fs, fd, rg")
end

-- ── R3: only the missing tool is reported ─────────────────────────────────
do
  eq(
    toolcheck.missing(function(cmd)
      return cmd ~= "rg"
    end),
    { "rg" },
    "R3 missing() reports only rg when rg is the only one absent"
  )
end

-- ── R4: this host has the whole chain installed ───────────────────────────
-- fs is ~/.cargo/bin/fs here, fd and rg come from the package manager. This
-- sample uses the real default checker, not a stub.
do
  eq(toolcheck.missing(), {}, "R4 missing() is empty on this machine")
end

-- ── R5: nothing to report means no message ────────────────────────────────
do
  eq(toolcheck.message({}), nil, "R5 message() is nil when nothing is missing")
end

-- ── R6: the message is one actionable line ────────────────────────────────
do
  local msg = toolcheck.message({ "rg" })
  ok(type(msg) == "string", "R6 message() returns a string when a tool is missing", vim.inspect(msg))
  ok(
    msg ~= nil and msg:find("rg", 1, true) ~= nil,
    "R6 the message names the missing tool",
    vim.inspect(msg)
  )
  ok(
    msg ~= nil and msg:find("doc/external-dependencies.md", 1, true) ~= nil,
    "R6 the message points at doc/external-dependencies.md",
    vim.inspect(msg)
  )
  eq(
    msg ~= nil and select(2, msg:gsub("\n", "")) or -1,
    0,
    "R6 the message is a single line"
  )
end

-- ── R7: report() notifies at most once per session ────────────────────────
-- PATH is emptied so that the default checker sees nothing installed; the
-- module flag, not the environment, is what suppresses the second call.
do
  local original_notify = vim.notify
  local original_path = vim.env.PATH
  local calls = {}

  vim.notify = function(message, level)
    calls[#calls + 1] = { message = message, level = level }
  end
  vim.env.PATH = "/nonexistent-toolcheck-spec"

  local first_ok, first_err = pcall(toolcheck.report)
  local second_ok, second_err = pcall(toolcheck.report)

  vim.notify = original_notify
  vim.env.PATH = original_path

  ok(first_ok and second_ok, "R7 report() never throws", tostring(first_err) .. tostring(second_err))
  eq(#calls, 1, "R7 two report() calls notify once")
  ok(
    calls[1] and calls[1].level == vim.log.levels.WARN,
    "R7 the notification is a warning",
    vim.inspect(calls[1])
  )
  eq(
    calls[1] and calls[1].message,
    toolcheck.message({ "fs", "fd", "rg" }),
    "R7 the notification is the missing-tools message"
  )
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
