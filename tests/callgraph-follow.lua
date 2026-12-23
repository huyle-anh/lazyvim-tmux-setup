local ok, message = xpcall(function()
  local root, case = vim.env.CALLGRAPH_FIXTURE, vim.env.CALLGRAPH_CASE
  vim.opt.rtp:prepend(vim.env.CALLGRAPH_TEST_ROOT .. "/config/nvim")
  local path = root .. "/source.c"
  vim.fn.writefile({
    "int alpha(void) {",
    "  return beta();",
    "}",
    "",
    "int beta(void) {",
    "  return 2;",
    "}",
    "",
    "int gamma(void) {",
    "  return alpha();",
    "}",
  }, path)
  local caller_path = root .. "/caller.c"
  vim.fn.writefile({ "int external(void) {", "  return beta();", "}" }, caller_path)
  vim.cmd.edit(path)
  local source, editor = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local function range(first, last, col, ending)
    return { start = { line = first, character = col or 0 }, ["end"] = { line = last, character = ending or 1 } }
  end
  local function symbols(uri)
    uri = uri or vim.uri_from_fname(path)
    local buf = vim.fn.bufnr(vim.uri_to_fname(uri))
    local result = {}
    local lines = buf > 0 and vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_lines(buf, 0, -1, false)
      or vim.fn.readfile(vim.uri_to_fname(uri))
    for row, line in ipairs(lines) do
      local name = line:match("^int (%w+)%(")
      if name then
        result[#result + 1] = {
          name = name,
          kind = 12,
          uri = uri,
          data = name,
          range = range(row - 1, row + 1),
          selectionRange = range(row - 1, row - 1, 4, 4 + #name),
        }
      end
    end
    return result
  end
  local client = { id = 42, offset_encoding = "utf-16" }
  local calls, held, cancelled, notices = {}, {}, {}, {}
  local hold, fail
  local server_ready = true
  function client:supports_method(method)
    return method ~= "textDocument/hover" and method ~= "textDocument/definition"
  end
  function client:is_stopped()
    return false
  end
  function client:cancel_request(id)
    cancelled[#cancelled + 1] = id
  end
  function client:request(method, params, callback)
    calls[#calls + 1] = { method = method, params = params }
    local id = #calls
    if case == "rejected_symbols" and method == "textDocument/documentSymbol" and id == 4 then
      return false, nil
    end
    local function reply()
      local result = {}
      if method == "textDocument/documentSymbol" then
        result = symbols(params.textDocument.uri)
        if ((case == "empty_symbols" or case == "empty_idle") and #calls == 4) or case == "empty_forever" then
          result = {}
        end
      elseif method == "textDocument/prepareCallHierarchy" then
        if case == "callee" and params.position.line == 1 and params.position.character == 9 then
          result = { symbols()[2] }
        end
        for _, item in ipairs(symbols(params.textDocument.uri)) do
          if params.position.line == item.selectionRange.start.line then
            result = { item }
          end
        end
      elseif method == "callHierarchy/incomingCalls" and params.item.name == "alpha" then
        result = { { from = symbols()[3], fromRanges = { range(9, 9, 9, 14) } } }
      elseif method == "callHierarchy/incomingCalls" and params.item.name == "beta" and case == "external_update" then
        result = { { from = symbols(vim.uri_from_fname(caller_path))[1], fromRanges = {} } }
      end
      callback(method == fail and { message = "fixture failure" } or nil, vim.deepcopy(result))
    end
    if method == hold then
      held[#held + 1] = reply
    elseif case == "sync_symbols" and method == "textDocument/documentSymbol" then
      reply()
    else
      vim.defer_fn(reply, 2)
    end
    return true, id
  end
  vim.lsp.get_clients = function()
    return server_ready and { client } or {}
  end
  vim.notify = function(text)
    notices[#notices + 1] = text
  end
  local function wait(predicate, reason)
    assert(vim.wait(2500, predicate, 5), reason)
  end
  local function idle(ms)
    vim.wait(ms or 720, function()
      return false
    end, 10)
  end
  local viewer = require("callgraph-view")
  vim.api.nvim_win_set_cursor(editor, { 1, 5 })
  viewer.run()
  wait(function()
    return vim.bo.filetype == "callgraph" and viewer.last_model.pending == 0
  end, "Initial graph missing")
  local initial = viewer.last_model
  local tree, tree_buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  local function press(key)
    local action = vim.fn.maparg(key, "n", false, true)
    assert(type(action.callback) == "function", "Missing call tree action: " .. key)
    action.callback()
  end
  local function text()
    return table.concat(vim.api.nvim_buf_get_lines(tree_buf, 0, -1, false), "\n")
  end
  local function count(method)
    local total = 0
    for _, call in ipairs(calls) do
      if call.method == method then
        total = total + 1
      end
    end
    return total
  end
  local function move(row, col)
    vim.api.nvim_set_current_win(editor)
    vim.api.nvim_win_set_cursor(editor, { row, col or 2 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = source })
  end
  if case == "default" then
    assert(text():find("Pinned", 1, true), "Follow must start pinned")
    assert(not package.loaded["callgraph-follow"], "Follow loaded before being enabled")
    move(6)
    idle()
    assert(#calls == 3 and initial.root.item.name == "alpha", "Pinned tree followed the editor")
  else
    press("f")
    assert(text():find("Follow ON", 1, true), "Follow mode is not visible")
    if case == "busy_tree" then
      hold = "callHierarchy/incomingCalls"
      initial:load(initial.sections[1].children[1])
      assert(initial.pending == 1)
      hold = nil
      move(6)
      wait(function()
        return viewer.last_model.root.item.name == "beta"
      end, "Old branch blocked moving to another function")
      held[1]()
      assert(initial.closed and viewer.last_model.root.item.name == "beta")
    elseif case == "commandline" then
      move(6)
      local saw_commandline = false
      vim.defer_fn(function()
        saw_commandline = vim.api.nvim_get_mode().mode == "c"
      end, 700)
      vim.api.nvim_feedkeys(vim.keycode([[:<C-r>=luaeval("vim.wait(800)")<CR><Esc>]]), "xt", false)
      assert(saw_commandline and vim.api.nvim_get_mode().mode == "n", "Fixture did not leave real command-line mode")
      wait(function()
        return viewer.last_model.root.item.name == "beta"
      end, "Leaving command-line mode did not resume Follow")
    elseif case == "visual_timer" or case == "visual_reply" then
      if case == "visual_reply" then
        hold = "textDocument/documentSymbol"
      end
      move(6)
      if hold then
        wait(function()
          return #held > 0
        end, "No pending symbol reply before Visual mode")
      end
      vim.cmd("normal! v")
      assert(vim.api.nvim_get_mode().mode == "v", "Fixture did not enter actual Visual mode")
      if hold then
        hold = nil
        for _, reply in ipairs(held) do
          reply()
        end
      end
      idle()
      vim.cmd("normal! v")
      assert(vim.api.nvim_get_mode().mode == "n", "Fixture did not return to actual Normal mode")
      wait(function()
        return viewer.last_model.root.item.name == "beta"
      end, "Returning to Normal mode without moving the cursor did not resume Follow")
    elseif case == "attach_late" then
      server_ready = false
      move(6)
      idle(2300)
      server_ready = true
      vim.api.nvim_exec_autocmds("LspAttach", { buffer = source, data = { client_id = client.id } })
      wait(function()
        return viewer.last_model.root.item.name == "beta"
      end, "A server attaching after the idle check did not resume Follow")
    elseif case == "empty_idle" or case == "rejected_symbols" then
      move(6)
      wait(function()
        return viewer.last_model.root.item.name == "beta"
      end, "A temporary symbol request failure did not recover while the cursor remained idle")
      assert(count("textDocument/documentSymbol") == 2, "Empty reply recovery repeated successful requests")
    elseif case == "empty_forever" then
      move(6)
      idle(2300)
      assert(
        viewer.last_model == initial and count("textDocument/documentSymbol") == 3,
        "Empty document symbols were not retried with a bounded budget"
      )
    elseif case == "empty_symbols" then
      move(6)
      idle(800)
      move(10)
      wait(function()
        return viewer.last_model.root.item.name == "gamma"
      end, "A temporary empty symbol reply permanently prevented Follow")
    elseif case == "basic" then
      move(6)
      wait(function()
        return viewer.last_model.root.item.name == "beta" and viewer.last_model.pending == 0
      end, "Follow did not select the function containing the cursor")
      assert(
        vim.api.nvim_get_current_win() == editor and vim.api.nvim_win_get_cursor(editor)[1] == 6,
        "Follow changed editor focus or cursor"
      )
      assert(
        vim.api.nvim_win_get_buf(tree) == tree_buf and #vim.api.nvim_list_wins() == 2,
        "Follow replaced or duplicated the tree pane"
      )
      assert(initial.closed and text():find("Current: beta", 1, true))
      assert(#calls == 7, "Follow fetched more than symbols plus the first hierarchy level")
    elseif case == "callee" then
      move(2, 10)
      wait(function()
        return viewer.last_model.root.item.name == "beta"
      end, "Name under cursor did not select beta")
      local before = #calls
      move(2, 12)
      idle()
      assert(#calls == before, "Moving within a callee repeated requests")
      move(2, 13)
      wait(function()
        return viewer.last_model.root.item.name == "alpha"
      end, "Opening parenthesis did not return to alpha")
    elseif case == "same_function" then
      move(2, 6)
      idle()
      assert(
        viewer.last_model == initial and count("textDocument/prepareCallHierarchy") == 1,
        "Reading the return statement retargeted alpha's tree"
      )
      local before = #calls
      move(2, 3)
      idle()
      assert(#calls == before, "Moving within one function repeated symbol/hierarchy requests")
    elseif case == "other_buffer" then
      move(2)
      idle()
      local other_path = root .. "/other.c"
      vim.fn.writefile({ "int delta(void) {", "  return 4;", "}" }, other_path)
      local other = vim.fn.bufadd(other_path)
      vim.fn.bufload(other)
      vim.api.nvim_win_set_buf(editor, other)
      vim.api.nvim_win_set_cursor(editor, { 2, 2 })
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = other })
      wait(function()
        return viewer.last_model.root.item.name == "delta"
      end, "Follow did not switch source buffers")
      assert(viewer.last_model.buf == other and vim.api.nvim_get_current_win() == editor)
      vim.api.nvim_win_set_buf(editor, source)
      move(6)
      wait(function()
        return viewer.last_model.root.item.name == "beta"
      end, "Follow did not return to the original buffer")
      assert(count("textDocument/documentSymbol") == 2, "Per-buffer symbol cache was not reused")
    elseif case == "unrelated_event" or case == "unrelated_pending" then
      if case == "unrelated_pending" then
        hold = "textDocument/documentSymbol"
      end
      move(6)
      if hold then
        wait(function()
          return #held > 0
        end, "No held symbol response")
      else
        idle(100)
      end
      local scratch = vim.api.nvim_create_buf(false, true)
      vim.api.nvim_exec_autocmds("TextChanged", { buffer = scratch })
      hold = nil
      for _, reply in ipairs(held) do
        reply()
      end
      wait(function()
        return viewer.last_model.root.item.name == "beta"
      end, "An unrelated buffer event cancelled source Follow")
    elseif case == "debounce" then
      move(6)
      idle(160)
      move(10)
      wait(function()
        return viewer.last_model.root.item.name == "gamma"
      end, "Latest function was not followed")
      for _, call in ipairs(calls) do
        assert(
          call.method ~= "textDocument/prepareCallHierarchy" or call.params.position.line ~= 4,
          "Rapid movement prepared an abandoned function"
        )
      end
    elseif case == "pin" then
      move(6)
      idle(100)
      vim.api.nvim_set_current_win(tree)
      press("f")
      move(6)
      idle()
      assert(#calls == 3 and text():find("Pinned", 1, true), "Disabling Follow left pending work")
    elseif case == "sync_symbols" then
      move(6)
      wait(function()
        return viewer.last_model.root.item.name == "beta" and viewer.last_model.pending == 0
      end, "Synchronous document symbols did not update the tree")
      vim.api.nvim_set_current_win(tree)
      press("f")
      assert(#cancelled == 0, "Follow tried to cancel an already-completed symbol request")
    elseif case == "symbols_late" or case == "prepare_late" then
      hold = case == "symbols_late" and "textDocument/documentSymbol" or "textDocument/prepareCallHierarchy"
      move(6)
      wait(function()
        return #held > 0
      end, "Follow did not reach the delayed request")
      vim.api.nvim_set_current_win(tree)
      press("f")
      for _, reply in ipairs(held) do
        reply()
      end
      idle(100)
      assert(viewer.last_model == initial and #cancelled > 0, "A late Follow reply replaced a pinned tree")
      assert(vim.api.nvim_get_current_win() == tree)
    elseif case == "close" then
      hold = "textDocument/documentSymbol"
      move(6)
      wait(function()
        return #held > 0
      end, "No pending symbol request")
      vim.api.nvim_win_close(tree, true)
      for _, reply in ipairs(held) do
        reply()
      end
      idle(100)
      assert(
        #vim.api.nvim_list_wins() == 1 and initial.closed and require("callgraph-tree").get() == nil,
        "Follow reopened a closed tree"
      )
    elseif case == "outside" then
      move(4)
      idle()
      assert(
        viewer.last_model == initial and #notices == 0,
        "Outside-function cursor changed the tree or produced errors"
      )
    elseif case == "preview" then
      for row, line in ipairs(vim.api.nvim_buf_get_lines(tree_buf, 0, -1, false)) do
        if line:find("gamma", 1, true) then
          vim.api.nvim_win_set_cursor(tree, { row, 0 })
        end
      end
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = tree_buf })
      idle(800)
      assert(viewer.last_model == initial and #calls == 3, "Tree preview triggered a Follow feedback loop")
    elseif case == "insert" then
      move(6)
      idle(100)
      vim.api.nvim_exec_autocmds("InsertEnter", { buffer = source })
      idle()
      assert(#calls == 3, "Follow continued after entering Insert mode")
    elseif case == "cache_edit" then
      move(6)
      wait(function()
        return viewer.last_model.root.item.name == "beta"
      end, "Beta was not followed")
      vim.api.nvim_buf_set_lines(source, 0, 0, false, { "/* moved functions */" })
      move(11)
      wait(function()
        return viewer.last_model.root.item.name == "gamma"
      end, "Edited buffer was not followed")
      assert(
        count("textDocument/documentSymbol") == 2 and viewer.last_model.root.item.selectionRange.start.line == 9,
        "Document symbols were reused after their buffer changed"
      )
    elseif case == "external_update" then
      move(6)
      wait(function()
        return viewer.last_model.root.item.name == "beta" and viewer.last_model.pending == 0
      end, "Beta did not load before its caller changed")
      local old = viewer.last_model
      vim.fn.writefile({ "/* external caller moved */", "int external(void) {", "  return beta();", "}" }, caller_path)
      move(6, 3)
      wait(function()
        return viewer.last_model ~= old and viewer.last_model.pending == 0
      end, "Same-root Follow kept stale external caller locations")
      assert(count("textDocument/documentSymbol") == 1, "External edits invalidated unchanged source symbols")
    elseif case == "failure" then
      fail = "textDocument/prepareCallHierarchy"
      move(6)
      idle(800)
      assert(
        viewer.last_model == initial and vim.api.nvim_get_current_win() == editor and #notices == 0,
        "A background failure destroyed the old graph or interrupted editing"
      )
      fail = nil
      move(6, 3)
      wait(function()
        return viewer.last_model.root.item.name == "beta"
      end, "Follow could not recover from a transient prepare failure")
    else
      error("Unknown Follow case " .. case)
    end
  end
  print("PASS: call tree Follow " .. case)
end, debug.traceback)
if ok then
  vim.cmd("qall!")
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd("cquit 1")
end
