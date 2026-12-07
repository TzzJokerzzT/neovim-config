-- `:checkhealth projects` (S21): diagnose the storage, the session directory,
-- the selector backends and the optional integrations.

local M = {}

local function config()
  return require("projects.config").get()
end

local function writable(dir)
  if vim.fn.isdirectory(dir) == 0 then
    local ok = pcall(vim.fn.mkdir, dir, "p")
    if not ok or vim.fn.isdirectory(dir) == 0 then
      return false
    end
  end
  local probe = dir .. "/.projects-health"
  local fd = io.open(probe, "w")
  if not fd then
    return false
  end
  fd:close()
  os.remove(probe)
  return true
end

function M.check()
  vim.health.start("projects")

  local cfg = config()

  -- Storage
  if writable(cfg.data_dir) then
    vim.health.ok(string.format("data directory is writable: %s", cfg.data_dir))
  else
    vim.health.error(string.format("data directory is not writable: %s", cfg.data_dir))
  end

  local store = require("projects.store")
  local instance = store.new({ path = cfg.store_path }):load()
  if instance.load_error then
    vim.health.error(instance.load_error .. " (the registry will start empty)")
  elseif vim.fn.filereadable(cfg.store_path) == 1 then
    vim.health.ok(string.format("registry has %d projects", #instance:all()))
  else
    vim.health.ok("registry does not exist yet and will be created on first use")
  end

  -- Sessions
  if cfg.session.enabled then
    if writable(cfg.session_dir) then
      vim.health.ok(string.format("session directory is writable: %s", cfg.session_dir))
    else
      vim.health.error(string.format("session directory is not writable: %s", cfg.session_dir))
    end
  else
    vim.health.warn("sessions are disabled (session.enabled = false)")
  end

  -- Selector
  vim.health.ok("vim.ui.select is always available as the default selector")
  local available = require("projects.picker").available()
  for _, name in ipairs({ "snacks", "telescope", "fzf-lua" }) do
    if available[name] then
      vim.health.ok(string.format("%s is installed", name))
    else
      vim.health.ok(string.format("%s is not installed (optional)", name))
    end
  end

  -- Optional integrations
  if vim.fn.executable("git") == 1 then
    vim.health.ok("git is available for branch and status decoration")
  else
    vim.health.warn("git is not on PATH: the selector shows no branch information")
  end

  if cfg.remote.enabled then
    if vim.fn.executable("ssh") == 1 then
      vim.health.ok("ssh is available for remote projects")
    else
      vim.health.warn("ssh is not on PATH: remote projects cannot run commands")
    end
  end

  if vim.secure and vim.secure.read then
    vim.health.ok("vim.secure is available (local_config.secure can use Neovim's trust database)")
  else
    vim.health.warn("vim.secure is missing: project configs use the plugin's own hash trust")
  end

  if cfg.auto_switch then
    vim.health.ok("auto_switch is on: the cwd follows the buffer root")
  else
    vim.health.ok("auto_switch is off: the cwd only changes when a project is entered")
  end
end

return M
