local ok, message = xpcall(function()
  local root, case = vim.env.CALLGRAPH_FIXTURE, vim.env.CALLGRAPH_CASE
  vim.opt.rtp:prepend(vim.env.CALLGRAPH_TEST_ROOT .. "/config/nvim")
  local path, caller_path, extra_path = root .. "/source.c", root .. "/caller.c", root .. "/extra.c"
  vim.fn.writefile({ "void target(void) { callee(); }", "void callee(void) {}" }, path)
  vim.fn.writefile({ "void caller(void) {", "  target();", "  target();", "}" }, caller_path)
  vim.fn.writefile({ "void late(void) {}", "const void *registration = target;" }, extra_path)
  vim.cmd.edit(path)
  local source, source_win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_cursor(0, { 1, 7 })
  local function range(line, first, last)
    return { start = { line = line, character = first }, ["end"] = { line = line, character = last } }
  end
  local function item(name, file, line, kind)
    local selection = range(line, 5, 5 + #name)
    return {
      name = name,
      kind = kind or 12,
      data = name,
      uri = vim.uri_from_fname(file),
      range = selection,
      selectionRange = selection,
    }
  end
  local caller = item("caller", caller_path, 0)
  local late = item("late", extra_path, 0)
  local registration = item("registration", extra_path, 1, 13)
  registration.selectionRange = range(1, 12, 24)
  registration.range = registration.selectionRange
  local hidden, hold, fail = false, false, false
  local root_name = "target"
  local mutate = case:find("^discovery_") ~= nil
  if case:find("discovery_loaded", 1, true) then
    vim.fn.bufload(vim.fn.bufadd(caller_path))
  end
  local requests, held, notices = {}, {}, {}
  vim.notify = function(text)
    notices[#notices + 1] = text
  end
  local client = { offset_encoding = "utf-16" }
  function client:supports_method(method)
    return method ~= "textDocument/hover" and method ~= "textDocument/definition"
  end
  function client:cancel_request() end
  vim.lsp.get_clients = function()
    return { client }
  end
  function client:request(method, params, callback)
    requests[#requests + 1] = { method = method, params = params }
    local function reply()
      local result = {}
      if method == "textDocument/prepareCallHierarchy" then
        local lines = vim.api.nvim_buf_get_lines(source, 0, -1, false)
        for row, line in ipairs(lines) do
          if line:find("void " .. root_name, 1, true) then
            result = { item(root_name, path, row - 1) }
          end
        end
      elseif method == "callHierarchy/incomingCalls" and params.item.name == "target" and not hidden then
        result = {
          { from = caller, fromRanges = { range(1, 2, 8) } },
          { from = caller, fromRanges = { range(2, 2, 8), range(1, 2, 8) } },
          { from = late, fromRanges = {} },
          { from = registration, fromRanges = { range(1, 27, 33) } },
        }
      elseif method == "callHierarchy/outgoingCalls" and params.item.name == "target" and not hidden then
        local row = vim.api.nvim_buf_line_count(source) - 1
        result = { { to = item("callee", path, row), fromRanges = { range(row - 1, 19, 25) } } }
      end
      if mutate and method == "callHierarchy/incomingCalls" then
        mutate = false
        if case:find("loaded", 1, true) then
          vim.api.nvim_buf_set_lines(vim.fn.bufnr(caller_path), 0, 0, false, { "/* changed while loading */" })
        elseif case:find("delete", 1, true) then
          vim.fn.delete(caller_path)
        else
          vim.fn.writefile({ "/* changed while loading */", "void caller(void) {}" }, caller_path)
        end
      end
      callback(fail and { message = "fixture failure" } or nil, vim.deepcopy(result))
    end
    if hold then
      held[#held + 1] = reply
    else
      vim.defer_fn(reply, 1)
    end
    return true, #requests
  end
  local viewer = require("callgraph-view")
  local function wait(predicate, reason)
    assert(vim.wait(3000, predicate, 5), reason)
  end
  local function ready()
    return vim.bo.filetype == "callgraph" and viewer.last_model.pending == 0
  end
  local function lines()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end
  local function select(name)
    for row, line in ipairs(lines()) do
      if line:find(name, 1, true) then
        vim.api.nvim_win_set_cursor(0, { row, 0 })
        return
      end
    end
    error("Missing tree row: " .. name)
  end
  local function press(key)
    local mapping = vim.fn.maparg(key, "n", false, true)
    assert(type(mapping.callback) == "function", "Missing tree action: " .. key)
    mapping.callback()
  end
  if case == "refresh" or case:find("^refresh_discovery_") then
    hidden = true
  end
  viewer.run()
  wait(ready, "Tree did not load")
  local model, tree_win = viewer.last_model, vim.api.nvim_get_current_win()
  if case:find("^reuse_") then
    local old_buf = vim.api.nvim_get_current_buf()
    if case == "reuse_pending" then
      select("caller")
      hold = true
      press("l")
      hold = false
    elseif case == "reuse_other_source" then
      vim.api.nvim_set_current_win(source_win)
      vim.cmd("leftabove vsplit")
      source_win = vim.api.nvim_get_current_win()
    elseif case == "reuse_duplicates" then
      vim.cmd("vsplit")
    end
    local windows = #vim.api.nvim_list_wins()
    vim.api.nvim_set_current_win(source_win)
    vim.api.nvim_win_set_cursor(0, { 2, 7 })
    root_name = "callee"
    viewer.run()
    wait(ready, "Second graph did not load")
    assert(
      #vim.api.nvim_list_wins() == windows - (case == "reuse_duplicates" and 1 or 0),
      "Opening another function created or retained extra call tree panes"
    )
    if case ~= "reuse_duplicates" then
      assert(vim.api.nvim_get_current_win() == tree_win, "Second graph did not reuse the original pane")
    end
    tree_win, windows = vim.api.nvim_get_current_win(), #vim.api.nvim_list_wins()
    assert(
      viewer.last_model.root.item.name == "callee" and lines()[1] == "Current: callee",
      "Reused pane kept the previous function"
    )
    assert(
      model.closed and vim.api.nvim_get_current_buf() == old_buf,
      "Replacing a graph did not keep a stable tree buffer and dispose the old model"
    )
    for _, reply in ipairs(held) do
      reply()
    end
    assert(
      vim.api.nvim_get_current_win() == tree_win and viewer.last_model.root.item.name == "callee",
      "A previous graph's late result interrupted the replacement"
    )
    select("Current:")
    press("gd")
    assert(vim.api.nvim_get_current_win() == source_win and vim.api.nvim_win_get_cursor(0)[1] == 2)
    vim.cmd("wincmd p")
    assert(vim.api.nvim_get_current_win() == tree_win)
    press("r")
    wait(ready, "Reused graph could not refresh")
    vim.api.nvim_set_current_win(source_win)
    root_name = "target"
    vim.api.nvim_win_set_cursor(0, { 1, 7 })
    viewer.run()
    wait(ready, "Third graph did not load")
    assert(
      #vim.api.nvim_list_wins() == windows and vim.api.nvim_get_current_win() == tree_win,
      "Repeated runs accumulated graph panes"
    )
  elseif case:find("^preview_") then
    local tree_buf = vim.api.nvim_get_current_buf()
    local count = #requests
    local function move(name)
      select(name)
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = tree_buf })
    end
    move("caller")
    if case == "preview_incoming" then
      wait(function()
        return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(source_win)) == caller_path
      end, "Moving to an incoming row did not preview its caller file")
      assert(
        vim.api.nvim_win_get_cursor(source_win)[1] == 2 and vim.api.nvim_win_get_cursor(source_win)[2] == 2,
        "Incoming preview showed the function declaration instead of its call site"
      )
      assert(vim.api.nvim_get_current_win() == tree_win, "Preview took focus away from the tree")
      assert(vim.api.nvim_win_get_buf(tree_win) == tree_buf)
      local function annotation()
        local selected_row = vim.api.nvim_win_get_cursor(tree_win)[1] - 1
        for _, mark in ipairs(vim.api.nvim_buf_get_extmarks(tree_buf, -1, 0, -1, { details = true })) do
          if mark[2] == selected_row and mark[4].virt_text then
            return table.concat(vim.tbl_map(function(chunk)
              return chunk[1]
            end, mark[4].virt_text))
          end
        end
        return ""
      end
      assert(annotation():find("call caller.c:2", 1, true), "Incoming file/line annotation does not match its preview")
      vim.cmd("wincmd p")
      assert(vim.api.nvim_get_current_win() == source_win, "Preview changed the previous-window target")
      vim.cmd("wincmd p")
      move("callee")
      wait(function()
        return vim.api.nvim_win_get_buf(source_win) == source and vim.api.nvim_win_get_cursor(source_win)[1] == 2
      end, "Outgoing preview did not show the callee definition")
      assert(annotation():find("def source.c:2", 1, true), "Outgoing annotation did not identify the definition")
      move("late")
      wait(function()
        return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(source_win)) == extra_path
      end, "An incoming row without sites did not fall back to its symbol")
      assert(annotation():find("def extra.c:1", 1, true), "Missing-site fallback annotation was not a definition")
      move("callee")
      wait(function()
        return vim.api.nvim_win_get_buf(source_win) == source
      end, "Preview did not return to the source file")
      vim.api.nvim_win_close(tree_win, true)
      assert(
        vim.fn.bufloaded(caller_path) == 0 and vim.fn.bufloaded(extra_path) == 0,
        "Closing the tree kept preview-only buffers loaded"
      )
    elseif case == "preview_return" then
      wait(function()
        return vim.api.nvim_win_get_cursor(source_win)[1] == 2
      end, "Missing preview")
      assert(#vim.fn.getmatches(source_win) > 0, "Missing preview highlight")
      press("q")
      assert(
        vim.api.nvim_get_current_buf() == source and vim.api.nvim_win_get_cursor(source_win)[1] == 1,
        "Preview lost origin"
      )
      assert(#vim.fn.getmatches(source_win) == 0, "Closing left a highlight")
    elseif case == "preview_latest" then
      move("callee")
      wait(function()
        return vim.api.nvim_win_get_cursor(source_win)[1] == 2
      end, "Rapid navigation did not preview the latest row")
      assert(
        vim.api.nvim_win_get_buf(source_win) == source and vim.fn.bufloaded(caller_path) == 0,
        "Rapid navigation loaded an abandoned incoming preview"
      )
    elseif case == "preview_leave" then
      vim.api.nvim_set_current_win(source_win)
      vim.api.nvim_win_set_cursor(source_win, { 1, 0 })
      vim.wait(180, function()
        return false
      end, 10)
      assert(
        vim.api.nvim_get_current_win() == source_win
          and vim.api.nvim_win_get_buf(source_win) == source
          and vim.api.nvim_win_get_cursor(source_win)[1] == 1,
        "A delayed preview interrupted code being read"
      )
    elseif case == "preview_stale" then
      vim.fn.writefile({ "/* changed before preview */", "void caller(void) {}" }, caller_path)
      vim.wait(180, function()
        return false
      end, 10)
      assert(
        vim.api.nvim_win_get_buf(source_win) == source and vim.fn.bufloaded(caller_path) == 0,
        "Preview accepted stale call-site positions"
      )
    elseif case == "preview_close" then
      vim.api.nvim_win_close(tree_win, true)
      vim.wait(180, function()
        return false
      end, 10)
      assert(
        vim.api.nvim_get_current_win() == source_win and vim.fn.bufloaded(caller_path) == 0,
        "Closing the tree left a live preview callback"
      )
    elseif case == "preview_cancel" then
      viewer.cancel()
      vim.api.nvim_exec_autocmds("VimResized", {})
      vim.wait(180, function()
        return false
      end, 10)
      assert(
        vim.api.nvim_win_get_buf(source_win) == source and vim.fn.bufloaded(caller_path) == 0,
        "Cancellation restarted a pending preview"
      )
      move("callee")
      wait(function()
        return vim.api.nvim_win_get_cursor(source_win)[1] == 2
      end, "Moving to a new row could not resume preview after cancellation")
    elseif case == "preview_nopane" then
      vim.api.nvim_win_close(source_win, true)
      vim.wait(180, function()
        return false
      end, 10)
      assert(
        #vim.api.nvim_list_wins() == 1 and vim.api.nvim_get_current_win() == tree_win,
        "Automatic preview recreated a code pane that was deliberately closed"
      )
      press("q")
      assert(vim.api.nvim_get_current_buf() == source and model.closed, "q failed with only the tree window")
    end
    assert(#requests == count, "Moving through the tree issued extra hierarchy requests")
  elseif case:find("discovery", 1, true) then
    if case:find("^refresh_") then
      hidden, mutate = false, true
      press("r")
      wait(ready, "Discovery refresh did not finish")
    end
    assert(not model:valid(), "A file changed during discovery was accepted with stale LSP locations")
    select("Current:")
    press("gd")
    assert(vim.api.nvim_get_current_win() == tree_win, "Discovery race allowed stale source navigation")
  elseif case == "origin" or case == "caller" or case == "disk" or case == "unloaded" then
    if case == "origin" then
      vim.api.nvim_buf_set_lines(source, 0, 0, false, { "/* inserted before target */" })
      select("Current:")
    elseif case == "disk" then
      vim.fn.writefile({ "/* changed on disk */", "void caller(void) {}" }, caller_path)
      select("caller")
    else
      local other = vim.fn.bufadd(caller_path)
      vim.fn.bufload(other)
      if case == "caller" then
        select("caller")
        press("gd")
        assert(vim.api.nvim_get_current_win() == source_win)
        vim.cmd("wincmd p")
      end
      vim.api.nvim_buf_set_lines(other, 0, 0, false, { "/* inserted before caller */" })
      select("caller")
    end
    press("gd")
    assert(vim.api.nvim_get_current_win() == tree_win, "Stale source navigation moved focus to an outdated line")
    assert(not model:valid(), "Changed source was still marked valid")
    assert(#notices > 0, "Stale navigation had no refresh instruction")
  elseif case == "refresh" then
    hidden = false
    vim.api.nvim_buf_set_lines(source, 0, 0, false, { "/* inserted before target */" })
    press("r")
    wait(ready, "Refresh did not complete")
    assert(viewer.last_model.root.item.selectionRange.start.line == 1, "Refresh lost the original function")
    assert(viewer.last_model.node_count == 5, "Refresh reused an incomplete hierarchy snapshot")
    select("Current:")
    press("gd")
    assert(vim.api.nvim_get_current_win() == source_win and vim.api.nvim_win_get_cursor(0)[1] == 2)
    vim.cmd("wincmd p")
    local count = #requests
    press("r")
    wait(ready, "Second refresh did not complete")
    assert(#requests == count + 3, "Refresh did not requery both directions")
    assert(viewer.last_model.node_count == 5 and viewer.last_model.edge_count == 4, "Refresh leaked node/edge budgets")
  elseif case == "refresh_failure" then
    fail = true
    press("r")
    wait(function()
      return #notices > 0
    end, "Failed refresh was hidden")
    select("caller")
    press("gd")
    assert(vim.api.nvim_get_current_win() == tree_win, "Failed refresh allowed stale navigation")
    fail = false
    press("r")
    wait(ready, "Failed refresh could not retry")
    select("caller")
    press("gd")
    assert(vim.api.nvim_get_current_win() == source_win)
  elseif case == "refresh_late" then
    hold = true
    press("r")
    local old = held[1]
    hold = false
    hidden = true
    press("r")
    wait(ready, "Replacement refresh did not finish")
    old()
    assert(viewer.last_model.node_count == 1, "Late refresh replaced newer results")
  elseif case == "refresh_cancel" then
    hold = true
    press("r")
    viewer.cancel()
    assert(not table.concat(lines(), "\n"):find("Refreshing...", 1, true), "Cancelled refresh remained stuck loading")
    hold = false
    press("r")
    wait(ready, "Cancelled refresh could not restart")
  elseif case == "late_site_picker" then
    local choose, choice
    vim.ui.select = function(items, _, callback)
      choose, choice = callback, items[1]
    end
    select("caller")
    press("gs")
    press("r")
    wait(ready, "Refresh with pending site picker did not complete")
    select("caller")
    choose(choice)
    assert(vim.api.nvim_get_current_win() == tree_win, "An old site picker opened a location from before refresh")
  elseif case == "callsites" then
    select("caller")
    local choices, choose
    vim.ui.select = function(items, _, callback)
      choices, choose = items, callback
    end
    press("gs")
    assert(choices and #choices == 2, "Duplicate caller records lost or duplicated call sites")
    choose(choices[2])
    assert(
      vim.api.nvim_buf_get_name(0) == caller_path and vim.api.nvim_win_get_cursor(0)[1] == 3,
      "Incoming call site did not open the caller's selected call"
    )
    vim.cmd("wincmd p")
    select("callee")
    press("gs")
    assert(
      vim.api.nvim_buf_get_name(0) == path
        and vim.api.nvim_win_get_cursor(0)[1] == 1
        and vim.api.nvim_win_get_cursor(0)[2] == 19,
      "Outgoing call site opened the callee instead of its caller"
    )
    vim.cmd("wincmd p")
    select("caller")
    press("K")
    local details = ""
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if vim.api.nvim_win_get_config(win).relative ~= "" then
        details = details .. table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n")
      end
    end
    assert(
      details:find("caller.c:2", 1, true) and details:find("caller.c:3", 1, true),
      "Details omitted call site lines"
    )
  elseif case == "symbol_kind" then
    local text = table.concat(lines(), "\n")
    assert(text:find("registration [variable]", 1, true), "An initializer variable was displayed as a function")
    assert(text:find("INCOMING (4)", 1, true), "Incoming count does not include each site and fallback")
  else
    error("Unknown accuracy case: " .. tostring(case))
  end
  print("PASS: call tree accuracy " .. case)
end, debug.traceback)
if ok then
  vim.cmd("qall!")
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd("cquit 1")
end
