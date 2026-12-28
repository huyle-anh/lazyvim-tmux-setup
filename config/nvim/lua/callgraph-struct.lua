-- SPDX-License-Identifier: Apache-2.0
-- Resolve members by clangd locations, never by a workspace-wide name search.
local M = {}
local api = vim.api
local records = { struct = true, union = true, enum = true, class = true }
local aliases = { ["type-alias"] = true, typedef = true }
local key = require("callgraph-view").key

local function location(uri, range)
  return { uri = uri, range = range }
end

local function single(result)
  local item = result.uri and result or #result == 1 and result[1]
  if not item then
    return
  end
  local uri = item.uri or item.targetUri
  local range = item.targetSelectionRange or item.range or item.targetRange
  if uri and range then
    return location(uri, range)
  end
end

local function file_label(loc)
  return vim.fs.basename(vim.uri_to_fname(loc.uri)) .. ":" .. (loc.range.start.line + 1)
end

local function identifier(loc)
  return key({ uri = loc.uri, selectionRange = loc.range })
end

local function parameter(loc)
  return { textDocument = { uri = loc.uri }, position = loc.range.start }
end

local function value(lines, pattern)
  for _, line in ipairs(lines) do
    local found = line:match(pattern)
    if found then
      return found
    end
  end
end

-- Avoid type lookups for builtins and function pointers. Typedefs can
-- resolve to a scalar, in which case keep the original hover information.
local function expandable(detail)
  if not detail or detail:find("(", 1, true) then
    return false
  end
  local builtins = {
    const = true,
    volatile = true,
    restrict = true,
    signed = true,
    unsigned = true,
    short = true,
    long = true,
    int = true,
    char = true,
    float = true,
    double = true,
    void = true,
    bool = true,
    _Bool = true,
  }
  for word in detail:gmatch("[%a_][%w_]*") do
    if not builtins[word] then
      return true
    end
  end
  return false
end

-- clangd requires an open document for documentSymbol. Keep the editor's
-- current window and buffer untouched when a type lives in another header.
local function document(model, uri)
  if not vim.startswith(uri, "file://") or not model:watch(uri) then
    return
  end
  local buf = vim.uri_to_bufnr(uri)
  if not api.nvim_buf_is_loaded(buf) then
    model:track(buf)
    if not pcall(vim.fn.bufload, buf) then
      return
    end
  end
  if not vim.lsp.buf_is_attached(buf, model.client.id) then
    if vim.bo[buf].filetype == "" then
      vim.bo[buf].filetype = vim.bo[model.buf].filetype
    end
    if not vim.lsp.buf_attach_client(buf, model.client.id) then
      return
    end
  end
  if model:valid() then
    return buf
  end
end

local function find_symbol(items, pos, parent)
  for _, item in ipairs(items) do
    if item.selectionRange and vim.deep_equal(item.selectionRange.start, pos) then
      return item, parent
    end
    if item.children then
      local child, owner = find_symbol(item.children, pos, item)
      if child then
        return child, owner
      end
    end
  end
end

local function symbols(ctx, loc, callback)
  local uri = loc.uri
  local function done(items)
    local item, parent = find_symbol(items, loc.range.start)
    callback(item, parent)
  end
  if ctx.symbols[uri] then
    return done(ctx.symbols[uri])
  end
  local buf = document(ctx.model, uri)
  if not buf then
    return callback()
  end
  ctx.model:request("textDocument/documentSymbol", { textDocument = { uri = uri } }, function(err, items)
    if err then
      return callback()
    end
    ctx.symbols[uri] = items
    done(items)
  end, buf)
end

local function type_at(ctx, loc, callback)
  local buf = document(ctx.model, loc.uri)
  if not buf then
    return callback()
  end
  ctx.model:request("textDocument/typeDefinition", parameter(loc), function(err, result)
    callback(not err and single(result) or nil)
  end, buf)
end

