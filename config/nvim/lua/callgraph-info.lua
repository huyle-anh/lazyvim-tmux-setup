local M = {}

function M.parse(hover)
  if type(hover) ~= "table" or not hover.contents then
    return
  end
  local ok, raw = pcall(vim.lsp.util.convert_input_to_markdown_lines, hover.contents)
  if not ok then
    return
  end
  local lines, bytes, code, truncated = {}, 0, false, false
  local plaintext = type(hover.contents) == "table" and hover.contents.kind == "plaintext"
  local heading = raw[1] or ""
  local kind = heading:match("^%s*#+%s+([%a-]+)")
  local name = heading:match("^%s*#+%s+[%a-]+%s+`([^`]+)`")
  for _, line in ipairs(raw) do
    if not plaintext and line:match("^%s*```") then
      code = not code
    elseif not plaintext and not code and line:match("^%s*%-%-%-+%s*$") then
      -- Markdown separators do not add information to the text pane.
    else
      if not plaintext and not code then
        line = line:gsub("^%s*#+%s+", ""):gsub("`([^`]+)`", "%1")
      end
      line = line:gsub("[%z\001-\008\011\012\014-\031\127]", "")
      if #lines >= 200 or bytes + #line > 32768 then
        truncated = true
        break
      end
      if line ~= "" or (#lines > 0 and lines[#lines] ~= "") then
        lines[#lines + 1], bytes = line, bytes + #line
      end
    end
  end
  while lines[#lines] == "" do
    table.remove(lines)
  end
  if truncated then
    lines[#lines + 1] = "[Symbol details truncated]"
  end
  if #lines == 0 then
    return
  end
  if kind == "macro" and name and not plaintext then
    local formatted = {}
    for i, line in ipairs(lines) do
      if i > 1 then
        local value = line:match("^Value = (.+)$")
        if value then
          vim.list_extend(formatted, { "VALUE", value })
        elseif line:match("^#define%s") then
          if name:match("^CONFIG_%w") and not vim.tbl_contains(formatted, "VALUE") then
            local literal = line:match("^#define%s+" .. vim.pesc(name) .. "%s+(.+)$")
            if
              literal
              and (
                literal:match("^[-+]?%d+[uUlL]*$")
                or literal:match("^0[xX]%x+[uUlL]*$")
                or literal:match('^"[^"]*"$')
              )
            then
              vim.list_extend(formatted, { "VALUE", literal, "" })
            end
          end
          vim.list_extend(formatted, { "DEFINITION", line })
        elseif line == "// Expands to" then
          formatted[#formatted + 1] = "EXPANSION"
        elseif line ~= "" or #formatted > 0 then
          formatted[#formatted + 1] = line
        end
      end
    end
    if #formatted > 0 then
      lines = formatted
    end
  end
  return { lines = lines, kind = kind and kind:lower(), name = name }
end

local function locations(result)
  if type(result) ~= "table" then
    return {}
  end
  local items = (result.uri or result.targetUri) and { result } or result
  local ret = {}
  for _, item in ipairs(items) do
    local uri, range = item.uri or item.targetUri, item.targetSelectionRange or item.range or item.targetRange
    if type(uri) == "string" and range and range.start and range["end"] then
      ret[#ret + 1] = { uri = uri, range = range }
      if #ret == 32 then
        break
      end
    end
  end
  return ret
end

local values = {
  macro = true,
  variable = true,
  enumerator = true,
  constant = true,
  field = true,
  parameter = true,
  param = true,
  struct = true,
  union = true,
  enum = true,
  class = true,
  ["type-alias"] = true,
  typedef = true,
}
local function inspect_type(model, info)
  local ft = vim.bo[model.buf].filetype
  return (ft == "c" or ft == "cpp")
    and model.client.name == "clangd"
    and values[info.kind]
    and info.kind ~= "macro"
    and info.kind ~= "enumerator"
    and model.client:supports_method("textDocument/documentSymbol", model.buf)
    and model.client:supports_method("textDocument/typeDefinition", model.buf)
end

function M.read(model, params, metadata, hover, callback)
  local function consume(err, result)
    local info = not err and M.parse(result)
    if not info and not err and metadata.name and metadata.name:match("^CONFIG_[%w_]+$") then
      info = { name = metadata.name, kind = "macro", lines = { "VALUE", "Unavailable" }, fallback = true }
    end
    if not info or (model.inspect_symbol and not values[info.kind]) then
      callback(nil, err or { message = "LSP returned no symbol information at this position" })
      return
    end
    info.name = info.name or metadata.name or "symbol"
    info.kind = info.kind or metadata.kind or "symbol"
    local fallback = {
      uri = params.textDocument.uri,
      range = (result and result.range) or { start = params.position, ["end"] = params.position },
    }
    local function finish(def_err, definitions)
      info.locations = not def_err and locations(definitions) or {}
      info.location = info.locations[1] or fallback
      info.location_kind = #info.locations > 0 and "def" or "source"
      if #info.locations == 1 and inspect_type(model, info) then
        require("callgraph-struct").inspect(model, params, info, callback)
      else
        callback(info)
      end
    end
    if model.client:supports_method("textDocument/definition", model.buf) then
      model:request("textDocument/definition", params, finish)
    else
      finish()
    end
  end
  if hover then
    consume(nil, hover)
  else
    model:request("textDocument/hover", params, consume)
  end
end

return M
