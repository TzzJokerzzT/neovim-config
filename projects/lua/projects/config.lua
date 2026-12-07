-- Configuration: one table of defaults, one deep merge, one validator.
--
-- `require("projects.config").setup(opts)` is what `require("projects").setup()`
-- calls; everything else in the plugin reads the active table through `get()`.
-- Validation happens at setup time so a typo fails loudly instead of silently
-- disabling a feature.

local M = {}

---@class ProjectsDesign
---@field layout "float"|"split"|"dropdown"
---@field width number fraction for float/dropdown, columns for split
---@field height number fraction for float/dropdown, lines for split
---@field border string
---@field title string
---@field winblend number
---@field zindex number
---@field preview boolean
---@field preview_ratio number
---@field icons table
---@field keymaps table
---@field row fun(entry: table, ctx: table): string

M.defaults = {
  -- cwd change scope on enter (S4)
  scope = "global", -- global | tab | window

  -- root markers (S1)
  roots = {
    ".git",
    ".hg",
    ".svn",
    "package.json",
    "Cargo.toml",
    "go.mod",
    "pyproject.toml",
    "setup.py",
    "composer.json",
    "Gemfile",
    "pubspec.yaml",
    "mix.exs",
    "build.zig",
    "Makefile",
    "CMakeLists.txt",
    "*.csproj",
    "*.sln",
    "build.gradle",
    "pom.xml",
    "deno.json",
    "bun.lockb",
  },

  -- where the upward search stops (nil = filesystem root)
  stop = nil,

  -- persistence (S2)
  data_dir = nil, -- defaults to vim.fn.stdpath("data") .. "/projects"
  store_file = "projects.json",

  -- sessions (S7)
  session = {
    enabled = true,
    dir = "sessions",
    format = "mksession", -- only mksession is implemented
    options = "buffers,curdir,folds,help,tabpages,winpos,winsize",
  },

  -- selector (S3, S8)
  picker = "ui", -- ui | window | telescope | fzf-lua | snacks | auto
  picker_options = {},

  -- autocmd (S13)
  auto_switch = false,

  -- monorepos (S17)
  workspaces = {
    enabled = true,
    manifests = { "package.json", "pnpm-workspace.yaml", "go.work", "Cargo.toml" },
  },

  -- folder scanning (S9); paths are only used by :ProjectScan, never at startup
  scan = {
    paths = {},
    depth = 4,
    ignored = { "node_modules", ".git", ".venv", "target", "dist", "build", ".cache" },
  },

  -- hooks (S12)
  hooks = {
    on_enter = {},
    on_leave = {},
  },

  -- per-project config with trust (S14)
  local_config = {
    enabled = true,
    files = { ".nvim.lua", ".project.json" },
    trust = "ask", -- ask | always | never
    secure = false, -- read .nvim.lua through vim.secure.read
  },

  -- tasks (S15)
  tasks = {
    defaults = {},
    terminal = {
      position = "botright",
      size = 12,
      direction = "horizontal", -- horizontal | vertical
      auto_close = false,
    },
  },

  -- git status in the selector (S16)
  git = {
    enabled = true,
    ttl = 5, -- seconds
  },

  -- remote projects (S18)
  remote = {
    enabled = true,
    ssh_args = { "-o", "BatchMode=yes", "-o", "ConnectTimeout=5" },
  },

  -- statusline (S20)
  statusline = {
    icon = "󰉋",
    format = "{icon} {name}",
  },

  -- selector window design (S25)
  design = {
    layout = "float", -- float | split | dropdown
    width = 0.62,
    height = 0.55,
    border = "rounded",
    position = "botright",
    separators = { cursor = "> ", blank = "  ", field = " " },
    title = " Projects ",
    winblend = 0,
    zindex = 60,
    preview = false,
    preview_ratio = 0.45,
    rows = nil, -- function(entry, ctx) -> string, overrides the default row
    icons = {
      pinned = "\u{f02e}",
      current = "\u{f111}",
      git = "\u{e725}",
      dirty = "+",
      tag = "\u{f02b}",
      files = "\u{f15c}",
      remote = "\u{f109}",
      note = "\u{f040}",
      todo = "\u{f00c}",
    },
    keymaps = {
      open = { "<CR>" },
      preview = { "<Tab>" },
      pin = { "p" },
      tag = { "t" },
      note = { "n" },
      files = { "f" },
      tasks = { "x" },
      workspace = { "w" },
      delete = { "d" },
      filter = { "/" },
      close = { "q", "<Esc>" },
    },
  },

  -- preview pane (S8)
  preview = {
    readme = true,
    tree = true,
    tree_depth = 2,
    max_lines = 200,
    readme_names = { "README.md", "README.org", "README.txt", "README", "readme.md" },
  },
}

