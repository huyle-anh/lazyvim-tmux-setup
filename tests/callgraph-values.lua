local ok, message = xpcall(function()
  local root = vim.env.CALLGRAPH_FIXTURE
  vim.opt.rtp:prepend(vim.env.CALLGRAPH_TEST_ROOT .. "/config/nvim")
  local path = root .. "/values.c"
  local lines = {
    "#define BASE 16",
    "#define LIMIT (BASE * 2U)",
    '#define LABEL "panel"',
    "#define BIT_MASK(x) (1U << (x))",
    "enum mode { READY = 7 };",
    "static const unsigned threshold = LIMIT;",
    "static int counter = 3;",
    "int foo(int n) { return n + counter; }",
    "#define FOO_ALIAS foo",
    "int caller(void) { return FOO_ALIAS(threshold) + BIT_MASK(2) + LIMIT + READY; }",
    "#define foo(n) foo(n)",
    "int wrapped(void) { return foo(5); }",
  }
  vim.fn.writefile(lines, path)
  vim.fn.writefile(
    { vim.json.encode({ { directory = root, file = path, arguments = { "cc", "-c", path } } }) },
    root .. "/compile_commands.json"
  )
  vim.cmd.edit(path)
  local source, editor = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local id = vim.lsp.start({
    name = "clangd",
    root_dir = root,
    cmd = { vim.env.CALLGRAPH_CLANGD, "--background-index=false", "--log=error" },
  })
  assert(vim.wait(10000, function()
    return vim.lsp.get_client_by_id(id).initialized
  end, 10))
  local client = vim.lsp.get_client_by_id(id)
  assert(
    client:request_sync(
      "textDocument/documentSymbol",
      { textDocument = { uri = vim.uri_from_fname(path) } },
      10000,
      source
    )
  )
  local viewer = require("callgraph-view")
  local tree, tree_buf
  local function text()
    return table.concat(vim.api.nvim_buf_get_lines(tree_buf, 0, -1, false), "\n")
  end
  local function open(row, name, info)
    vim.api.nvim_set_current_win(editor)
    vim.api.nvim_win_set_buf(editor, source)
    vim.api.nvim_win_set_cursor(editor, { row, assert(lines[row]:find(name, 1, true)) - 1 })
    viewer.run()
    assert(
      vim.wait(10000, function()
        local model = viewer.last_model
        return model.root and model.pending == 0 and vim.bo.filetype == "callgraph"
      end, 10),
      "No pane for " .. name
    )
    if tree then
      assert(
        vim.api.nvim_get_current_win() == tree and vim.api.nvim_get_current_buf() == tree_buf,
        "Symbol inspection created a second pane"
      )
    else
      tree, tree_buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    end
    assert(not not viewer.last_model.info == info, "Wrong view type for " .. name)
    assert(#vim.api.nvim_list_wins() == 2)
    return text()
  end
  local details = open(10, "LIMIT", true)
  assert(
    details:find("#define LIMIT (BASE * 2U)", 1, true) and details:find("32", 1, true),
    "Macro value/definition was omitted"
  )
  assert(
    details:find("Expands to", 1, true) and not details:find("CALLED BY", 1, true),
    "Macro was rendered as call hierarchy"
  )
  assert(vim.wo.wrap, "Long symbol values were not readable in the pane")
  vim.api.nvim_win_set_cursor(tree, { 5, 0 })
  vim.fn.maparg("gd", "n", false, true).callback()
  assert(
    vim.api.nvim_get_current_win() == editor and vim.api.nvim_win_get_cursor(editor)[1] == 2,
    "Macro gd did not open its definition"
  )
  vim.cmd("wincmd p")
  vim.api.nvim_buf_set_lines(source, 0, 1, false, { "#define BASE 32" })
  vim.fn.maparg("r", "n", false, true).callback()
  assert(
    vim.wait(10000, function()
      return viewer.last_model.pending == 0 and text():find("64", 1, true)
    end, 10),
    "Refreshing a macro reused its previous value"
  )
  details = open(6, "threshold", true)
  assert(details:find("const unsigned int", 1, true) and details:find("64", 1, true), "Constant type/value was omitted")
  details = open(7, "counter", true)
  assert(
    details:find("counter = 3", 1, true) and details:find("not live runtime", 1, true),
    "Mutable initializer was presented without its static-value limitation"
  )
  details = open(5, "READY", true)
  assert(details:find("7", 1, true) and details:find("READY", 1, true), "Enumerator value was omitted")
  details = open(10, "FOO_ALIAS", true)
  assert(
    details:find("#define FOO_ALIAS foo", 1, true) and not details:find("CALLED BY", 1, true),
    "A macro expanding to a function incorrectly opened the function graph"
  )
  details = open(10, "BIT_MASK", true)
  assert(details:find("#define BIT_MASK", 1, true), "Function-like macro details were omitted")
  details = open(3, "LABEL", true)
  assert(details:find('"panel"', 1, true), "String macro value was omitted")
  details = open(12, "foo", true)
  assert(details:find("#define foo(n) foo(n)", 1, true), "A same-named macro wrapper opened the function graph")
  details = open(8, "foo", false)
  assert(details:find("CALLED BY", 1, true) and not vim.wo.wrap, "Returning to a function did not restore the tree")
  client:stop(true)
  print("PASS: real clangd macro, constant and variable values share the call tree pane")
end, debug.traceback)
if ok then
  vim.cmd("qall!")
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd("cquit 1")
end
