local M = {}
local namespace = vim.api.nvim_create_namespace("callgraph.tree")
local views = {}

function M.get(tab)
  tab = tab or vim.api.nvim_get_current_tabpage()
  for win, view in pairs(views) do
    if
      vim.api.nvim_win_is_valid(win)
      and vim.api.nvim_win_get_tabpage(win) == tab
      and vim.api.nvim_win_get_buf(win) == view.buf
    then
      return view
    end
  end
end

local function kind(item)
  if item.detail_kind then
    return item.detail_kind
  end
  if item.kind and item.kind ~= 6 and item.kind ~= 9 and item.kind ~= 12 then
    return (vim.lsp.protocol.SymbolKind[item.kind] or "symbol"):lower()
  end
end

local function label(item)
  return (item.name or "anonymous"):gsub("%c", " ") .. (kind(item) and " [" .. kind(item) .. "]" or "")
end

local function location_text(location)
  local pos = location.range.start
  return vim.uri_to_fname(location.uri) .. ":" .. (pos.line + 1) .. ":" .. (pos.character + 1)
end

local function preview_location(entry)
  if entry.branch and entry.branch.direction == "incoming" and entry.sites and entry.sites[1] then
    return entry.sites[1], "call"
  end
  local item = entry.node.item
  return { uri = item.uri, range = item.selectionRange }, item.location_kind or "def"
end

local function clip(text, width, tail)
  width = math.max(1, width)
  if vim.fn.strdisplaywidth(text) <= width then
    return text
  end
  local count, low = vim.fn.strchars(text), 0
  local high = count
  while low < high do
    local mid = math.ceil((low + high) / 2)
    local part = vim.fn.strcharpart(text, tail and count - mid or 0, mid)
    if vim.fn.strdisplaywidth(part) <= width - 1 then
      low = mid
    else
      high = mid - 1
    end
  end
  local part = vim.fn.strcharpart(text, tail and count - low or 0, low)
  return tail and "…" .. part or part .. "…"
end

