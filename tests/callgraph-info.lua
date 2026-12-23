local ok, message = xpcall(function()
  local root, case = vim.env.CALLGRAPH_FIXTURE, vim.env.CALLGRAPH_CASE
  vim.opt.rtp:prepend(vim.env.CALLGRAPH_TEST_ROOT .. "/config/nvim")
  local path = root .. "/values.c"
  vim.fn.writefile({ "#define VALUE 42", "int target(void) { return VALUE; }", "int value = 3;" }, path)
  vim.cmd.edit(path)
  local source, editor = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_cursor(editor, { 1, 8 })
  local range = { start = { line = 0, character = 8 }, ["end"] = { line = 0, character = 13 } }
  local uri = vim.uri_from_fname(path)
  local notices, calls, held = {}, {}, nil
  vim.notify = function(text)
    notices[#notices + 1] = text
  end
  local client = { id = 23, offset_encoding = "utf-16" }
  function client:supports_method(method)
    return case ~= "hover_only" or method == "textDocument/hover"
  end
  function client:cancel_request() end
  vim.lsp.get_clients = function(opts)
    return client:supports_method(opts.method) and { client } or {}
  end
  local markdown = {
    contents = { kind = "markdown", value = "### macro `VALUE`\n\n```c\n#define VALUE 42\n```\n\nValue = 42" },
    range = range,
  }
  function client:request(method, params, callback)
    calls[#calls + 1] = method
    local result, err = {}, nil
    if method == "textDocument/prepareCallHierarchy" and case == "close_replacement" and params.position.line == 1 then
      result = { { name = "target", kind = 12, uri = uri, range = range, selectionRange = range } }
    elseif method == "textDocument/prepareCallHierarchy" and case == "stale_alias" then
      result = { { name = "target", kind = 12, uri = uri, range = range, selectionRange = range } }
    elseif method == "textDocument/hover" then
      result = vim.deepcopy(markdown)
      if case == "close_replacement" and params.position.line == 1 then
        result = { contents = "function target" }
      end
      if case == "empty" then
        result = { contents = "" }
      end
    elseif method == "textDocument/definition" then
      if case == "definition_error" then
        err = { message = "No definition" }
      elseif case == "multiple" then
        result = {
          { targetUri = uri, targetRange = range, targetSelectionRange = range },
          { uri = uri, range = { start = { line = 2, character = 4 }, ["end"] = { line = 2, character = 9 } } },
        }
      else
        result = { uri = uri, range = range }
      end
    end
    local function reply()
      callback(err, result)
    end
    if
      (
        method == "textDocument/definition"
        and (case == "stale_definition" or case == "cancel" or case == "cursor" or case == "close_replacement")
      ) or (method == "textDocument/hover" and case == "stale_alias")
    then
      held = reply
    else
      vim.defer_fn(reply, 1)
    end
    return true, #calls
  end
  local viewer = require("callgraph-view")
  local old_tree
  if case == "close_replacement" then
    vim.api.nvim_win_set_cursor(editor, { 2, 6 })
    viewer.run()
    assert(vim.wait(1000, function()
      return viewer.last_model.root and viewer.last_model.pending == 0
    end, 5))
    old_tree = vim.api.nvim_get_current_win()
    vim.api.nvim_set_current_win(editor)
    vim.api.nvim_win_set_cursor(editor, { 1, 8 })
  end
  viewer.run()
  local model = viewer.last_model
  if
    case == "stale_definition"
    or case == "stale_alias"
    or case == "cancel"
    or case == "cursor"
    or case == "close_replacement"
  then
    assert(
      vim.wait(1000, function()
        return held ~= nil
      end, 5),
      "Missing held request"
    )
    if case == "close_replacement" then
      vim.api.nvim_win_close(old_tree, true)
    elseif case == "cancel" then
      viewer.cancel()
    elseif case == "cursor" then
      vim.api.nvim_win_set_cursor(editor, { 2, 4 })
    else
      vim.api.nvim_buf_set_lines(source, 0, 1, false, { "#define VALUE 99" })
    end
    held()
    vim.wait(30, function()
      return false
    end, 5)
    assert(#vim.api.nvim_list_wins() == 1, "An obsolete symbol response opened a pane")
    assert(model.closed or model.stale or case == "cancel", "Obsolete symbol response remained usable")
  elseif case == "empty" then
    assert(vim.wait(1000, function()
      return model.closed
    end, 5))
    assert(#vim.api.nvim_list_wins() == 1 and #notices > 0, "Empty hover opened a blank pane")
  else
    assert(
      vim.wait(1000, function()
        return model.info and model.pending == 0
      end, 5),
      "Missing symbol details"
    )
    assert(model.info.name == "VALUE" and model.info.kind == "macro")
    local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
    assert(text:find("#define VALUE 42", 1, true))
    if case == "hover_only" then
      assert(#calls == 1 and calls[1] == "textDocument/hover", "Hover-only server received hierarchy requests")
    elseif case == "definition_error" then
      assert(model.info.location_kind == "source", "Missing definition discarded valid hover information")
    elseif case == "multiple" then
      local selected
      vim.ui.select = function(items, _, callback)
        assert(#items == 2)
        selected = callback
      end
      vim.fn.maparg("gd", "n", false, true).callback()
      assert(selected, "Multiple definitions were not offered")
      selected(model.info.locations[2])
      assert(vim.api.nvim_get_current_win() == editor and vim.api.nvim_win_get_cursor(editor)[1] == 3)
    end
  end
  if case == "formats" then
    local parse = require("callgraph-info").parse
    assert(
      parse({ contents = { kind = "plaintext", value = "#define VALUE `literal`\n\000\027[31m" } }).lines[1]
        == "#define VALUE `literal`"
    )
    assert(
      parse({ contents = { { language = "c", value = "#define VALUE 42" }, "More details" } }).lines[1]
        == "#define VALUE 42"
    )
    assert(parse({ contents = "plain text" }).lines[1] == "plain text")
    assert(not parse({ contents = "" }))
    local long = parse({ contents = string.rep("value\n", 1000) })
    assert(#long.lines <= 201 and long.lines[#long.lines] == "[Symbol details truncated]")
  end
  print("PASS: symbol information " .. case)
end, debug.traceback)
if ok then
  vim.cmd("qall!")
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd("cquit 1")
end
