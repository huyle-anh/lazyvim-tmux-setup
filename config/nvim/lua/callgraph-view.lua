local M = {}
local active = {}
local loaded = {}
local Model = {}
Model.__index = Model
local anchors = vim.api.nvim_create_namespace("callgraph.anchors")

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "Call graph" })
end

local function key(item)
  local pos = item and item.selectionRange and item.selectionRange.start
  return item and item.uri and pos and table.concat({ item.uri, pos.line, pos.character }, ":") or nil
end
M.key = key

local function stop(timer)
  if timer and not timer:is_closing() then
    timer:stop()
    timer:close()
  end
end
M.stop = stop

local function stamp(path)
  local stat = vim.uv.fs_stat(path)
  return stat and table.concat({ stat.size, stat.mtime.sec, stat.mtime.nsec, stat.ctime.sec, stat.ctime.nsec }, ":")
    or "missing",
    stat
end

local function loaded_buf(path)
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_name(buf) == path then
      return buf
    end
  end
end

local function baseline()
  local snapshot = { time = { vim.uv.gettimeofday() }, buffers = {} }
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.bo[buf].buftype == "" and vim.api.nvim_buf_get_name(buf) ~= "" then
      snapshot.buffers[vim.uri_from_bufnr(buf)] = { buf = buf, tick = vim.api.nvim_buf_get_changedtick(buf) }
    end
  end
  return snapshot
end

function Model:watch(uri)
  if self.files[uri] then
    return true
  end
  local path = vim.uri_to_fname(uri)
  local buf = loaded_buf(path)
  local loaded = buf ~= nil
  local fingerprint, stat = stamp(path)
  local before, time, now = self.baseline.buffers[uri], self.baseline.time, { vim.uv.gettimeofday() }
  local function after(value, moment)
    return value.sec > moment[1] or (value.sec == moment[1] and value.nsec > moment[2] * 1000)
  end
  local function newer(value)
    return after(value, time) and not after(value, now)
  end
  if
    (not stat and not (loaded and before))
    or (stat and (newer(stat.mtime) or newer(stat.ctime)))
    or (loaded and before and (before.buf ~= buf or before.tick ~= vim.api.nvim_buf_get_changedtick(buf)))
    or (loaded and not before and vim.bo[buf].modified)
  then
    self.stale, self.status = true, "Source changed while loading; press r to refresh"
    return false
  end
  self.files[uri] = {
    path = path,
    stamp = fingerprint,
    buf = loaded and buf or nil,
    tick = loaded and vim.api.nvim_buf_get_changedtick(buf) or nil,
    dirty = loaded and vim.bo[buf].modified or nil,
  }
  return true
end

function Model:track(buf)
  loaded[self.tab] = loaded[self.tab] or {}
  loaded[self.tab][buf] = true
end

function M.unload(tab)
  if not loaded[tab or false] then
    return
  end
  for buf in pairs(loaded[tab]) do
    if vim.api.nvim_buf_is_loaded(buf) and #vim.fn.win_findbuf(buf) == 0 and not vim.bo[buf].modified then
      vim.api.nvim_buf_delete(buf, { unload = true })
    end
  end
  loaded[tab] = nil
end

function Model:changed(reason)
  if not self.closed and self.on_change then
    self.on_change(reason)
  end
end

function Model:valid()
  if
    self.closed
    or self.stale
    or not vim.api.nvim_buf_is_valid(self.buf)
    or vim.api.nvim_buf_get_changedtick(self.buf) ~= self.tick
    or (self.client.is_stopped and self.client:is_stopped())
  then
    return false
  end
  for _, file in pairs(self.files) do
    if stamp(file.path) ~= file.stamp then
      return false
    end
    local buf = loaded_buf(file.path)
    if buf then
      local tick = vim.api.nvim_buf_get_changedtick(buf)
      if file.buf == buf then
        if tick ~= file.tick then
          return false
        end
      elseif vim.bo[buf].modified then
        return false
      else
        file.buf, file.tick, file.dirty = buf, tick, nil
      end
    elseif file.dirty then
      return false
    else
      file.buf, file.tick = nil, nil
    end
  end
  return true
end

