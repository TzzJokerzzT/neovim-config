-- User commands. Kept thin on purpose: every command calls into
-- `require("projects")` and the API does the work, so other plugins get the
-- same behaviour through Lua.
--
-- This file is also what makes the plugin usable without lazy.nvim; with lazy,
-- the spec's `cmd` list defers it until the first command runs.

if vim.g.loaded_projects_plugin == 1 then
  return
end
vim.g.loaded_projects_plugin = 1

local function api()
  return require("projects")
end

local function notify(message, level)
  vim.notify("[projects] " .. message, level or vim.log.levels.INFO)
end

---Project to act on: the one that owns the buffer, else the cwd root.
---@return table|nil
local function target()
  local current = api().current()
  if current then
    return current
  end
  local root = api().detect_root(vim.api.nvim_buf_get_name(0))
    or api().detect_root(vim.fn.getcwd())
  if not root then
    return nil
  end
  return api().add(root)
end

local function require_target()
  local entry = target()
  if not entry then
    notify("no project here: run :ProjectAdd <path> or :ProjectScan", vim.log.levels.WARN)
  end
  return entry
end

local function complete_projects(lead)
  local matches = {}
  for _, entry in ipairs(api().list()) do
    if entry.path:sub(1, #lead) == lead then
      matches[#matches + 1] = entry.path
    end
  end
  table.sort(matches)
  return matches
end

local function complete_tasks(lead)
  local entry = target()
  if not entry then
    return {}
  end
  local matches = {}
  for name in pairs(api().tasks.definitions(entry)) do
    if name:sub(1, #lead) == lead then
      matches[#matches + 1] = name
    end
  end
  table.sort(matches)
  return matches
end

vim.api.nvim_create_user_command("Projects", function(opts)
  local options = {}
  if opts.args ~= "" then
    local known = { ui = true, window = true, telescope = true, ["fzf-lua"] = true, snacks = true, auto = true }
    if known[opts.args] then
      options.picker = opts.args
    else
      options.query = opts.args
    end
  end
  api().select(options)
end, {
  nargs = "?",
  desc = "Projects: select and enter a project",
})

vim.api.nvim_create_user_command("ProjectAdd", function(opts)
  local path = opts.args ~= "" and vim.fn.expand(opts.args) or nil
  if not path then
    local buffer = vim.api.nvim_buf_get_name(0)
    path = api().detect_root(buffer) or vim.fn.getcwd()
  end
  local entry = api().add(path)
  notify(string.format("registered %s", entry.name))
end, {
  nargs = "?",
  complete = "dir",
  desc = "Projects: register a directory (or the current project)",
})

vim.api.nvim_create_user_command("ProjectRemove", function(opts)
  local path = opts.args ~= "" and vim.fn.expand(opts.args) or nil
  local entry = path and api().get(path) or target()
  if not entry then
    notify("nothing to remove", vim.log.levels.WARN)
    return
  end
  if api().remove(entry) then
    notify(string.format("removed %s (the directory was not touched)", entry.name))
  else
    notify(string.format("%s was not registered", entry.name), vim.log.levels.WARN)
  end
end, {
  nargs = "?",
  complete = function(lead)
    return complete_projects(lead)
  end,
  desc = "Projects: remove a project from the registry",
})

vim.api.nvim_create_user_command("ProjectScan", function(opts)
  local paths = opts.fargs and #opts.fargs > 0 and opts.fargs or api().config().scan.paths or {}
  if #paths == 0 then
    paths = { vim.fn.getcwd() }
  end
  local result = api().scan(paths)
  notify(string.format("scanned %d path(s): %d new project(s)", #paths, result.added))
end, {
  nargs = "*",
  complete = "dir",
  desc = "Projects: discover repositories under the given folders",
})

vim.api.nvim_create_user_command("ProjectPin", function()
  local entry = require_target()
  if not entry then
    return
  end
  local updated = api().pin(entry.path, not entry.pinned)
  notify(string.format("%s %s", updated.pinned and "pinned" or "unpinned", updated.name))
end, {
  desc = "Projects: toggle the pin of the current project",
})

vim.api.nvim_create_user_command("ProjectTag", function(opts)
  local entry = require_target()
  if not entry then
    return
  end
  local tag = vim.trim(opts.args)
  if tag == "" then
    local tags = entry.tags or {}
    notify(#tags > 0 and table.concat(tags, ", ") or "no tags")
    return
  end
  local updated = api().tag(entry.path, tag)
  notify(string.format("%s tags: %s", updated.name, table.concat(updated.tags, ", ")))
end, {
  nargs = "?",
  desc = "Projects: list tags, or add one to the current project",
})

vim.api.nvim_create_user_command("ProjectFiles", function(opts)
  local entry = require_target()
  if not entry then
    return
  end
  local action, argument = opts.args:match("^(%S+)%s*(.*)$")
  action = action or "list"
  local file = argument ~= "" and argument or nil

  if action == "list" then
    local files = api().files("list", entry.path)
    if #files == 0 then
      notify("no pinned files for " .. entry.name)
      return
    end
    vim.ui.select(files, { prompt = "Pinned files" }, function(choice)
      if choice then
        vim.cmd.edit(vim.fn.fnameescape(entry.path .. "/" .. choice))
        vim.cmd("lcd " .. vim.fn.fnameescape(entry.path))
      end
    end)
    return
  end

  if not file then
    file = vim.api.nvim_buf_get_name(0)
    if file == "" then
      notify("no file to pin", vim.log.levels.WARN)
      return
    end
  end
  if action == "add" then
    api().files("add", entry.path, file)
    notify("pinned " .. file)
  elseif action == "remove" then
    api().files("remove", entry.path, file)
    notify("unpinned " .. file)
  else
    notify("usage: :ProjectFiles [add|remove|list] [file]", vim.log.levels.ERROR)
  end
end, {
  nargs = "*",
  complete = function(lead)
    local subcommands = { "add", "remove", "list" }
    local matches = vim.tbl_filter(function(name)
      return name:sub(1, #lead) == lead
    end, subcommands)
    return matches
  end,
  desc = "Projects: pinned files (add, remove, list)",
})

vim.api.nvim_create_user_command("ProjectNote", function(opts)
  local entry = require_target()
  if not entry then
    return
  end
  if vim.trim(opts.args) == "" then
    notify(entry.notes ~= "" and entry.notes or "no notes for " .. entry.name)
    return
  end
  api().notes(entry.path, opts.args)
  notify("note saved")
end, {
  nargs = "*",
  desc = "Projects: read or write the current project notes",
})

vim.api.nvim_create_user_command("ProjectTodo", function(opts)
  local entry = require_target()
  if not entry then
    return
  end
  local text = vim.trim(opts.args)
  if text == "" then
    local todos = api().todo(entry.path)
    if #todos == 0 then
      notify("no todos for " .. entry.name)
      return
    end
    vim.ui.select(todos, {
      prompt = "TODOs " .. entry.name,
      format_item = function(todo)
        return string.format("%s %s", todo.done and "[x]" or "[ ]", todo.text)
      end,
    }, function() end)
    return
  end
  api().todo(entry.path, text)
  notify("todo added")
end, {
  nargs = "*",
  desc = "Projects: list or add a TODO",
})

vim.api.nvim_create_user_command("ProjectTask", function(opts)
  local entry = require_target()
  if not entry then
    return
  end
  local name = vim.trim(opts.args)
  if name == "" then
    local definitions = api().tasks.definitions(entry)
    local names = vim.tbl_keys(definitions)
    table.sort(names)
    if #names == 0 then
      notify("no tasks: declare them in .project.json or setup({ tasks = { defaults = ... } })", vim.log.levels.WARN)
      return
    end
    vim.ui.select(names, { prompt = "Task for " .. entry.name }, function(choice)
      if choice then
        api().tasks.run(entry, choice)
      end
    end)
    return
  end
  if not api().tasks.run(entry, name) then
    notify(string.format("task %q is not defined", name), vim.log.levels.WARN)
  end
end, {
  nargs = "?",
  complete = function(lead)
    return complete_tasks(lead)
  end,
  desc = "Projects: run build, test, run or any declared task in a terminal",
})

vim.api.nvim_create_user_command("ProjectWorkspace", function(opts)
  local entry = require_target()
  if not entry then
    return
  end
  local workspaces = api().workspaces(entry.path)
  if #workspaces == 0 then
    notify("no workspaces declared under " .. entry.path)
    return
  end
  local function enter(workspace)
    api().add(workspace)
    api().open(workspace)
  end
  local wanted = vim.trim(opts.args)
  if wanted ~= "" then
    for _, workspace in ipairs(workspaces) do
      if workspace.name == wanted then
        enter(workspace)
        return
      end
    end
    notify(string.format("no workspace %q", wanted), vim.log.levels.WARN)
    return
  end
  vim.ui.select(workspaces, {
    prompt = "Workspaces of " .. entry.name,
    format_item = function(workspace)
      return workspace.name
    end,
  }, function(choice)
    if choice then
      enter(choice)
    end
  end)
end, {
  nargs = "?",
  desc = "Projects: enter a monorepo subproject",
})

vim.api.nvim_create_user_command("ProjectSession", function(opts)
  local entry = require_target()
  if not entry then
    return
  end
  local action = vim.trim(opts.args)
  local session = api().session
  if action == "save" then
    notify(session.save(entry) and "session saved" or "session could not be saved", vim.log.levels.WARN)
  elseif action == "restore" then
    notify(session.restore(entry) and "session restored" or "no session to restore", vim.log.levels.WARN)
  elseif action == "delete" then
    notify(session.delete(entry) and "session deleted" or "no session to delete", vim.log.levels.WARN)
  elseif action == "path" then
    notify(session.path(entry))
  else
    notify("usage: :ProjectSession [save|restore|delete|path]", vim.log.levels.ERROR)
  end
end, {
  nargs = "?",
  complete = function(lead)
    return vim.tbl_filter(function(name)
      return name:sub(1, #lead) == lead
    end, { "save", "restore", "delete", "path" })
  end,
  desc = "Projects: manage the session of the current project",
})