-- A typedef may point at the alias first, then at an anonymous record.
local function resolve(ctx, loc, field, callback, depth)
  depth = depth or 0
  if not loc or depth > 6 then
    return callback()
  end
  symbols(ctx, loc, function(item, parent)
    if not item then
      return callback()
    end
    if field then
      if item.kind ~= 8 or not parent then
        return callback()
      end
      item = parent
    end
    if item.detail == "type alias" then
      return type_at(ctx, loc, function(target)
        if not target or identifier(target) == identifier(loc) then
          return callback()
        end
        resolve(ctx, target, false, callback, depth + 1)
      end)
    end
    if not records[item.detail] then
      return callback()
    end
    callback(item, location(loc.uri, item.selectionRange))
  end)
end

local function add(rows, text, loc)
  local row = { text = text, location = loc }
  rows[#rows + 1] = row
  return row
end

local function section(rows, title, loc)
  add(rows, "")
  add(rows, title)
  add(rows, "└─ " .. file_label(loc), loc)
end

local function lazy(ctx, row, load)
  row.children = {}
  row.load = function()
    ctx.model.loading_items = ctx.model.loading_items or {}
    ctx.model.loading_items[row] = true
    row.loading = true
    load(function(children)
      ctx.model.loading_items[row] = nil
      row.loading, row.load = nil, nil
      row.children = children
      ctx.model:changed("members")
    end)
  end
end

local function members(ctx, record, loc, prefix, ancestors, active)
  local rows, fields = {}, {}
  for _, item in ipairs(record.children or {}) do
    if (item.kind == 8 or item.kind == 22) and item.selectionRange then
      fields[#fields + 1] = item
    end
  end
  local path = vim.tbl_extend("force", ancestors, { [identifier(loc)] = true })
  for i, item in ipairs(fields) do
    local target = location(loc.uri, item.selectionRange)
    local last = i == #fields
    local selected = active and identifier(target) == identifier(active)
    local text = prefix .. (last and "└─ " or "├─ ") .. ("%-13s %s"):format(item.name, item.detail or "")
    local row = add(rows, text .. (selected and "  ◀" or ""), target)
    row.member, row.active = true, selected
    if item.kind == 8 and expandable(item.detail) then
      local indent = prefix .. (last and "   " or "│  ")
      lazy(ctx, row, function(done)
        type_at(ctx, target, function(def)
          resolve(ctx, def, false, function(child, dest)
            if not child then
              return done({ { text = indent .. "└─ No members reported" } })
            end
            if path[identifier(dest)] then
              return done({ { text = indent .. "└─ [cycle]", location = dest } })
            end
            done(members(ctx, child, dest, indent, path))
          end)
        end)
      end)
    end
  end
  if #rows == 0 then
    add(rows, prefix .. "└─ No members reported")
  end
  return rows
end

local function references(ctx, rows, params)
  if not ctx.model.client:supports_method("textDocument/references", ctx.model.buf) then
    return
  end
  add(rows, "")
  lazy(ctx, add(rows, "REFERENCES"), function(done)
    local request = vim.tbl_extend("force", params, { context = { includeDeclaration = false } })
    ctx.model:request("textDocument/references", request, function(err, result)
      local children = {}
      for _, ref in ipairs(result) do
        if #children == 100 then
          add(children, "  Showing first 100 references")
          break
        end
        if ref.uri and ref.range and vim.startswith(ref.uri, "file://") then
          local text = "  " .. file_label(ref) .. ":" .. (ref.range.start.character + 1)
          if vim.uv.fs_stat(vim.uri_to_fname(ref.uri)) and ctx.model:watch(ref.uri) then
            add(children, text, ref)
          else
            add(children, text .. " [unavailable]")
          end
        end
      end
      if #children == 0 then
        add(children, err and "  References unavailable" or "  No references found")
      end
      done(children)
    end)
  end)
end

local function expression(model, params)
  local pos = params.position
  local line = api.nvim_buf_get_lines(model.buf, pos.line, pos.line + 1, false)[1] or ""
  local col = vim.str_byteindex(line, model.encoding, pos.character, false)
  local ok, node = pcall(vim.treesitter.get_node, { bufnr = model.buf, pos = { pos.line, col } })
  if ok and node and node:parent() and node:parent():type() == "field_expression" then
    return vim.treesitter.get_node_text(node:parent(), model.buf):gsub("%s+", " ")
  end
end

local function initializer(ctx, info, rows, callback)
  local init = value(info.lines, "%f[%w_]" .. vim.pesc(info.name) .. "%s*=%s*(.+)")
  if not init then
    return callback()
  end
  add(rows, "")
  add(rows, "INITIALIZER")
  local row = add(rows, "└─ " .. init)
  local fn = init:match("^([%a_][%w_]*)%s*%(")
  local loc = info.location
  if not fn or loc.uri ~= vim.uri_from_bufnr(ctx.model.buf) then
    return callback()
  end
  local pos = loc.range.start
  local line = api.nvim_buf_get_lines(ctx.model.buf, pos.line, pos.line + 1, false)[1] or ""
  local col = vim.str_byteindex(line, ctx.model.encoding, pos.character, false)
  local start = line:match("^" .. vim.pesc(info.name) .. "%s*=%s*()" .. fn .. "%s*%(", col + 1)
  if not start then
    return callback()
  end
  local request = parameter(loc)
  request.position = {
    line = pos.line,
    character = vim.lsp.util.character_offset(ctx.model.buf, pos.line, start - 1, ctx.model.encoding),
  }
  ctx.model:request("textDocument/definition", request, function(err, result)
    local def = not err and single(result)
    if def and ctx.model:watch(def.uri) then
      row.location = def
    end
    callback()
  end)
end

function M.inspect(model, params, info, callback)
  local ctx = { model = model, symbols = {} }
  local field = info.kind == "field"
  local named = records[info.kind] or aliases[info.kind]
  local detail = value(info.lines, "^Type: (.+)")
  if not field and not named and not expandable(detail) then
    return callback(info)
  end
  local function render(record, loc)
    if not record then
      return callback(info)
    end
    local rows = {}
    local function field_line(label, text)
      if text then
        add(rows, ("%-12s%s"):format(label, text))
      end
    end
    local anonymous = record.name:match("^%(anonymous")
    local title = record.detail:upper()
    info.title = field and "FIELD" or named and (aliases[info.kind] and "TYPEDEF" or title) or "VARIABLE"
    field_line("Name", info.name)
    field_line("Type", detail)
    if field then
      field_line("Parent", record.detail .. " " .. record.name)
      field_line("Access", expression(model, params))
    elseif not named then
      local fn = value(info.lines, "^// In ([%w_]+)$")
      local param = info.kind == "param" or info.kind == "parameter"
      field_line("Kind", param and "Parameter" or fn and "Local variable" or "Variable")
      field_line("Function", fn)
    end
    field_line("Size", value(info.lines, "^Size: (.+)"))
    field_line("Offset", value(info.lines, "^Offset: (.+)"))
    local function finish()
      add(rows, "")
      add(rows, title .. " " .. (anonymous and (named and info.name or detail or record.name) or record.name))
      vim.list_extend(rows, members(ctx, record, loc, "", {}, field and info.location))
      section(rows, "DEFINITION", field and info.location or loc)
      if not field and identifier(info.location) ~= identifier(loc) then
        section(rows, "DECLARATION", info.location)
      end
      references(ctx, rows, params)
      local details = add(rows, "DETAILS")
      details.children = {}
      for _, line in ipairs(info.lines) do
        add(details.children, "  " .. line)
      end
      info.rows = rows
      callback(info)
    end
    if info.kind == "variable" then
      initializer(ctx, info, rows, finish)
    else
      finish()
    end
  end
  if field or records[info.kind] then
    return resolve(ctx, info.location, field, render)
  end
  type_at(ctx, location(params.textDocument.uri, { start = params.position }), function(loc)
    resolve(ctx, loc, false, render)
  end)
end

return M