local SCOPES = { global = true, tab = true, window = true }
local PICKERS = { ui = true, window = true, telescope = true, ["fzf-lua"] = true, snacks = true, auto = true }
local LAYOUTS = { float = true, split = true, dropdown = true }
local SESSION_FORMATS = { mksession = true }
local TRUST_MODES = { ask = true, always = true, never = true }

local function is_list(value)
  if type(value) ~= "table" then
    return false
  end
  local count = 0
  for key in pairs(value) do
    if type(key) ~= "number" then
      return false
    end
    count = count + 1
  end
  return count > 0 and count == #value
end

-- Deep merge where lists are replaced wholesale instead of merged by index.
local function merge(base, override)
  local result = {}
  for key, value in pairs(base) do
    if type(value) == "table" then
      result[key] = merge(value, {})
    else
      result[key] = value
    end
  end
  for key, value in pairs(override or {}) do
    if type(value) == "table" and type(result[key]) == "table" and not is_list(value) and not is_list(result[key]) then
      result[key] = merge(result[key], value)
    elseif type(value) == "table" then
      result[key] = merge(value, {})
    else
      result[key] = value
    end
  end
  return result
end

local function one_of(value, allowed, name, hint)
  if not allowed[value] then
    local list = vim.tbl_keys(allowed)
    table.sort(list)
    error(
      string.format("[projects] invalid %s %q: expected one of %s%s", name, tostring(value), table.concat(list, ", "), hint or ""),
      0
    )
  end
end

local function validate(config)
  one_of(config.scope, SCOPES, "scope")
  one_of(config.picker, PICKERS, "picker")
  one_of(config.design.layout, LAYOUTS, "design.layout")
  one_of(config.session.format, SESSION_FORMATS, "session.format")
  one_of(config.local_config.trust, TRUST_MODES, "local_config.trust")

  if type(config.roots) ~= "table" or #config.roots == 0 then
    error("[projects] invalid roots: expected a non-empty list of patterns", 0)
  end
  for _, pattern in ipairs(config.roots) do
    if type(pattern) ~= "string" then
      error("[projects] invalid roots: every entry must be a string", 0)
    end
  end

  for _, name in ipairs({ "on_enter", "on_leave" }) do
    local hooks = config.hooks[name]
    if type(hooks) == "function" then
      config.hooks[name] = { hooks }
    elseif type(hooks) ~= "table" then
      error(string.format("[projects] invalid hooks.%s: expected a function or a list of functions", name), 0)
    end
    for _, hook in ipairs(config.hooks[name]) do
      if type(hook) ~= "function" then
        error(string.format("[projects] invalid hooks.%s: every entry must be a function", name), 0)
      end
    end
  end

  for name, command in pairs(config.tasks.defaults or {}) do
    if type(command) ~= "string" and type(command) ~= "table" and type(command) ~= "function" then
      error(string.format("[projects] invalid tasks.defaults.%s: expected a command string, list or function", name), 0)
    end
  end

  return config
end

function M.resolve(opts)
  local config = merge(M.defaults, opts)
  config.data_dir = config.data_dir or (vim.fn.stdpath("data") .. "/projects")
  config.store_path = config.store_path or (config.data_dir .. "/" .. config.store_file)
  config.session_dir = config.session_dir or (config.data_dir .. "/" .. config.session.dir)
  validate(config)
  return config
end

local active

function M.setup(opts)
  active = M.resolve(opts)
  return active
end

function M.get()
  if not active then
    active = M.resolve({})
  end
  return active
end

-- Public for other plugins and specs: resolve without touching the active table.
M.merge = merge

return M
