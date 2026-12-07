-- Shared helpers for the projects plugin specs.
--
-- Specs run headless from the plugin root:
--   nvim -l tests/core_spec.lua
--
-- Every assertion goes through the public interface. Nothing here reaches into
-- module internals or module-local state.

local M = { failures = {}, total = 0, current = "?" }

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p:h:h")
vim.opt.runtimepath:prepend(root)

local function trim(s)
  return (tostring(s):gsub("^%s*\n", ""):gsub("%s+$", ""))
end

function M.section(name)
  M.current = name
  if os.getenv("PROJECTS_SPEC_DEBUG") then
    io.stderr:write("== " .. name .. "\n")
    io.stderr:flush()
  end
end

function M.ok(cond, name)
  M.total = M.total + 1
  if cond then
    return true
  end
  M.failures[#M.failures + 1] = string.format("[%s] %s", M.current, name)
  return false
end

function M.eq(actual, expected, name)
  return M.ok(
    trim(actual) == trim(expected),
    string.format("%s\n  --- expected ---\n%s\n  --- actual ---\n%s", name, trim(expected), trim(actual))
  )
end

function M.error_from(fn, pattern)
  local ok, err = pcall(fn)
  if ok then
    return M.ok(false, "expected an error matching " .. pattern)
  end
  return M.ok(tostring(err):find(pattern) ~= nil, string.format("error %q should match %q", tostring(err), pattern))
end

-- A throwaway directory per spec, removed by `finish()`.
function M.tmpdir()
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir, "p")
  return dir
end

function M.write(path, lines)
  vim.fn.mkdir(vim.fn.fnamemodify(path, ":h"), "p")
  vim.fn.writefile(type(lines) == "table" and lines or { lines }, path)
end

function M.finish()
  local passed = M.total - #M.failures
  if #M.failures == 0 then
    io.write(string.format("\nOK  %d/%d passed\n", passed, M.total))
    os.exit(0)
  end
  io.write(string.format("\nFAIL %d/%d passed\n\n", passed, M.total))
  for _, failure in ipairs(M.failures) do
    io.write("- " .. failure .. "\n\n")
  end
  os.exit(1)
end

return M
