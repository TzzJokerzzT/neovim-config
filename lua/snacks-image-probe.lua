-- Diagnostic probe: logs every kitty graphics request snacks.nvim makes.
--
-- Not loaded automatically. Enable it for one session with:
--   SNACKS_IMAGE_PROBE=1 nvim
-- or load it by hand inside a running nvim with:
--   :lua dofile(vim.fn.stdpath("config") .. "/lua/snacks-image-probe.lua")
--
-- Log file: /tmp/snacks-image.log — it grows by one line per request, so keep the
-- probe off when you are not debugging.

local log = "/tmp/snacks-image.log"
local ok, terminal = pcall(require, "snacks.image.terminal")

if not ok or not terminal then
  vim.notify("snacks-image-probe: image module not loaded yet, open a preview first", vim.log.levels.WARN)
  return
end

if terminal.__probed then
  vim.notify("snacks-image-probe: already active, log is " .. log, vim.log.levels.INFO)
  return
end

local orig = terminal.request

terminal.request = function(opts)
  local parts = {}
  for k, v in pairs(opts) do
    if k == "data" then
      local s = tostring(v)
      -- a `t=f` payload is the base64 of a path: short and useful, so keep it whole
      parts[#parts + 1] = (#s <= 200) and ("data=" .. s) or ("data=<" .. #s .. "B>")
    else
      parts[#parts + 1] = k .. "=" .. tostring(v)
    end
  end
  table.sort(parts)
  local file = io.open(log, "a")
  if file then
    file:write(table.concat(parts, " "), "\n")
    file:close()
  end
  return orig(opts)
end

terminal.__probed = true
vim.notify("snacks-image-probe: logging kitty requests to " .. log, vim.log.levels.INFO)
