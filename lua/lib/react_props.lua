-- react_props: floating panel with the props of the React component under the cursor.
--
-- Parses the jsx/tsx node under the cursor with vim.treesitter and shows two
-- things (S2):
--
--   USAGE     every prop passed at the JSX site, with its source text
--   DECLARED  the prop signature of the component, when it is defined in this
--             same buffer, contrasted against what the site passes
--
-- Resolution never leaves the buffer (S4): no import following, no LSP, no
-- shell. When the definition is not here, the panel says so (S5) instead of
-- inventing a signature.
--
-- API:
--   require("lib.react_props").collect(bufnr?, row?, col?) -> model, reason
--     row 0-indexed line, col 0-indexed byte column; both default to the cursor
--     model.component   "Button"
--     model.props       { { name, value, kind } | { kind = "spread", spread } }
--     model.definition  { kind, line, type_name, declared = { { name, type, optional } } }
--     model.reason      why `definition` is nil
--
--   require("lib.react_props").render(model, reason) -> string[]  panel body
--   require("lib.react_props").toggle(opts)                      open or close
--   require("lib.react_props").open(lines) -> winid
--   require("lib.react_props").close() -> boolean

local M = {}

local NS = vim.api.nvim_create_namespace("react_props")

-- nvim filetype -> the tree-sitter language that can parse it as JSX.
local FT_LANG = {
  javascriptreact = "javascript",
  typescriptreact = "tsx",
  javascript = "javascript",
  typescript = "typescript",
}

local state = { win = nil, buf = nil }

-- ─────────────────────────────── tree helpers ───────────────────────────────

--- Text of a node in its buffer.
local function text(node, bufnr)
  return vim.treesitter.get_node_text(node, bufnr)
end

