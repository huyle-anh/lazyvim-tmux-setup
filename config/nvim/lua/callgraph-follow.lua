local M = {}
local Follow = {}
Follow.__index = Follow

local function stop(timer)
  if timer and not timer:is_closing() then
    timer:stop()
    timer:close()
  end
end

local function identity(uri, pos)
  return table.concat({ uri, pos.line, pos.character }, ":")
end

local function contains(range, pos)
  local first, last = range.start, range["end"]
  return (pos.line > first.line or (pos.line == first.line and pos.character >= first.character))
    and (pos.line < last.line or (pos.line == last.line and pos.character < last.character))
end

local function enclosing(symbols, uri, pos)
  local best
  local function visit(items)
    for _, item in ipairs(items or {}) do
      local range = item.range or (item.location and item.location.range)
      local selection = item.selectionRange or range
      local item_uri = item.uri or (item.location and item.location.uri) or uri
      if range and selection and item_uri == uri and contains(range, pos) then
        if item.kind == 6 or item.kind == 9 or item.kind == 12 then
          if not best or contains(best.range, selection.start) then
            best = { range = range, selection = selection, name = item.name }
          end
        end
        visit(item.children)
      end
    end
  end
  visit(symbols)
  return best
end

function Follow:active()
  local view = self.view
  if
    not self.enabled
    or view.previewing
    or not vim.api.nvim_win_is_valid(view.win)
    or not vim.api.nvim_buf_is_valid(view.buf)
    or vim.api.nvim_win_get_buf(view.win) ~= view.buf
    or vim.api.nvim_get_current_tabpage() ~= view.tab
    or vim.api.nvim_get_mode().mode ~= "n"
  then
    return
  end
  local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  if win == view.win or vim.bo[buf].buftype ~= "" or vim.api.nvim_win_get_config(win).relative ~= "" then
    return
  end
  return win, buf
end

function Follow:cancel()
  self.serial = self.serial + 1
  stop(self.timer)
  self.timer = nil
  stop(self.deadline)
  self.deadline = nil
  if self.request then
    self.request.client:cancel_request(self.request.id)
    self.request = nil
  end
  local pending = self.pending
  self.pending = nil
  if pending then
    pending:close()
  end
end

function Follow:close()
  self.enabled = false
  self:cancel()
  self.cache = {}
  self:clear_values()
  if self.group then
    vim.api.nvim_del_augroup_by_id(self.group)
    self.group = nil
  end
end

function Follow:valid(serial, win, buf, tick)
  local current_win, current_buf = self:active()
  return self.serial == serial
    and current_win == win
    and current_buf == buf
    and vim.api.nvim_buf_get_changedtick(buf) == tick
end

function Follow:retry(serial, win, buf, tick)
  if not self:valid(serial, win, buf, tick) then
    return
  end
  local retries = self.retries or 0
  self:cancel()
  if retries >= 2 then
    return
  end
  self.retries = retries + 1
  local next_serial = self.serial
  self.timer = vim.defer_fn(function()
    self.timer = nil
    self:inspect(next_serial, win, buf, tick)
  end, 600)
end