function Model:cancel()
  if self.inspector_job then
    self.inspector_job:kill(15)
    self.inspector_job = nil
  end
  self.generation = self.generation + 1
  if self.refreshing then
    self.refreshing, self.stale, self.status = false, true, "Refresh cancelled; press r to retry"
  end
  self.queue, self.pending = {}, 0
  for task in pairs(self.tasks) do
    task.done = true
    stop(task.timer)
    if task.id then
      self.client:cancel_request(task.id)
    end
  end
  self.tasks = {}
  for item in pairs(self.loading_items or {}) do
    item.loading, item.expanded = nil, false
  end
  self.loading_items = nil
  for _, branch in pairs(self.branches) do
    if branch.state == "loading" then
      branch.state, branch.expanded = "unloaded", branch.section or false
    end
  end
  self:changed("cancel")
end

function Model:release_pending_view()
  if self.pending_view and self.pending_view.pending == self then
    self.pending_view.pending = nil
  end
  self.pending_view = nil
end

function Model:close()
  self:release_pending_view()
  self.closed, self.on_change = true, nil
  self:cancel()
  if self.anchor and vim.api.nvim_buf_is_valid(self.buf) then
    vim.api.nvim_buf_del_extmark(self.buf, anchors, self.anchor)
  end
  self:complete(false)
  if active[self.tab] == self then
    active[self.tab] = nil
  end
end

function Model:complete(success)
  self.completed = true
  local callback = self.completion
  self.completion = nil
  if callback then
    callback(success and self or nil)
  end
end

function Model:pump()
  if self.pumping or self.closed then
    return
  end
  self.pumping = true
  while self.pending < 2 and #self.queue > 0 and not self.closed do
    local task = table.remove(self.queue, 1)
    self.pending = self.pending + 1
    local function done(err, result)
      if task.done then
        return
      end
      task.done = true
      stop(task.timer)
      self.tasks[task] = nil
      self.pending = self.pending - 1
      if self.closed then
        return
      end
      if self.guard and not self.guard() then
        self:close()
        return
      end
      if not self:valid() then
        err = { message = "Source changed or LSP stopped; press r to refresh" }
        self.status = err.message
      end
      task.callback(err, result or {})
      self:pump()
    end
    if self.guard and not self.guard() then
      self:close()
      break
    elseif not self:valid() then
      done({ message = "Source changed; press r to refresh" })
    else
      local accepted, id = self.client:request(task.method, task.params, done, task.buf or self.buf)
      task.id = id
      if not accepted then
        done({ message = "LSP rejected " .. task.method })
      elseif not task.done then
        task.timer = vim.defer_fn(function()
          done({ message = "LSP request timed out; press l to retry" })
          if id then
            self.client:cancel_request(id)
          end
        end, self.timeout)
      end
    end
  end
  self.pumping = false
end