--- Depth-first visit of every named node. `fn` returning false stops the walk.
local function walk(root, fn)
  local stack = { root }
  while #stack > 0 do
    local node = table.remove(stack)
    if fn(node) == false then
      return
    end
    for i = node:named_child_count() - 1, 0, -1 do
      stack[#stack + 1] = node:named_child(i)
    end
  end
end

--- The parser for a buffer, or nil plus the reason it cannot be parsed as JSX.
local function parser_for(bufnr)
  local ft = vim.bo[bufnr].filetype
  local lang = FT_LANG[ft]
  if not lang then
    return nil, ("no JSX parser for filetype '%s'"):format(ft == "" and "none" or ft)
  end
  local ok, parser = pcall(vim.treesitter.get_parser, bufnr, lang)
  if not ok or not parser then
    return nil, ("no tree-sitter parser available for '%s'"):format(lang)
  end
  return parser
end

--- The JSX element under `row`/`col`, ascending from the smallest enclosing node.
--- Returns the node holding the attributes and its kind.
local function jsx_element_at(root, row, col)
  local node = root:named_descendant_for_range(row, col, row, col)
  while node do
    local kind = node:type()
    if kind == "jsx_self_closing_element" then
      return node, "self-closing"
    elseif kind == "jsx_opening_element" then
      return node, "element"
    elseif kind == "jsx_element" then
      local open_tag = node:field("open_tag")[1]
      if open_tag then
        return open_tag, "element"
      end
    end
    node = node:parent()
  end
end

-- ──────────────────────────────── extraction ────────────────────────────────

--- Strip the braces of a jsx_expression: `{go}` -> `go`.
local function expression_body(node, bufnr)
  return (text(node, bufnr):gsub("^{%s*", ""):gsub("%s*}$", ""))
end

--- The props passed at the JSX site, in source order.
local function usage_props(element, bufnr)
  local props = {}
  for child in element:iter_children() do
    local kind = child:type()
    if kind == "jsx_attribute" then
      local name_node, value_node
      for sub in child:iter_children() do
        if not sub:named() then
          -- skip `=`, `?` and other anonymous tokens
        elseif not name_node then
          name_node = sub
        else
          value_node = value_node or sub
        end
      end
      if name_node then
        local value
        if value_node then
          if value_node:type() == "jsx_expression" then
            value = expression_body(value_node, bufnr)
          else
            value = text(value_node, bufnr)
          end
        end
        props[#props + 1] = { name = text(name_node, bufnr), value = value, kind = "attribute" }
      end
    elseif kind == "jsx_expression" then
      -- a spread: `{...rest}` has no jsx_attribute wrapper
      local body = expression_body(child, bufnr)
      local spread = body:match("^%.%.%.(.*)$")
      if spread then
        props[#props + 1] = { kind = "spread", spread = vim.trim(spread) }
      end
    end
  end
  return props
end

--- Names bound by a destructuring pattern: `{ a, b = 1, c: alias, ...rest }`.
local function pattern_names(pattern, bufnr)
  local names = {}
  if not pattern then
    return names
  end
  for child in pattern:iter_children() do
    local kind = child:type()
    if kind == "shorthand_property_identifier_pattern" then
      names[#names + 1] = text(child, bufnr)
    elseif kind == "object_assignment_pattern" then
      local left = child:field("left")[1]
      if left then
        names[#names + 1] = text(left, bufnr)
      end
    elseif kind == "pair_pattern" then
      local key = child:field("key")[1]
      if key then
        names[#names + 1] = text(key, bufnr)
      end
    end
  end
  return names
end

--- The type name a type_annotation points at: `: Props` and `: React.FC<Props>`.
local function annotation_type_name(annotation, bufnr)
  if not annotation then
    return nil
  end
  for child in annotation:iter_children() do
    local kind = child:type()
    if kind == "type_identifier" then
      return text(child, bufnr)
    elseif kind == "generic_type" then
      local args = child:field("type_arguments")[1]
      if args then
        for arg in args:iter_children() do
          if arg:type() == "type_identifier" then
            return text(arg, bufnr)
          end
        end
      end
    end
  end
  return nil
end

--- Declared props of one property_signature: name, type text, optionality.
local function declared_from_signature(signature, bufnr)
  local out = {}
  for child in signature:iter_children() do
    local kind = child:type()
    if kind == "property_signature" then
      local name_node = child:field("name")[1]
      if name_node then
        local name = text(name_node, bufnr)
        local annotation = child:field("type")[1]
        local raw = text(child, bufnr)
        local before_colon = raw:match("^([^:]*)") or ""
        out[#out + 1] = {
          name = name,
          -- `: string` -> `string`, keeping union and function types readable
          type = annotation and vim.trim((text(annotation, bufnr):gsub("^:%s*", ""))) or nil,
          optional = before_colon:find("?", 1, true) ~= nil,
        }
      end
    end
  end
  return out
end

--- The interface_body / object_type node of a same-buffer props type.
local function find_props_type(root, type_name, bufnr)
  local body
  walk(root, function(node)
    local kind = node:type()
    if kind == "interface_declaration" or kind == "type_alias_declaration" then
      local name_node = node:field("name")[1]
      if name_node and text(name_node, bufnr) == type_name then
        body = node:field("body")[1] or node:field("value")[1]
        if body then
          return false
        end
      end
    end
    return true
  end)
  return body
end

--- The component definition in this buffer, if any (S4: nothing else is read).
local function find_definition(root, component, bufnr)
  local short = component:match("([%w_$]+)$") or component
  local found
  walk(root, function(node)
    local kind = node:type()
    local name_node, params, declarator_type

    if kind == "function_declaration" then
      name_node = node:field("name")[1]
      params = node:field("parameters")[1]
      if name_node and text(name_node, bufnr) == short then
        found = { kind = "function", node = node, params = params, line = node:start() + 1 }
        return false
      end
    elseif kind == "variable_declarator" then
      name_node = node:field("name")[1]
      local value = node:field("value")[1]
      declarator_type = node:field("type")[1]
      if name_node and value and text(name_node, bufnr) == short then
        local value_kind = value:type()
        if value_kind == "arrow_function" or value_kind == "function_expression" then
          found = {
            kind = value_kind == "arrow_function" and "arrow" or "function",
            node = node,
            params = value:field("parameters")[1],
            annotation = declarator_type,
            line = node:start() + 1,
          }
          return false
        end
      end
    elseif kind == "class_declaration" then
      name_node = node:field("name")[1]
      if name_node and text(name_node, bufnr) == short then
        found = { kind = "class", node = node, declared = {}, line = node:start() + 1 }
        return false
      end
    end
    return true
  end)
  return found
end

--- Resolve the definition's prop signature and its declared props.
local function describe_definition(root, definition, bufnr)
  if definition.kind == "class" then
    return definition
  end

  -- The declared type can sit on the parameter (`(p: Props)`) or, for
  -- `const B: React.FC<Props> = ...`, on the declarator itself.
  local annotation
  local names = {}
  local params = definition.params
  if params then
    for param in params:iter_children() do
      local kind = param:type()
      if kind == "required_parameter" or kind == "optional_parameter" then
        local pattern = param:field("pattern")[1]
        annotation = annotation or param:field("type")[1]
        if pattern then
          if pattern:type() == "object_pattern" then
            vim.list_extend(names, pattern_names(pattern, bufnr))
          elseif pattern:type() == "identifier" then
            names[#names + 1] = text(pattern, bufnr)
          end
        end
        break
      elseif kind == "identifier" then
        -- a bare arrow parameter: `(props) => ...`
        names[#names + 1] = text(param, bufnr)
        break
      end
    end
  end
  annotation = definition.annotation and definition.annotation:child(1) or annotation

  local type_name = annotation_type_name(annotation, bufnr)
  local declared = {}
  if type_name then
    local body = find_props_type(root, type_name, bufnr)
    if body then
      declared = declared_from_signature(body, bufnr)
    end
  end

  -- Untyped destructuring still tells us the prop names.
  if #declared == 0 and #names > 0 then
    for _, name in ipairs(names) do
      declared[#declared + 1] = { name = name, type = nil, optional = false }
    end
  end

  definition.type_name = type_name
  definition.declared = declared
  return definition
end

-- ──────────────────────────────── the model ────────────────────────────────

--- Parse the JSX element at `row`/`col` of `bufnr` into a render model.
---@return table|nil model, string|nil reason
function M.collect(bufnr, row, col)
  bufnr = bufnr or vim.api.nvim_get_current_buf()
  if not vim.api.nvim_buf_is_valid(bufnr) then
    return nil, "buffer is not valid"
  end
  if row == nil or col == nil then
    local cursor = vim.api.nvim_win_get_cursor(0)
    row, col = row or (cursor[1] - 1), col or cursor[2]
  end

  local parser, parser_reason = parser_for(bufnr)
  if not parser then
    return nil, parser_reason
  end

  local ok, tree = pcall(function()
    return parser:parse()[1]
  end)
  if not ok or not tree then
    return nil, "the buffer could not be parsed as JSX"
  end

  local root = tree:root()
  local element, element_kind = jsx_element_at(root, row, col)
  if not element then
    return nil, "cursor is not on a JSX element"
  end

  local name_node = element:field("name")[1]
  if not name_node then
    return nil, "the JSX element under the cursor has no component name"
  end

  local model = {
    component = text(name_node, bufnr),
    kind = element_kind,
    line = element:start() + 1,
    props = usage_props(element, bufnr),
  }

  local definition = find_definition(root, model.component, bufnr)
  if definition then
    model.definition = describe_definition(root, definition, bufnr)
    if #model.definition.declared == 0 then
      model.reason = ("no props signature found for %s in this buffer"):format(model.component)
    end
  else
    model.reason = ("%s is not defined in this buffer"):format(model.component)
  end

  return model
end

-- ──────────────────────────────── rendering ────────────────────────────────

local function rule(width)
  return string.rep("─", width)
end

local function padded(s, width)
  return s .. string.rep(" ", math.max(0, width - vim.fn.strdisplaywidth(s)))
end

M.render = function(model, reason)
  if not model then
    return {
      "React Props",
      "",
      reason or "nothing to show under the cursor",
    }
  end

  local lines = {
    ("%s  ·  line %d  ·  %s element"):format(model.component, model.line, model.kind),
  }

  -- USAGE ───────────────────────────────────────────────────────────────
  local attributes, spreads = 0, 0
  for _, prop in ipairs(model.props or {}) do
    if prop.kind == "spread" then
      spreads = spreads + 1
    else
      attributes = attributes + 1
    end
  end

  local count = ("%d prop%s"):format(attributes, attributes == 1 and "" or "s")
  if spreads > 0 then
    count = count .. (", %d spread%s"):format(spreads, spreads == 1 and "" or "s")
  end
  lines[#lines + 1] = rule(vim.fn.strdisplaywidth(lines[1]))
  lines[#lines + 1] = "USAGE  (" .. count .. ")"

  -- one shared name column, wide enough for the longest prop at this site
  local name_width = 10
  for _, prop in ipairs(model.props or {}) do
    local label = prop.kind == "spread" and prop.spread or prop.name
    if label then
      name_width = math.max(name_width, vim.fn.strdisplaywidth(label) + 2)
    end
  end

  if #(model.props or {}) == 0 then
    lines[#lines + 1] = "  (no props passed)"
  end
  for _, prop in ipairs(model.props or {}) do
    if prop.kind == "spread" then
      lines[#lines + 1] = "  {..." .. prop.spread .. "}"
    elseif prop.value == nil then
      lines[#lines + 1] = "  " .. prop.name
    else
      lines[#lines + 1] = "  " .. padded(prop.name, name_width) .. prop.value
    end
  end

  -- DECLARED ────────────────────────────────────────────────────────────
  lines[#lines + 1] = ""
  local definition = model.definition
  if not definition or #(definition.declared or {}) == 0 then
    lines[#lines + 1] = "DECLARED  " .. (model.reason or "no props signature found in this buffer")
    return lines
  end

  local source = definition.type_name
  if source then
    lines[#lines + 1] = ("DECLARED  %s  ·  %s, line %d"):format(source, definition.kind, definition.line)
  else
    lines[#lines + 1] = ("DECLARED  destructured params  ·  %s, line %d"):format(definition.kind, definition.line)
  end

  local passed = {}
  for _, prop in ipairs(model.props or {}) do
    if prop.kind ~= "spread" then
      passed[prop.name] = true
    end
  end
  local declared_names = {}
  for _, declared in ipairs(definition.declared) do
    declared_names[declared.name] = true
  end

  local declared_width = 12
  for _, declared in ipairs(definition.declared) do
    declared_width = math.max(declared_width, vim.fn.strdisplaywidth(declared.name) + 2)
  end

  for _, declared in ipairs(definition.declared) do
    local status
    if passed[declared.name] then
      status = "passed"
    elseif spreads > 0 then
      -- a spread could be supplying it: never claim it is missing
      status = "maybe"
    elseif declared.optional then
      -- declared but not passed, and the component does not require it
      status = "absent"
    else
      status = "missing"
    end
    local suffix = declared.type and (": " .. declared.type) or ""
    if declared.optional then
      suffix = suffix .. (suffix == "" and "optional" or "  (optional)")
    end
    lines[#lines + 1] = "  " .. padded(status, 9) .. padded(declared.name, declared_width) .. suffix
  end

  for _, prop in ipairs(model.props or {}) do
    if prop.kind ~= "spread" and not declared_names[prop.name] then
      lines[#lines + 1] = "  " .. padded("extra", 9) .. padded(prop.name, declared_width) .. "(not declared)"
    end
  end

  return lines
end

-- ───────────────────────────── the floating panel ─────────────────────────────

--- Close the panel if it is open. Safe to call at any time.
function M.close()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    vim.api.nvim_win_close(state.win, true)
  end
  state.win, state.buf = nil, nil
  return true
end

--- Open a floating window holding `lines` next to the cursor.
function M.open(lines)
  M.close()

  -- A float taller or wider than the screen is silently clipped by nvim, and
  -- this panel does not take focus, so anything clipped would be unreachable.
  -- Cut it ourselves and say how much was left out.
  local max_height = math.max(3, vim.o.lines - 4)
  if #lines > max_height then
    local hidden = #lines - (max_height - 1)
    local kept = {}
    for i = 1, max_height - 1 do
      kept[i] = lines[i]
    end
    kept[#kept + 1] = ("… +%d more line%s"):format(hidden, hidden == 1 and "" or "s")
    lines = kept
  end

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].bufhidden = "wipe"
  vim.bo[buf].filetype = "react_props"

  local width = 0
  for _, line in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(line))
  end
  width = math.min(math.max(width + 2, 24), math.max(24, vim.o.columns - 2), 100)

  local win = vim.api.nvim_open_win(buf, false, {
    relative = "cursor",
    style = "minimal",
    border = "rounded",
    title = " React Props ",
    title_pos = "center",
    width = width,
    height = #lines,
    row = 1,
    col = 0,
    focusable = false,
  })
  vim.wo[win].wrap = false
  vim.wo[win].cursorline = false
  vim.wo[win].signcolumn = "no"

  -- light highlighting: the header and the block labels
  vim.api.nvim_buf_add_highlight(buf, NS, "Title", 0, 0, -1)
  for i, line in ipairs(lines) do
    if line:match("^USAGE") or line:match("^DECLARED") then
      vim.api.nvim_buf_add_highlight(buf, NS, "Special", i - 1, 0, 7)
    end
  end

  state.win, state.buf = win, buf

  -- a panel is a viewer, not a place to live: leave the buffer and it goes away
  local group = vim.api.nvim_create_augroup("ReactPropsPanel", { clear = true })
  vim.api.nvim_create_autocmd({ "BufLeave", "WinLeave" }, {
    group = group,
    buffer = vim.api.nvim_get_current_buf(),
    desc = "React Props: close the panel when leaving the buffer",
    callback = function()
      M.close()
    end,
  })

  return win
end

--- Open the panel for the JSX element under the cursor, or close it when open.
function M.toggle()
  if state.win and vim.api.nvim_win_is_valid(state.win) then
    M.close()
    return
  end
  local model, reason = M.collect()
  M.open(M.render(model, reason))
end

return M