-- Use the start of the token so horizontal movement within a name is cheap.
local function token_position(win, buf, encoding)
  local cursor = vim.api.nvim_win_get_cursor(win)
  local row, col = cursor[1] - 1, cursor[2]
  local line = vim.api.nvim_buf_get_lines(buf, row, row + 1, false)[1]
  if not line or not line:sub(col + 1, col + 1):match("[%w_]") then
    return
  end
  local first = col
  while first > 0 and line:sub(first, first):match("[%w_]") do
    first = first - 1
  end
  if not line:sub(first + 1):match("^[%a_]") then
    return
  end
  local pos = { line = row, character = vim.lsp.util.character_offset(buf, row, first, encoding) }
  local ok, node = pcall(vim.treesitter.get_node, { bufnr = buf, pos = { row, col } })
  if ok and node and (vim.bo[buf].filetype == "c" or vim.bo[buf].filetype == "cpp") then
    -- File-scope registration macros can look like declarations to Tree-sitter.
    local token = line:sub(first + 1):match("^[%w_]+")
    if
      require("callgraph-view").zephyr_token(line, first, token)
      and node:type() ~= "comment"
      and node:type() ~= "string_content"
    then
      return pos, true
    end
    if node:type() == "preproc_arg" then
      return pos, false
    end
    local parent = node:parent()
    if
      not parent
      or (node:type() ~= "identifier" and node:type() ~= "field_identifier" and node:type() ~= "type_identifier")
    then
      return
    end
    while
      parent
      and (
        parent:type() == "field_expression"
        or parent:type() == "qualified_identifier"
        or parent:type() == "template_function"
        or parent:type() == "template_method"
      )
    do
      local field = parent:type() == "field_expression" and "field" or "name"
      if parent:field(field)[1] ~= node then
        return pos, false
      end
      node, parent = parent, parent:parent()
    end
    if parent and parent:type() == "function_declarator" then
      return
    end
    return pos, parent and parent:type() == "call_expression" and parent:field("function")[1] == node
  end
  return pos, line:sub(first + 1):match("^[%a_][%w_]*%s*%(") ~= nil
end

function Follow:clear_values()
  self.values, self.value_order = {}, {}
  self.attempt, self.attempt_model = nil, nil
end

