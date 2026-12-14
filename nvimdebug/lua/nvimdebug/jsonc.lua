-- Pure-Lua JSONC (JSON with comments and trailing commas) decoder.

local M = {}

---Strip `//` line comments, `/* ... */` block comments, and trailing commas outside strings.
---@param text string
---@return string
function M.strip(text)
  local out = {}
  local len = #text
  local i = 1
  local in_string = false

  while i <= len do
    local ch = text:sub(i, i)
    if in_string then
      out[#out + 1] = ch
      if ch == "\\" and i < len then
        i = i + 1
        out[#out + 1] = text:sub(i, i)
      elseif ch == '"' then
        in_string = false
      end
      i = i + 1
    else
      if ch == '"' then
        in_string = true
        out[#out + 1] = ch
        i = i + 1
      elseif ch == "/" and i < len then
        local nxt = text:sub(i + 1, i + 1)
        if nxt == "/" then
          -- Skip until newline (preserve newline to keep line numbers stable)
          i = i + 2
          while i <= len and text:sub(i, i) ~= "\n" do
            i = i + 1
          end
        elseif nxt == "*" then
          -- Skip block comment, preserving newlines inside
          i = i + 2
          while i <= len do
            if text:sub(i, i) == "*" and i < len and text:sub(i + 1, i + 1) == "/" then
              i = i + 2
              break
            end
            if text:sub(i, i) == "\n" then
              out[#out + 1] = "\n"
            end
            i = i + 1
          end
        else
          out[#out + 1] = ch
          i = i + 1
        end
      else
        out[#out + 1] = ch
        i = i + 1
      end
    end
  end

  local no_comments = table.concat(out)

  -- Strip trailing commas before `}` or `]` outside string literals.
  local cleaned = {}
  local clen = #no_comments
  local j = 1
  in_string = false
  while j <= clen do
    local ch = no_comments:sub(j, j)
    if in_string then
      cleaned[#cleaned + 1] = ch
      if ch == "\\" and j < clen then
        j = j + 1
        cleaned[#cleaned + 1] = no_comments:sub(j, j)
      elseif ch == '"' then
        in_string = false
      end
      j = j + 1
    else
      if ch == '"' then
        in_string = true
        cleaned[#cleaned + 1] = ch
        j = j + 1
      elseif ch == "," then
        -- Look ahead past whitespace for `}` or `]`
        local k = j + 1
        while k <= clen and no_comments:sub(k, k):match("%s") do
          k = k + 1
        end
        local next_non_ws = k <= clen and no_comments:sub(k, k) or ""
        if next_non_ws == "}" or next_non_ws == "]" then
          -- Drop trailing comma
          j = j + 1
        else
          cleaned[#cleaned + 1] = ch
          j = j + 1
        end
      else
        cleaned[#cleaned + 1] = ch
        j = j + 1
      end
    end
  end

  return table.concat(cleaned)
end

---Decode JSONC text into a Lua table.
---@param text string
---@return table|nil, string|nil
function M.decode(text)
  if type(text) ~= "string" then
    return nil, "jsonc: expected string input"
  end
  local stripped = M.strip(text)
  local ok, res = pcall(vim.json.decode, stripped)
  if not ok then
    return nil, "jsonc: " .. tostring(res)
  end
  return res, nil
end

return M