local function suffix(branch)
  if branch.limited then
    return " [limit]"
  end
  if branch.state == "loading" then
    return " [loading]"
  end
  if branch.state == "unloaded" then
    return " [+]"
  end
  if branch.state == "error" then
    return " [retry]"
  end
  if branch.state == "unsupported" then
    return " [unsupported]"
  end
  if #branch.children == 0 then
    return " [no results]"
  end
  return not branch.expanded and (" [+%d]"):format(#branch.children) or ""
end

function M.open(model, options)
  options = options or {}
  local window_options = {
    wrap = false,
    number = false,
    relativenumber = false,
    signcolumn = "no",
    foldcolumn = "0",
    foldenable = false,
    cursorline = true,
    list = false,
    spell = false,
    statuscolumn = "",
  }
  local source_win = model.win
  local source_options = {}
  for option in pairs(window_options) do
    source_options[option] = vim.wo[source_win][option]
  end
  local existing = M.get()
  local win = existing and existing.win
  for _, candidate in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local candidate_buf = vim.api.nvim_win_get_buf(candidate)
    if
      vim.bo[candidate_buf].filetype == "callgraph"
      and vim.api.nvim_buf_get_name(candidate_buf):match("^callgraph://")
      and vim.api.nvim_win_get_config(candidate).relative == ""
    then
      if win and candidate ~= win then
        vim.api.nvim_win_close(candidate, true)
      elseif not win then
        win = candidate
      end
    end
  end
  if existing then
    existing:replace(model)
    if options.focus ~= false then
      vim.api.nvim_set_current_win(win)
    end
    return existing.buf
  end
  if win then
    vim.api.nvim_set_current_win(win)
  else
    vim.cmd("botright vsplit")
    win = vim.api.nvim_get_current_win()
  end
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_buf_set_name(buf, "callgraph://" .. buf)
  vim.api.nvim_win_set_buf(win, buf)
  vim.bo[buf].filetype, vim.bo[buf].bufhidden = "callgraph", "wipe"
  local view = { win = win, buf = buf, tab = vim.api.nvim_get_current_tabpage(), model = model }
  views[win], model.view = view, view
  for option, value in pairs(window_options) do
    vim.wo[win][option] = value
  end
  local rows, first, last_width = {}, {}, nil
  local pending_enter, go_to_source, schedule_preview
  local preview_timer, preview_key
  local function cancel_preview()
    if preview_timer and not preview_timer:is_closing() then
      preview_timer:stop()
      preview_timer:close()
    end
    preview_timer = nil
  end

  local function summary()
    local mode = view.follow and view.follow.enabled and "Follow ON" or "Pinned"
    return mode
      .. " · "
      .. (
        model.status
        or (model.info and "Static information · r refresh")
        or ("%d symbols · %d relations · r refresh"):format(model.node_count, model.edge_count)
      )
  end

  local function render(reason)
    if not vim.api.nvim_win_is_valid(win) or not vim.api.nvim_buf_is_valid(buf) then
      return
    end
    vim.wo[win].wrap = model.info ~= nil
    local cursor = vim.api.nvim_win_get_cursor(win)
    local previous = rows[cursor[1]] and rows[cursor[1]].path or "root"
    local width = math.max(1, vim.api.nvim_win_get_width(win) - 2)
    last_width = width
    local lines, annotations, paths = {}, {}, {}
    rows, first = {}, {}
    local function add(text, entry, raw)
      lines[#lines + 1] = raw and text or clip(text, width)
      local row = #lines
      if entry then
        rows[row], paths[entry.path] = entry, row
        if entry.branch then
          first[entry.branch.key] = first[entry.branch.key] or row
        end
        if entry.node then
          local target, target_kind = preview_location(entry)
          local location = target_kind
            .. " "
            .. vim.fn.fnamemodify(vim.uri_to_fname(target.uri), ":t")
            .. ":"
            .. (target.range.start.line + 1)
          local available = width - vim.fn.strdisplaywidth(lines[row]) - 2
          if available >= 10 then
            annotations[#annotations + 1] = { row = row, text = clip(location, math.min(available, 36), true) }
          end
        end
      end
      return row
    end
    add((model.info and "Symbol: " or "Current: ") .. label(model.root.item), { node = model.root, path = "root" })
    add(summary())
    add(model.info and "gd source · r refresh · f Follow" or "LSP snapshot · f Follow · gd source · gs sites")
    if model.info then
      add("")
      add("Static values/initializers; not live runtime values.", nil, true)
      add("")
      for _, line in ipairs(model.info.lines) do
        add(line, nil, true)
      end
      if #model.info.locations > 1 then
        add("")
        add("Definitions (gd to choose):", nil, true)
        for _, location in ipairs(model.info.locations) do
          add(location_text(location), nil, true)
        end
      elseif #model.info.locations == 0 then
        add("")
        add("Definition unavailable; gd opens the selected occurrence.", nil, true)
      end
    end
    for _, section in ipairs(model.sections) do
      add("")
      local title = section.direction == "incoming" and "CALLED BY (incoming)" or "CALLS (outgoing)"
      local header = add(title .. suffix(section), { branch = section, path = section.direction })
      first[section.key] = 1
      local seen = { [model.root.key] = true }
      local ancestors = { [model.root.key] = true }
      local function visit(branch, prefix, connector, parent, path, sites)
        local node = branch.node
        local reference = ancestors[node.key] and "cycle" or seen[node.key] and "shared" or nil
        local tag = reference and " [" .. reference .. "]" or suffix(branch)
        local indent = prefix .. connector
        local room = width - vim.fn.strdisplaywidth(indent .. tag)
        local name = clip(label(node.item), room)
        local row = add(indent .. name .. tag, {
          node = node,
          branch = branch,
          reference = reference,
          parent = parent,
          path = path,
          sites = sites,
        })
        if reference then
          return
        end
        seen[node.key] = true
        if not branch.expanded then
          return
        end
        ancestors[node.key] = true
        local child_prefix = prefix .. (connector == "└─ " and "   " or "│  ")
        for i, child in ipairs(branch.children) do
          visit(
            child,
            child_prefix,
            i == #branch.children and "└─ " or "├─ ",
            row,
            path .. "/" .. child.node.id,
            branch.callsites[child.key]
          )
        end
        ancestors[node.key] = nil
      end
      if section.expanded then
        for i, child in ipairs(section.children) do
          visit(
            child,
            "",
            i == #section.children and "└─ " or "├─ ",
            header,
            section.direction .. "/" .. child.node.id,
            section.callsites[child.key]
          )
        end
      end
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable, vim.bo[buf].modified = false, false
    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    for row, entry in pairs(rows) do
      if entry.reference or not entry.node then
        vim.api.nvim_buf_set_extmark(
          buf,
          namespace,
          row - 1,
          0,
          { line_hl_group = entry.reference and "Comment" or "Title" }
        )
      end
    end
    for _, annotation in ipairs(annotations) do
      vim.api.nvim_buf_set_extmark(buf, namespace, annotation.row - 1, 0, {
        virt_text = { { annotation.text, "Comment" } },
        virt_text_pos = "right_align",
      })
    end
    while not paths[previous] and previous:find("/") do
      previous = previous:match("^(.*)/[^/]+$")
    end
    vim.api.nvim_win_set_cursor(win, { paths[previous] or 1, 0 })
    if pending_enter and pending_enter.branch.state ~= "loading" then
      local intent = pending_enter
      pending_enter = nil
      local selected = rows[vim.api.nvim_win_get_cursor(win)[1]]
      local branch = intent.branch
      if
        branch.state == "loaded"
        and #branch.children == 0
        and not branch.limited
        and vim.api.nvim_get_current_win() == win
        and selected
        and selected.path == intent.path
      then
        go_to_source()
      end
    end
    if reason == "cancel" then
      cancel_preview()
      local entry = rows[vim.api.nvim_win_get_cursor(win)[1]]
      preview_key = entry and model.generation .. ":" .. entry.path or nil
    elseif schedule_preview then
      schedule_preview()
    end
  end

  local function selected()
    local row = vim.api.nvim_win_get_cursor(win)[1]
    return rows[row], row
  end
  local function source_window(candidate)
    return candidate
      and candidate ~= win
      and vim.api.nvim_win_is_valid(candidate)
      and vim.api.nvim_win_get_tabpage(candidate) == vim.api.nvim_win_get_tabpage(win)
      and vim.api.nvim_win_get_config(candidate).relative == ""
      and vim.bo[vim.api.nvim_win_get_buf(candidate)].buftype == ""
  end
  local function open_location(location, preview)
    if model.refreshing or not model:valid() then
      if preview then
        return false
      end
      model.status = model.refreshing and "Refreshing..." or "Source changed or LSP stopped; press r to refresh"
      model:changed()
      vim.notify(model.status, vim.log.levels.WARN, { title = "Call graph" })
      return
    end
    if preview then
      if not source_window(source_win) then
        return false
      end
      local shown = false
      view.previewing = true
      pcall(function()
        local target = vim.uri_to_bufnr(location.uri)
        vim.fn.bufload(target)
        if not model:valid() then
          return
        end
        local pos = location.range.start
        local line = vim.api.nvim_buf_get_lines(target, pos.line, pos.line + 1, false)[1]
        if not line then
          return
        end
        vim.api.nvim_win_set_buf(source_win, target)
        vim.api.nvim_win_set_cursor(
          source_win,
          { pos.line + 1, vim.str_byteindex(line, model.encoding, pos.character, false) }
        )
        vim.api.nvim_win_call(source_win, function()
          vim.cmd("normal! zvzz")
        end)
        shown = true
      end)
      view.previewing = false
      return shown
    end
    if not source_window(source_win) then
      source_win = nil
      for _, candidate in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
        if source_window(candidate) then
          source_win = candidate
          break
        end
      end
      if not source_win then
        vim.api.nvim_set_current_win(win)
        vim.cmd("leftabove vsplit")
        source_win = vim.api.nvim_get_current_win()
        for option, value in pairs(source_options) do
          vim.wo[source_win][option] = value
        end
      end
    end
    vim.api.nvim_set_current_win(source_win)
    vim.lsp.util.show_document(location, model.encoding, { focus = true, reuse_win = false })
  end
  go_to_source = function()
    cancel_preview()
    pending_enter = nil
    local entry = selected() or (model.info and { node = model.root })
    if entry and entry.node then
      if model.info and #model.info.locations > 1 then
        local owner, generation = model, model.generation
        vim.ui.select(
          model.info.locations,
          { prompt = "Symbol definition", format_item = location_text },
          function(location)
            if
              location
              and model == owner
              and model.generation == generation
              and vim.api.nvim_get_current_win() == win
            then
              open_location(location)
            end
          end
        )
        return
      end
      local item = entry.node.item
      open_location({ uri = item.uri, range = item.selectionRange })
    end
  end
  schedule_preview = function()
    if
      model.closed
      or model.info
      or model.refreshing
      or not vim.api.nvim_win_is_valid(win)
      or vim.api.nvim_get_current_win() ~= win
    then
      cancel_preview()
      preview_key = nil
      return
    end
    local entry = selected()
    if not entry or not entry.node then
      cancel_preview()
      preview_key = nil
      return
    end
    local generation = model.generation
    local owner = model
    local key = generation .. ":" .. entry.path
    if preview_key == key then
      return
    end
    cancel_preview()
    preview_key = key
    preview_timer = vim.defer_fn(function()
      preview_timer = nil
      local current = vim.api.nvim_win_is_valid(win) and selected()
      if
        model.closed
        or model ~= owner
        or model.generation ~= generation
        or vim.api.nvim_get_current_win() ~= win
        or not current
        or current.path ~= entry.path
      then
        preview_key = nil
        return
      end
      if not open_location(preview_location(current), true) then
        preview_key = nil
      end
    end, 80)
  end
  local function toggle()
    local entry = selected()
    if not entry or not entry.branch then
      return
    end
    local branch = entry.branch
    if entry.reference then
      vim.api.nvim_win_set_cursor(win, { first[branch.key], 0 })
    elseif branch.state == "unloaded" or branch.state == "error" then
      model:load(branch)
    elseif branch.state ~= "unsupported" then
      branch.expanded = not branch.expanded
      render()
    end
  end
  local function map(key, callback, description)
    if type(callback) == "function" then
      local action = callback
      callback = function()
        if key ~= "<CR>" then
          pending_enter = nil
        end
        action()
      end
    end
    vim.keymap.set("n", key, callback, { buffer = buf, desc = description })
  end
  map("<CR>", function()
    pending_enter = nil
    local entry = selected()
    if not entry then
      return
    end
    local branch = entry.branch
    if not entry.node then
      toggle()
    elseif not branch or entry.reference or branch.state == "unsupported" then
      go_to_source()
    elseif branch.state == "unloaded" or branch.state == "loading" or branch.state == "error" then
      pending_enter = { branch = branch, path = entry.path }
      model:load(branch)
    elseif #branch.children == 0 then
      go_to_source()
    else
      toggle()
    end
  end, "Expand calls or open leaf source")
  map("gd", go_to_source, "Go to function")
  map("r", function()
    if view.follow then
      view.follow:cancel()
    end
    model:refresh()
  end, "Refresh call graph from original symbol")
  map("f", function()
    require("callgraph-follow").toggle(view)
  end, "Toggle following the editor function")
  map("gs", function()
    cancel_preview()
    local entry = selected()
    local sites = entry and entry.sites or {}
    if #sites == 0 then
      vim.notify("No call/reference sites returned by LSP for this row", vim.log.levels.INFO, { title = "Call graph" })
    elseif #sites == 1 then
      open_location(sites[1])
    else
      local generation = model.generation
      local owner = model
      vim.ui.select(sites, { prompt = "Call/reference site", format_item = location_text }, function(site)
        local current = vim.api.nvim_win_is_valid(win) and selected()
        if
          site
          and current
          and current.path == entry.path
          and vim.api.nvim_get_current_win() == win
          and generation == model.generation
          and model == owner
        then
          open_location(site)
        end
      end)
    end
  end, "Go to call/reference site")
  map("K", function()
    local entry = selected() or (model.info and { node = model.root })
    local lines = { summary() }
    if entry and entry.node then
      local item = entry.node.item
      lines = {
        label(item),
        "Source: " .. vim.uri_to_fname(item.uri) .. ":" .. (item.selectionRange.start.line + 1),
        "",
        summary(),
      }
      if model.info then
        lines[#lines + 1] = "Static values/initializers; not live runtime values."
        vim.list_extend(lines, model.info.lines)
      end
      if entry.sites and #entry.sites > 0 then
        lines[#lines + 1] = ""
        lines[#lines + 1] = "Call/reference sites (gs to open):"
        for _, site in ipairs(entry.sites) do
          lines[#lines + 1] = location_text(site)
        end
      end
    end
    if entry and entry.branch then
      lines[#lines + 1] = entry.branch.direction .. " calls: " .. entry.branch.state
      if entry.branch.error then
        lines[#lines + 1] = entry.branch.error
      end
    end
    vim.lsp.util.open_floating_preview(lines, "plaintext", { border = "rounded", max_width = 80 })
  end, "Show full function, source and request details")
  map("h", function()
    local entry = selected()
    if not entry then
      return
    end
    if not entry.reference and entry.branch and entry.branch.expanded then
      entry.branch.expanded = false
      render()
    elseif entry.parent then
      vim.api.nvim_win_set_cursor(win, { entry.parent, 0 })
    end
  end, "Collapse calls or go to parent")
  map("l", function()
    local entry, row = selected()
    if not entry or not entry.branch then
      return
    end
    if entry.reference or not entry.branch.expanded then
      toggle()
    elseif entry.branch.state == "unloaded" or entry.branch.state == "error" then
      model:load(entry.branch)
    elseif rows[row + 1] and rows[row + 1].parent == row then
      vim.api.nvim_win_set_cursor(win, { row + 1, 0 })
    end
  end, "Load/expand calls or go to child")
  for key, offset in pairs({ ["<Tab>"] = 1, ["<S-Tab>"] = -1 }) do
    map(key, function()
      local row = vim.api.nvim_win_get_cursor(win)[1]
      local count = vim.api.nvim_buf_line_count(buf)
      repeat
        row = (row - 1 + offset) % count + 1
      until rows[row]
      vim.api.nvim_win_set_cursor(win, { row, 0 })
    end, "Move between functions and call sections")
  end
  map("q", "<cmd>close<cr>", "Close call graph")
  local group = vim.api.nvim_create_augroup("callgraph.tree." .. buf, { clear = true })
  vim.api.nvim_create_autocmd("CursorMoved", { group = group, buffer = buf, callback = schedule_preview })
  vim.api.nvim_create_autocmd({ "WinResized", "VimResized" }, {
    group = group,
    callback = function()
      if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_width(win) - 2 ~= last_width then
        render()
      end
    end,
  })
  vim.api.nvim_create_autocmd("BufWipeout", {
    group = group,
    buffer = buf,
    once = true,
    callback = function()
      cancel_preview()
      if view.pending then
        view.pending:close()
      end
      if view.follow then
        view.follow:close()
      end
      views[win] = nil
      model:close()
      vim.api.nvim_del_augroup_by_id(group)
    end,
  })
  function view:replace(replacement)
    cancel_preview()
    if self.pending and self.pending ~= replacement then
      self.pending:close()
    end
    pending_enter, preview_key = nil, nil
    model.on_change = nil
    model:close()
    model, self.model = replacement, replacement
    model.view = self
    source_win = model.win
    for option in pairs(window_options) do
      source_options[option] = vim.wo[source_win][option]
    end
    rows, first = {}, {}
    model.on_change = render
    render()
  end
  model.on_change = render
  render()
  return buf
end

return M