function Follow:remember(key, model)
  if not self.values[key] then
    self.value_order[#self.value_order + 1] = key
    if #self.value_order > 32 then
      self.values[table.remove(self.value_order, 1)] = nil
    end
  end
  self.values[key] = model:info_snapshot()
end

function Follow:target(client, symbols, serial, win, buf, tick, enclosing_only)
  if not self:valid(serial, win, buf, tick) then
    return
  end
  local params = vim.lsp.util.make_position_params(win, client.offset_encoding)
  local item = enclosing(symbols, params.textDocument.uri, params.position)
  local token, call
  local hover = client:supports_method("textDocument/hover", buf)
  if not enclosing_only then
    token, call = token_position(win, buf, client.offset_encoding)
    if (not hover and not call) or (item and vim.deep_equal(token, item.selection.start)) then
      token = nil
    end
  end
  if not item and not token then
    self.attempt = nil
    return
  end
  params.position = token or item.selection.start
  local key = identity(params.textDocument.uri, params.position)
  local model = self.view.model
  local valid = model:valid()
  if not model.info and model.client == client and model.root.key == key and valid then
    self.attempt = nil
    return
  end
  local attempt = key .. ":" .. tick .. ":" .. client.id
  if self.attempt == attempt and self.attempt_model == model and valid and not (model.info and model.info.fallback) then
    return
  end
  local cached = self.values[attempt]
  local draft = require("callgraph-view").run({
    background = true,
    inspect_symbol = token ~= nil and hover,
    inspect_only = token ~= nil and not call,
    cached_info = cached and cached:valid() and cached.info or nil,
    client = client,
    direction = model.direction,
    max_nodes = model.max_nodes,
    max_edges = model.max_edges,
    timeout = model.timeout,
    params = params,
    guard = function()
      return self:valid(serial, win, buf, tick)
    end,
    on_complete = function(result)
      if self.serial == serial then
        self.pending, self.attempt, self.attempt_model = nil, result and attempt or nil, result
        if result and result.info and not result.info.rows and not result.info.fallback then
          self:remember(attempt, result)
        elseif not result and token and item then
          self:target(client, symbols, serial, win, buf, tick, true)
        elseif not result and not token then
          self:retry(serial, win, buf, tick)
        end
      end
    end,
  })
  if draft and not draft.completed then
    self.pending = draft
  end
end

function Follow:inspect(serial, win, buf, tick)
  if not self:valid(serial, win, buf, tick) then
    return
  end
  local model = self.view.model
  if model.refreshing then
    self:schedule()
    return
  end
  local client
  for _, candidate in ipairs(vim.lsp.get_clients({ bufnr = buf, method = "textDocument/prepareCallHierarchy" })) do
    if
      candidate:supports_method("textDocument/documentSymbol", buf)
      and (
        (model.direction ~= "outgoing" and candidate:supports_method("callHierarchy/incomingCalls", buf))
        or (model.direction ~= "incoming" and candidate:supports_method("callHierarchy/outgoingCalls", buf))
      )
    then
      client = candidate
      break
    end
  end
  if not client then
    self:retry(serial, win, buf, tick)
    return
  end
  local cached = self.cache[buf]
  if cached and cached.client == client and cached.tick == tick then
    self:target(client, cached.symbols, serial, win, buf, tick)
    return
  end
  local replied = false
  local accepted, id = client:request("textDocument/documentSymbol", {
    textDocument = { uri = vim.uri_from_bufnr(buf) },
  }, function(err, result)
    replied = true
    if not self:valid(serial, win, buf, tick) then
      return
    end
    self.request = nil
    stop(self.deadline)
    self.deadline = nil
    local symbols = type(result) == "table" and result or {}
    if
      not err
      and #symbols == 0
      and client:supports_method("textDocument/hover", buf)
      and token_position(win, buf, client.offset_encoding)
    then
      self:target(client, symbols, serial, win, buf, tick)
      return
    end
    if err or #symbols == 0 then
      self:retry(serial, win, buf, tick)
      return
    end
    self.cache[buf] = { client = client, tick = tick, symbols = symbols }
    self.order[#self.order + 1] = buf
    if #self.order > 8 then
      local old = table.remove(self.order, 1)
      if old ~= buf then
        self.cache[old] = nil
      end
    end
    self:target(client, symbols, serial, win, buf, tick)
  end, buf)
  if not replied and self:valid(serial, win, buf, tick) then
    if not accepted then
      self:retry(serial, win, buf, tick)
      return
    end
    self.request = { client = client, id = id }
    self.deadline = vim.defer_fn(function()
      if self.serial == serial then
        self:retry(serial, win, buf, tick)
      end
    end, model.timeout)
  end
end

function Follow:schedule(event)
  -- Loading a type header uses a temporary autocmd window, not a cursor move.
  if vim.fn.win_gettype() == "autocmd" then
    return
  end
  if event and event.buf and event.buf ~= vim.api.nvim_get_current_buf() then
    return
  end
  self:cancel()
  self.retries = 0
  local win, buf = self:active()
  if not win then
    return
  end
  local serial, tick = self.serial, vim.api.nvim_buf_get_changedtick(buf)
  self.timer = vim.defer_fn(function()
    self.timer = nil
    self:inspect(serial, win, buf, tick)
  end, 250)
end

function M.toggle(view)
  local self = view.follow
  if not self then
    self = setmetatable({ view = view, enabled = false, serial = 0, cache = {}, order = {} }, Follow)
    view.follow = self
  end
  self:clear_values()
  self.enabled = not self.enabled
  self:cancel()
  if self.enabled then
    self.group = vim.api.nvim_create_augroup("callgraph.follow." .. view.buf, { clear = true })
    vim.api.nvim_create_autocmd({ "CursorMoved", "WinEnter", "BufEnter", "InsertLeave", "TextChanged", "LspAttach" }, {
      group = self.group,
      callback = function(event)
        self:schedule(event)
      end,
    })
    vim.api.nvim_create_autocmd({ "WinLeave", "BufLeave", "InsertEnter" }, {
      group = self.group,
      callback = function()
        self:cancel()
      end,
    })
    vim.api.nvim_create_autocmd("ModeChanged", {
      group = self.group,
      callback = function()
        self:cancel()
        if vim.v.event.new_mode == "n" then
          local serial = self.serial
          vim.schedule(function()
            if self.enabled and self.serial == serial then
              self:schedule()
            end
          end)
        end
      end,
    })
  elseif self.group then
    vim.api.nvim_del_augroup_by_id(self.group)
    self.group = nil
  end
  view.model:changed("follow")
end

return M
