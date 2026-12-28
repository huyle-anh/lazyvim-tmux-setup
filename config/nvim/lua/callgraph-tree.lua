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

local function location_text(location)
  local pos = location.range.start
  return vim.uri_to_fname(location.uri) .. ":" .. (pos.line + 1) .. ":" .. (pos.character + 1)
end

local function preview_location(entry)
  if entry.site then
    return entry.site, "call"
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

local function label(item, room)
  local name = (item.name or "anonymous"):gsub("%c", " ")
  local detail = kind(item)
  local tag = detail and " [" .. detail .. "]" or ""
  if room then
    name = clip(name, room - vim.fn.strdisplaywidth(tag))
  end
  return name .. tag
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
    return branch.direction == "incoming" and " [no callers found]" or " [no callees found]"
  end
  return not branch.expanded and " [+]" or ""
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
  local go_to_source, schedule_preview
  local preview_timer, preview_key
  local function cancel_preview()
    if preview_timer and not preview_timer:is_closing() then
      preview_timer:stop()
      preview_timer:close()
    end
    preview_timer = nil
  end

  local origin, highlight
  local function clear_preview(restore)
    cancel_preview()
    if highlight then
      pcall(vim.fn.matchdelete, highlight, source_win)
      highlight = nil
    end
    if
      restore
      and origin
      and vim.api.nvim_win_is_valid(source_win)
      and vim.api.nvim_win_get_buf(source_win) == origin.preview_buf
      and vim.deep_equal(vim.api.nvim_win_get_cursor(source_win), origin.preview_pos)
      and vim.api.nvim_buf_is_loaded(origin.buf)
      and vim.api.nvim_buf_get_changedtick(origin.buf) == origin.tick
    then
      vim.api.nvim_win_set_buf(source_win, origin.buf)
      vim.api.nvim_win_call(source_win, function()
        vim.fn.winrestview(origin.view)
      end)
    end
    origin, preview_key = nil, nil
  end

  local function summary()
    local mode = view.follow and view.follow.enabled and "Follow ON" or "Pinned"
    local item = model.root.item
    local file = vim.fn.fnamemodify(vim.uri_to_fname(item.uri), ":t")
    return mode .. " · " .. (model.status or file .. ":" .. (item.selectionRange.start.line + 1))
  end

  local function line_label(entry)
    local target = preview_location(entry)
    local line = ":" .. (target.range.start.line + 1)
    if entry.site and #entry.sites > 1 then
      line = line .. (" (%d/%d)"):format(entry.index, #entry.sites)
    end
    return line
  end

  local function children(branch)
    local entries = {}
    for _, child in ipairs(branch.children) do
      local sites = branch.callsites[child.key]
      local incoming = branch.direction == "incoming"
      for i = 1, incoming and math.max(1, #sites) or 1 do
        entries[#entries + 1] = { branch = child, sites = sites, site = incoming and sites[i] or nil, index = i }
      end
    end
    return entries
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
        if entry.node and entry.branch then
          local target, target_kind = preview_location(entry)
          local short = line_label(entry)
          local location = target_kind .. " " .. vim.fn.fnamemodify(vim.uri_to_fname(target.uri), ":t") .. short
          local available = width - vim.fn.strdisplaywidth(lines[row]) - 2
          local annotation = available >= vim.fn.strdisplaywidth(location) and location or short
          annotations[#annotations + 1] = { row = row, text = annotation }
        end
      end
      return row
    end
    add(
      model.info and model.info.title or (model.info and "Symbol: " or "Current: ") .. label(model.root.item),
      { node = model.root, path = "root" },
      model.info and model.info.config_lines ~= nil
    )
    add(summary())
    local toggle_hint = view.follow and view.follow.enabled and "f pin" or "f enable Follow"
    if model.info and model.info.rows then
      add(toggle_hint .. " · Enter open · h/l fold · r refresh", nil, true)
      add("")
      local function render_items(items, path, parent)
        for i, item in ipairs(items) do
          local key = path .. "/" .. i
          local entry = (item.children or item.location)
              and { path = key, location = item.location, inspector = item, parent = parent }
            or nil
          local suffix = item.loading and " [loading]" or item.children and (item.expanded and " [-]" or " [+]") or ""
          local row = add(item.text .. suffix, entry, true)
          if item.expanded then
            render_items(item.children, key, row)
          end
        end
      end
      render_items(model.info.rows, "root")
    elseif model.info then
      add(toggle_hint .. " · Enter source · r refresh")
      add("")
      if model.info.kind ~= "macro" then
        add("Static values/initializers; not live runtime values.", nil, true)
        add("")
      end
      for i, line in ipairs(model.info.config_lines or model.info.lines) do
        local location = model.info.config_links and model.info.config_links[i]
        add(line, location and { path = "config/" .. i, location = location }, true)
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
    else
      add(toggle_hint .. " · Enter open · h/l fold · q back")
    end
    for _, section in ipairs(model.sections) do
      add("")
      local entries = children(section)
      local title = section.direction == "incoming" and "INCOMING" or "OUTGOING"
      if section.state == "loaded" then
        title = title .. " (" .. #entries .. ")"
      end
      local header = add(title .. suffix(section), { branch = section, path = section.direction })
      first[section.key] = 1
      local seen = { [model.root.key] = true }
      local ancestors = { [model.root.key] = true }
      local function visit(items, prefix, parent, parent_path)
        for i, entry in ipairs(items) do
          local branch = entry.branch
          local node = branch.node
          local reference = ancestors[node.key] and "cycle" or seen[node.key] and "shared" or nil
          local tag = reference and " [" .. reference .. "]" or suffix(branch)
          if entry.index > 1 and reference == "shared" then
            tag = " ↖"
          end
          local last = i == #items
          local indent = prefix .. (last and "└─ " or "├─ ")
          entry.node, entry.parent, entry.reference = node, parent, reference
          entry.path = parent_path .. "/" .. node.id .. "." .. entry.index
          local reserve = 2 + #line_label(entry)
          local room = width - reserve - vim.fn.strdisplaywidth(indent .. tag)
          if room < vim.fn.strdisplaywidth(label(node.item)) and tag == " [+]" and kind(node.item) then
            room = room + #tag
            tag = ""
          end
          local row = add(indent .. label(node.item, room) .. tag, entry)
          if not reference then
            seen[node.key] = true
            if branch.expanded then
              ancestors[node.key] = true
              visit(children(branch), prefix .. (last and "   " or "│  "), row, entry.path)
              ancestors[node.key] = nil
            end
          end
        end
      end
      if section.expanded then
        visit(entries, "", header, section.direction)
      end
    end
    vim.bo[buf].modifiable = true
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.bo[buf].modifiable, vim.bo[buf].modified = false, false
    vim.api.nvim_buf_clear_namespace(buf, namespace, 0, -1)
    for row, entry in pairs(rows) do
      if entry.reference or not entry.node then
        vim.api.nvim_buf_set_extmark(buf, namespace, row - 1, 0, {
          line_hl_group = entry.inspector and entry.inspector.active and "Visual"
            or entry.reference and "Comment"
            or "Title",
        })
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
    if reason ~= "kconfig" then
      vim.api.nvim_win_set_cursor(win, { paths[previous] or 1, 0 })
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
        if not vim.api.nvim_buf_is_loaded(target) then
          model:track(target)
        end
        vim.fn.bufload(target)
        if not model:valid() then
          return
        end
        local pos = location.range.start
        local line = vim.api.nvim_buf_get_lines(target, pos.line, pos.line + 1, false)[1]
        if not line then
          return
        end
        if highlight then
          pcall(vim.fn.matchdelete, highlight, source_win)
        end
        if
          not origin
          or origin.preview_buf ~= vim.api.nvim_win_get_buf(source_win)
          or not vim.deep_equal(origin.preview_pos, vim.api.nvim_win_get_cursor(source_win))
        then
          origin = {
            buf = vim.api.nvim_win_get_buf(source_win),
            view = vim.api.nvim_win_call(source_win, function()
              return vim.fn.winsaveview()
            end),
          }
        end
        origin.tick = origin.tick or vim.api.nvim_buf_get_changedtick(origin.buf)
        vim.api.nvim_win_set_buf(source_win, target)
        vim.api.nvim_win_set_cursor(
          source_win,
          { pos.line + 1, vim.str_byteindex(line, model.encoding, pos.character, false) }
        )
        vim.api.nvim_win_call(source_win, function()
          vim.cmd("normal! zvzz")
        end)
        origin.preview_buf, origin.preview_pos = target, vim.api.nvim_win_get_cursor(source_win)
        highlight = vim.fn.matchaddpos("Visual", { pos.line + 1 }, 10, -1, { window = source_win })
        shown = true
      end)
      view.previewing = false
      return shown
    end
    clear_preview(false)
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
    local entry = selected() or (model.info and { node = model.root })
    if entry and entry.inspector and entry.location then
      return open_location(entry.location)
    end
    if entry and entry.location then
      entry = { node = model.root }
    end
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
    vim.keymap.set("n", key, callback, { buffer = buf, desc = description })
  end
  local function toggle_item(item)
    item.expanded = not item.expanded
    if item.expanded and item.load and not item.loading then
      item.load()
    end
    render()
  end
  map("<CR>", function()
    local entry = selected()
    if entry and entry.inspector and entry.inspector.children and not entry.inspector.member then
      toggle_item(entry.inspector)
    elseif entry and entry.location then
      open_location(entry.location)
    elseif model.info and (not model.info.rows or (entry and entry.node)) then
      go_to_source()
    elseif entry and entry.node then
      cancel_preview()
      local target = preview_location(entry)
      open_location(target)
    elseif entry then
      toggle()
    end
  end, "Open preview or toggle section")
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
    if entry and entry.location then
      lines[#lines + 1] = location_text(entry.location)
    elseif entry and entry.node then
      local item = entry.node.item
      lines = {
        label(item),
        "Source: " .. vim.uri_to_fname(item.uri) .. ":" .. (item.selectionRange.start.line + 1),
        "",
        summary(),
      }
      if model.info then
        lines[#lines + 1] = "Static values/initializers; not live runtime values."
        vim.list_extend(lines, model.info.config_lines or model.info.lines)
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
  local function collapse()
    local entry = selected()
    if not entry then
      return
    end
    if entry.inspector and entry.inspector.expanded then
      entry.inspector.expanded = false
      render()
    elseif not entry.reference and entry.branch and entry.branch.expanded then
      entry.branch.expanded = false
      render()
    elseif entry.parent then
      vim.api.nvim_win_set_cursor(win, { entry.parent, 0 })
    end
  end
  map("h", collapse, "Collapse calls or go to parent")
  local function expand()
    local entry, row = selected()
    if entry and entry.inspector and entry.inspector.children then
      if not entry.inspector.expanded then
        toggle_item(entry.inspector)
      elseif #entry.inspector.children > 0 then
        vim.api.nvim_win_set_cursor(win, { row + 1, 0 })
      end
      return
    end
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
  end
  map("l", expand, "Load/expand calls or go to child")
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
  map("<Left>", collapse, "Collapse calls")
  map("<Right>", expand, "Expand calls")
  map("q", function()
    clear_preview(true)
    if vim.fn.winnr("$") == 1 then
      local target = vim.api.nvim_buf_is_valid(model.buf) and model.buf or vim.api.nvim_create_buf(true, false)
      vim.api.nvim_win_set_buf(win, target)
      for option, value in pairs(source_options) do
        vim.wo[win][option] = value
      end
    else
      vim.api.nvim_win_close(win, true)
    end
  end, "Close and return from preview")
  local group = vim.api.nvim_create_augroup("callgraph.tree." .. buf, { clear = true })
  vim.api.nvim_create_autocmd("WinLeave", {
    group = group,
    buffer = buf,
    callback = function()
      cancel_preview()
      preview_key = nil
      if highlight then
        pcall(vim.fn.matchdelete, highlight, source_win)
        highlight = nil
      end
    end,
  })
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
      clear_preview(false)
      if view.pending then
        view.pending:close()
      end
      if view.follow then
        view.follow:close()
      end
      views[win] = nil
      model:close()
      require("callgraph-view").unload(model.tab)
      vim.api.nvim_del_augroup_by_id(group)
    end,
  })
  vim.api.nvim_create_autocmd("WinClosed", {
    group = group,
    pattern = tostring(win),
    once = true,
    nested = true,
    callback = function()
      if vim.api.nvim_buf_is_valid(buf) then
        vim.api.nvim_buf_delete(buf, { force = true })
      end
    end,
  })
  function view:replace(replacement)
    if self.pending and self.pending ~= replacement then
      self.pending:close()
    end
    clear_preview(false)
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
  require("callgraph-follow").toggle(view)
  return buf
end

return M
