--Triforce
return {
  "DrKJeff16/triforce.nvim",
  event = "VeryLazy", -- Load after startup
  dependencies = {
    "nvzone/volt",
  },
  lazy = true,
  config = function()
    require("triforce").setup({
      enabled = true, -- Enable/disable the entire plugin
      gamification_enabled = true, -- Enable XP, levels, achievements

      -- Notification settings
      notifications = {
        enabled = true, -- Master toggle for all notifications
        level_up = true, -- Show level up notifications
        achievements = true, -- Show achievement unlock notifications
      },

      -- Auto-save interval (in seconds)
      auto_save_interval = 300, -- Save stats every 5 minutes

      -- -- Add custom language support
      custom_languages = {
        javascript = { icon = "✨", name = "Javascript" },
        typescript = { icon = "🔷", name = "Typescript" },
        lua = { icon = "", name = "Lua" },
        -- Add more languages...
      },

      levels = {
        { level = 10, title = "Deku Scrub", icon = "🌱" },
        { level = 20, title = "Kokiri", icon = "🌳" },
        { level = 30, title = "Hylian Soldier", icon = "🗡️" },
        { level = 40, title = "Knight", icon = "⚔️" },
        { level = 50, title = "Royal Guard", icon = "🛡️" },
        { level = 60, title = "Master Swordsman", icon = "⚡" },
        { level = 70, title = "Hero of Time", icon = "🔺" },
        { level = 80, title = "Sage", icon = "✨" },
        { level = 90, title = "Triforce Bearer", icon = "🔱" },
        { level = 100, title = "Champion", icon = "👑" },
        { level = 120, title = "Divine Beast Pilot", icon = "🦅" },
        { level = 150, title = "Ancient Hero", icon = "🏛️" },
        { level = 180, title = "Legendary Warrior", icon = "⚜️" },
        { level = 200, title = "Goddess Chosen", icon = "🌟" },
        { level = 250, title = "Demise Slayer", icon = "💀" },
        { level = 300, title = "Eternal Legend", icon = "💫" },
      },

      -- Customize level progression (optional)
      level_progression = {
        tier_1 = { min_level = 1, max_level = 10, xp_per_level = 500 }, -- Levels 1-10
        tier_2 = { min_level = 11, max_level = 20, xp_per_level = 750 }, -- Levels 11-20
        tier_3 = { min_level = 21, max_level = 30, xp_per_level = 1250 }, -- Levels 21-30
        tier_4 = { min_level = 31, max_level = 40, xp_per_level = 2500 }, -- Levels 31-40
        tier_5 = { min_level = 41, max_level = 50, xp_per_level = 3750 }, -- Levels 41-50
        tier_6 = { min_level = 51, max_level = 60, xp_per_level = 5000 }, -- Levels 51-60
        tier_7 = { min_level = 61, max_level = 70, xp_per_level = 10000 }, -- Levels 61-70
        tier_8 = { min_level = 71, max_level = 80, xp_per_level = 12500 }, -- Levels 71-80
        tier_9 = { min_level = 81, max_level = 90, xp_per_level = 15000 }, -- Levels 81-90
        tier_10 = { min_level = 91, max_level = 100, xp_per_level = 25000 }, -- Levels 91-100
        tier_11 = { min_level = 101, max_level = 120, xp_per_level = 27500 }, -- Levels 101-120
        tier_12 = { min_level = 121, max_level = 150, xp_per_level = 29500 }, -- Levels 121-150
        tier_13 = { min_level = 151, max_level = 180, xp_per_level = 30000 }, -- Levels 151-180
        tier_14 = { min_level = 181, max_level = 200, xp_per_level = 31500 }, -- Levels 181-200
        tier_15 = { min_level = 201, max_level = 250, xp_per_level = 32500 }, -- Levels 201-250
        tier_16 = { min_level = 251, max_level = 300, xp_per_level = 33500 }, -- Levels 251-300
      },
      -- math.huge, xp_per_level
      -- Customize XP rewards (optional)
      xp_rewards = {
        char = 1, -- XP per character typed
        line = 1, -- XP per new line
        save = 50, -- XP per file save
      },
    })
  end,
}
