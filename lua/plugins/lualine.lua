-- Lazy load wakatime and pomodoro
local timer = nil
local cached_time = "0m"
local pomodoro = nil
local pomodoro_loaded = false

local function update_wakatime()
  local handle = io.popen("wakatime-cli --today 2>/dev/null")
  if handle then
    local result = handle:read("*a")
    handle:close()
    if result and result ~= "" then
      cached_time = result:gsub("\n", ""):gsub("hours?", "h"):gsub("minutes?", "m")
    end
  end
end

-- Función para lualine - lazy init wakatime
local function wakatime_status()
  if not timer then
    timer = vim.loop.new_timer()
    timer:start(0, 300000, vim.schedule_wrap(update_wakatime))
  end
  return cached_time
end

-- Lazy load pomodoro only when needed
local function ensure_pomodoro_loaded()
  if not pomodoro_loaded then
    pomodoro = require("lib.pomodoro")
    pomodoro.setup()
    pomodoro_loaded = true
  end
end

-- Función para mostrar el estado del Pomodoro en lualine
local function pomodoro_status()
  ensure_pomodoro_loaded()
  return pomodoro.get_status()
end

-- Lualine
return {
  "nvim-lualine/lualine.nvim",
  event = "VeryLazy", -- Load this plugin on the 'VeryLazy' event
  requires = { "nvim-tree/nvim-web-devicons", opt = true }, -- Optional dependency for icons
  lazy = true, -- Load this plugin lazily
  opts = {
    options = {
      theme = "iceberg_dark", -- Set the theme for lualine
      icons_enabled = true, -- Enable icons in the statusline
      section_separators = { left = "", right = "" },
      component_separators = { left = "", right = "" },
    },
    sections = {
      lualine_a = {
        {
          "mode", -- Display the current mode
          icon = "󰞇", -- Set the icon for the mode
        },
      },
      lualine_x = {
        function()
          return require("triforce.lualine").level()
        end,
        function()
          return require("triforce.lualine").streak()
        end,
        function()
          return require("triforce.lualine").session_time()
        end,
        function()
          return require("triforce.lualine").achievements()
        end,
        {
          pomodoro_status,
          icon = "",
          color = function()
            -- Ensure pomodoro is loaded before accessing it
            ensure_pomodoro_loaded()
            local status = pomodoro.get_status()
            if status:find("WORK") then
              return { fg = "#ff6b6b" } -- Red for work time
            elseif status:find("BREAK") then
              return { fg = "#51cf66" } -- Green for break time
            elseif status:find("STANDBY") then
              return { fg = "#ffd43b" } -- Yellow for standby
            else
              return { fg = "#74c0fc" } -- Blue for idle
            end
          end,
        },
        { wakatime_status, icon = "⏱️" },
        "filetype",
      },
    },
  },
}
