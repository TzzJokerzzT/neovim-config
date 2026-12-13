-- Local fix for two defects in snacks.nvim's image module, until upstream fixes them.
--
-- Reversible: delete this file and restart nvim. Nothing else is touched.
--
--  1. `M:del` iterates with `ipairs`, so `id` is the counter 1, 2, 3 … and the
--     delete carries `p = id` instead of the placement's real id. One session
--     logged 82 placement deletes, every one with `p=1`, while the placements held
--     ids 11..68: not one matched, so no placement was ever removed individually
--     and the leftovers stayed painted by the terminal.
--  2. `M:del` leaves `sent = true` after deleting the image, so placing the same
--     file again does not re-transmit pixels the terminal already dropped: the
--     image never comes back when you move away and return to it.
--
-- A third defect, `M.clear` emptying its table without telling the terminal,
-- cannot be fixed from outside the module (`images` is a local) and remains for
-- the upstream report.
--
-- Set SNACKS_IMAGE_PROBE=1 in the environment to also load the request probe that
-- logs every kitty graphics request to /tmp/snacks-image.log. It is off by default
-- because that file grows by a line per request.

if vim.g.snacks_image_fix == false then
  return
end

-- Headless runs (tests, scripts) have no preview to fix.
if #vim.api.nvim_list_uis() == 0 then
  return
end

local function install()
  local ok, image = pcall(require, "snacks.image.image")
  local ok_term, terminal = pcall(require, "snacks.image.terminal")
  if not (ok and ok_term) then
    return false
  end
  if image.__placement_fix then
    return true
  end

  function image.del(self, pid)
    local ids = pid and { pid } or vim.tbl_keys(self.placements)
    for _, id in ipairs(ids) do
      if self.placements[id] then
        terminal.request({ a = "d", d = "i", i = self.id, p = id })
        self.placements[id] = nil
      end
    end

    if not next(self.placements) then
      terminal.request({ a = "d", d = "i", i = self.id })
      self.sent = false
    end
  end

  image.__placement_fix = true
  return true
end

-- Snacks builds its image module on demand, so retry until it exists.
if not install() then
  local tries = 0
  local timer = assert(vim.uv.new_timer())
  timer:start(
    500,
    500,
    vim.schedule_wrap(function()
      tries = tries + 1
      if install() then
        timer:stop()
        timer:close()
      elseif tries >= 40 then
        timer:stop()
        timer:close()
      end
    end)
  )
end

if vim.env.SNACKS_IMAGE_PROBE == "1" then
  local probe = vim.fs.joinpath(vim.fn.stdpath("config"), "lua", "snacks-image-probe.lua")
  if vim.uv.fs_stat(probe) then
    dofile(probe)
  end
end