function Model:request(method, params, callback, buf)
  local task = { method = method, params = params, callback = callback, buf = buf }
  self.tasks[task] = true
  self.queue[#self.queue + 1] = task
  self:pump()
end

function Model:branch(item, direction)
  local identity = key(item)
  if not identity then
    return
  end
  local node = self.nodes[identity]
  if not node then
    if self.node_count >= self.max_nodes then
      return
    end
    if not self:watch(item.uri) then
      return
    end
    self.node_count = self.node_count + 1
    node = { key = identity, id = self.node_count, item = item }
    self.nodes[identity] = node
  end
  local branch_key = direction .. ":" .. identity
  if not self.branches[branch_key] then
    self.branches[branch_key] = {
      key = branch_key,
      node = node,
      direction = direction,
      state = "unloaded",
      expanded = false,
      children = {},
      callsites = {},
    }
  end
  return self.branches[branch_key]
end

function Model:load(branch)
  if self.closed or self.refreshing or branch.state == "loading" or branch.state == "loaded" then
    return
  end
  active[self.tab] = self
  branch.expanded = true
  local method = "callHierarchy/" .. branch.direction .. "Calls"
  if not self.client:supports_method(method, self.buf) then
    branch.state = "unsupported"
    self:changed()
    return
  end
  branch.state, branch.error = "loading", nil
  self:changed()
  local target = loaded_buf(vim.uri_to_fname(branch.node.item.uri)) or self.buf
  self:request(method, { item = branch.node.item }, function(err, calls)
    if err then
      branch.state, branch.error = "error", err.message or tostring(err)
    else
      local seen, site_seen = {}, {}
      branch.state, branch.children, branch.callsites, branch.limited = "loaded", {}, {}, false
      for _, call in ipairs(calls) do
        local item = branch.direction == "incoming" and call.from or call.to
        local identity = key(item)
        if identity then
          local child = seen[identity]
          if not child then
            local relation = branch.key .. ">" .. identity
            if not self.edges[relation] and self.edge_count >= self.max_edges then
              branch.limited = true
              break
            end
            child = self:branch(item, branch.direction)
            if not child then
              if self.stale then
                branch.state, branch.error = "error", self.status
              else
                branch.limited = true
              end
              break
            end
            if not self.edges[relation] then
              self.edges[relation] = true
              self.edge_count = self.edge_count + 1
            end
            seen[identity], site_seen[identity] = child, {}
            branch.children[#branch.children + 1] = child
            branch.callsites[child.key] = {}
          end
          local uri = branch.direction == "incoming" and item.uri or branch.node.item.uri
          for _, range in ipairs(call.fromRanges or {}) do
            local site_key = key({ uri = uri, selectionRange = range })
            if site_key and not site_seen[identity][site_key] then
              site_seen[identity][site_key] = true
              branch.callsites[child.key][#branch.callsites[child.key] + 1] = { uri = uri, range = range }
            end
          end
        end
      end
      for _, sites in pairs(branch.callsites) do
        table.sort(sites, function(a, b)
          local left, right = a.range.start, b.range.start
          return left.line == right.line and left.character < right.character or left.line < right.line
        end)
      end
      table.sort(branch.children, function(a, b)
        local left, right = a.node.item.name or "", b.node.item.name or ""
        return left == right and a.node.key < b.node.key or left < right
      end)
    end
    self:changed()
  end, target)
end

function Model:publish()
  self:release_pending_view()
  if self.on_change then
    self:changed()
  else
    require("callgraph-tree").open(self, { focus = not self.background })
  end
  self.guard = nil
  active[self.tab], M.last_model = self, self
  for _, section in ipairs(self.sections) do
    self:load(section)
  end
  self:complete(true)
end

-- Retain only the locations and freshness checks, never the old view or its callbacks.
function Model:info_snapshot()
  return setmetatable(
    { buf = self.buf, tick = self.tick, client = self.client, files = self.files, info = self.info },
    Model
  )
end

function Model:display_info(item, info, err)
  if not self:valid() then
    self:present(nil, { message = "Source changed or LSP stopped; press r to refresh" })
    return
  end
  if not info then
    self:present(nil, err)
    return
  end
  if
    not self.on_change
    and (
      not vim.api.nvim_win_is_valid(self.win)
      or vim.api.nvim_get_current_win() ~= self.win
      or vim.api.nvim_win_get_buf(self.win) ~= self.buf
      or not vim.deep_equal(vim.api.nvim_win_get_cursor(self.win), self.source_cursor)
    )
  then
    self:close()
    return
  end
  local watched = { info.location }
  vim.list_extend(watched, info.locations)
  for _, location in ipairs(watched) do
    if not self:watch(location.uri) then
      self:present(nil, { message = self.status })
      return
    end
  end
  local root = {
    name = info.name,
    kind = item and item.kind or 13,
    detail_kind = info.kind,
    uri = info.location.uri,
    selectionRange = info.location.range,
    range = info.location.range,
    location_kind = info.location_kind,
  }
  self.root = { key = key(root), id = 1, item = root }
  self.nodes, self.branches, self.edges, self.sections = { [self.root.key] = self.root }, {}, {}, {}
  self.node_count, self.edge_count = 1, 0
  self.info, self.refreshing, self.stale, self.status = info, false, false, nil
  if info.kind == "macro" and info.name:match("^CONFIG_[%w_]+$") then
    require("zephyr-kconfig").inspect(self, info)
  end
  self:publish()
end

function Model:show_info(params, item, hover)
  require("callgraph-info").read(
    self,
    params,
    {
      name = self.source_name ~= "" and self.source_name or (item and item.name),
    },
    hover,
    function(info, err)
      self:display_info(item, info, err)
    end
  )
end

function M.zephyr_token(line, first, name)
  if name:match("^DT_") or name:match("^DEVICE_DT_") or name == "SYS_INIT" or name == "SYS_INIT_NAMED" then
    return first, name
  end
  -- Also accept the label in DT_NODELABEL(uart0), without taking over C arguments.
  if name ~= "" and not name:match("^CONFIG_") then
    local pos, macro = line:sub(1, first):match("()%f[%w_](DT_[%w_]+)%s*%(%s*$")
    if macro == "DT_NODELABEL" or macro == "DT_CHOSEN" or macro == "DT_ALIAS" then
      return pos - 1, macro
    end
  end
end

function Model:prepare(params)
  -- Refresh may point at a renamed option. Only use the token at the actual LSP position.
  local pos = params.position
  local line = vim.api.nvim_buf_get_lines(self.buf, pos.line, pos.line + 1, false)[1] or ""
  local col = vim.str_byteindex(line, self.encoding, pos.character, false)
  local first = col
  while first > 0 and line:sub(first, first):match("[%w_]") do
    first = first - 1
  end
  local left = line:sub(first + 1, col)
  local right = line:sub(col + 1):match("^[%w_]+")
  self.source_name = right and left .. right or ""
  local ft = vim.bo[self.buf].filetype
  if ft == "c" or ft == "cpp" then
    local start, macro = M.zephyr_token(line, first, self.source_name)
    if start and require("zephyr-inspector").inspect(self, params, start, macro) then
      return
    end
  end
  if self.cached_info then
    local info = self.cached_info
    self.cached_info = nil
    self:display_info(nil, info)
    return
  end
  if self.inspect_only then
    self:show_info(params)
    return
  end
  if
    (self.background and not self.inspect_symbol) or not self.client:supports_method("textDocument/hover", self.buf)
  then
    self:request("textDocument/prepareCallHierarchy", params, function(err, items)
      local item = items[1]
      if self.background and item and item.kind ~= 6 and item.kind ~= 9 and item.kind ~= 12 then
        item = nil
      end
      self:present(item, err)
    end)
    return
  end
  local prepared, hovered, prepare_err, hover_err, items, hover
  local function finish()
    if not prepared or not hovered or self.closed then
      return
    end
    if not self:valid() then
      self:present(nil, { message = "Source changed or LSP stopped; press r to refresh" })
      return
    end
    local item = items[1]
    local info = not hover_err and require("callgraph-info").parse(hover)
    local callable = key(item) and (item.kind == 6 or item.kind == 9 or item.kind == 12)
    if
      (info and (info.kind == "macro" or not callable))
      or (not hover_err and not callable and self.source_name:match("^CONFIG_[%w_]+$"))
    then
      self:show_info(params, item, hover)
    elseif not callable and not prepare_err then
      self:present(nil, hover_err or { message = "LSP returned no symbol information at this position" })
    else
      self:present(item, prepare_err)
    end
  end
  -- A macro can share its target function's name. Query both in parallel so
  -- classification does not add a second request round trip to normal functions.
  self:request("textDocument/prepareCallHierarchy", params, function(err, result)
    prepared, prepare_err, items = true, err, result
    finish()
  end)
  self:request("textDocument/hover", params, function(err, result)
    hovered, hover_err, hover = true, err, result
    finish()
  end)
end

function Model:present(item, err)
  local opened = self.on_change ~= nil
  local changed = key(item) and not self:watch(item.uri)
  if err or not key(item) or changed or (opened and item.name ~= self.root.item.name) then
    local message = err and (err.message or tostring(err))
      or (changed and self.status)
      or (opened and "Original symbol changed; reopen CallGraphView" or "Place the cursor on a function name")
    self.refreshing, self.stale, self.status = false, true, message
    if not self.background then
      notify(message, vim.log.levels.WARN)
    end
    if opened then
      self:changed()
    else
      self:close()
    end
    return
  end
  if
    not opened
    and (
      not vim.api.nvim_win_is_valid(self.win)
      or vim.api.nvim_get_current_win() ~= self.win
      or vim.api.nvim_win_get_buf(self.win) ~= self.buf
      or not vim.deep_equal(vim.api.nvim_win_get_cursor(self.win), self.source_cursor)
    )
  then
    self:close()
    return
  end
  self.nodes, self.branches, self.edges, self.sections = {}, {}, {}, {}
  self.node_count, self.edge_count = 0, 0
  self.info = nil
  self.refreshing, self.stale, self.status = false, false, nil
  if item.uri == vim.uri_from_bufnr(self.buf) then
    local pos = item.selectionRange.start
    local line = vim.api.nvim_buf_get_lines(self.buf, pos.line, pos.line + 1, false)[1]
    if line then
      self.anchor = vim.api.nvim_buf_set_extmark(
        self.buf,
        anchors,
        pos.line,
        vim.str_byteindex(line, self.encoding, pos.character, false),
        { id = self.anchor, right_gravity = false }
      )
    end
  end
  for _, mode in ipairs({ "incoming", "outgoing" }) do
    if self.direction == "both" or self.direction == mode then
      local branch = self:branch(item, mode)
      branch.section, branch.expanded = true, true
      self.root = branch.node
      self.sections[#self.sections + 1] = branch
    end
  end
  self:publish()
end

function Model:refresh()
  if
    self.closed
    or not vim.api.nvim_buf_is_loaded(self.buf)
    or (self.client.is_stopped and self.client:is_stopped())
  then
    notify("Source buffer or LSP unavailable; reopen CallGraphView", vim.log.levels.WARN)
    return
  end
  local pos = vim.api.nvim_buf_get_extmark_by_id(self.buf, anchors, self.anchor, {})
  if #pos == 0 then
    notify("Original position unavailable; reopen CallGraphView", vim.log.levels.WARN)
    return
  end
  self:cancel()
  if self.view and self.view.follow then
    self.view.follow:clear_values()
  end
  if self.info and self.info.rows and self.info.kind == "macro" then
    require("zephyr-devicetree").clear_snapshots()
  end
  if self.info and self.info.config_lines then
    require("zephyr-kconfig").clear()
  end
  self.baseline = baseline()
  self.files, self.tick = {}, vim.api.nvim_buf_get_changedtick(self.buf)
  self:watch(vim.uri_from_bufnr(self.buf))
  self.refreshing, self.stale, self.status = true, false, "Refreshing..."
  self:changed()
  self:prepare({
    textDocument = { uri = vim.uri_from_bufnr(self.buf) },
    position = { line = pos[1], character = vim.lsp.util.character_offset(self.buf, pos[1], pos[2], self.encoding) },
  })
end

function M.cancel()
  local current = active[vim.api.nvim_get_current_tabpage()]
  if current then
    if current.view and current.view.follow then
      current.view.follow:cancel()
    end
    current:cancel()
    notify(
      current.stale and "Call graph requests cancelled; press r to refresh"
        or "Call graph requests cancelled; expand a branch to resume"
    )
  end
end

function M.run(options)
  options = options or {}
  local direction = options.direction or "both"
  if direction ~= "both" and direction ~= "incoming" and direction ~= "outgoing" then
    notify("Use both, incoming or outgoing", vim.log.levels.ERROR)
    return
  end
  local tab = vim.api.nvim_get_current_tabpage()
  local current = active[tab]
  local tree = package.loaded["callgraph-tree"]
  local view = tree and tree.get()
  local buf, win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local client = options.client
  local inspect_only = false
  for _, candidate in
    ipairs(client and {} or vim.lsp.get_clients({ bufnr = buf, method = "textDocument/prepareCallHierarchy" }))
  do
    local incoming = direction ~= "outgoing" and candidate:supports_method("callHierarchy/incomingCalls", buf)
    local outgoing = direction ~= "incoming" and candidate:supports_method("callHierarchy/outgoingCalls", buf)
    if incoming or outgoing then
      client = candidate
      break
    end
  end
  if not client and not options.background then
    client = vim.lsp.get_clients({ bufnr = buf, method = "textDocument/hover" })[1]
    inspect_only = client ~= nil
  end
  if not client then
    notify("No attached LSP supports call hierarchy or hover; check :LspInfo", vim.log.levels.WARN)
    return
  end
  if not options.background and view and view.follow then
    view.follow:cancel()
  end
  if current and not options.background then
    if current.on_change then
      current:cancel()
    else
      current:close()
    end
  end
  local model = setmetatable({
    client = client,
    buf = buf,
    win = win,
    tick = vim.api.nvim_buf_get_changedtick(buf),
    encoding = client.offset_encoding,
    direction = direction,
    generation = 0,
    baseline = baseline(),
    files = {},
    nodes = {},
    branches = {},
    edges = {},
    sections = {},
    node_count = 0,
    edge_count = 0,
    tasks = {},
    queue = {},
    pending = 0,
    max_nodes = options.max_nodes or 40,
    max_edges = options.max_edges or 120,
    timeout = options.timeout or 10000,
    background = options.background,
    guard = options.guard,
    completion = options.on_complete,
    tab = tab,
    inspect_only = inspect_only or options.inspect_only,
    inspect_symbol = options.inspect_symbol,
    cached_info = options.cached_info,
    source_cursor = vim.api.nvim_win_get_cursor(win),
  }, Model)
  if view and not options.background then
    if view.pending then
      view.pending:close()
    end
    view.pending, model.pending_view = model, view
  end
  model:watch(vim.uri_from_bufnr(buf))
  local cursor = vim.api.nvim_win_get_cursor(win)
  model.anchor = vim.api.nvim_buf_set_extmark(buf, anchors, cursor[1] - 1, cursor[2], { right_gravity = false })
  if not options.background then
    active[tab], M.last_model = model, model
  end
  model:prepare(options.params or vim.lsp.util.make_position_params(win, model.encoding))
  return model
end

return M
