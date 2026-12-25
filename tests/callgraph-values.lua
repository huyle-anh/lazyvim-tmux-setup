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
    "#define CONFIG_ZERO 0",
    "#ifdef CONFIG_DISABLED",
    "#endif",
    "#ifdef CONFIG_UNKNOWN",
    "#endif",
    "#define CONFIG_FLAG 1",
  }
  vim.fn.writefile(lines, path)
  vim.fn.mkdir(root .. "/zephyr", "p")
  vim.fn.writefile({ "CONFIG_ZERO=0", "# CONFIG_DISABLED is not set", "CONFIG_FLAG=y" }, root .. "/zephyr/.config")
  local kconfig, fragment = root .. "/Kconfig.device", root .. "/board.conf"
  vim.fn.mkdir(root .. "/zephyr/kconfig", "p")
  vim.fn.writefile({ kconfig }, root .. "/zephyr/kconfig/sources.txt")
  vim.fn.writefile({
    "config OTHER",
    "  help",
    "    if this were a condition",
    "if DRIVER",
    "config ZERO",
    '  int "Zero setting"',
    "  default 123 if OTHER",
    "  range 0 1024",
    "  depends on READY",
    "  help",
    "    Value for the driver.",
    "endif",
    "config ANOTHER",
    "  default 999",
  }, kconfig)
  vim.fn.writefile({ "# board", "CONFIG_ZERO=0" }, fragment)
  vim.fn.writefile(
    { vim.json.encode({ { "CONFIG_ZERO", "y", "int", "0", "assign", { fragment, 2 } } }) },
    root .. "/zephyr/.config-trace.json"
  )
  vim.fn.writefile(
    { vim.json.encode({ { directory = root, file = path, arguments = { "cc", "-c", path } } }) },
    root .. "/compile_commands.json"
  )
  vim.cmd.edit(path)
  vim.bo.filetype = "c"
  if vim.treesitter.language.add("c") then
    vim.treesitter.start(0, "c")
    vim.treesitter.get_parser(0):parse()
  end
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
    details:find("EXPANSION", 1, true)
      and details:find("VALUE", 1, true)
      and details:find("DEFINITION", 1, true)
      and not details:find("INCOMING", 1, true),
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
    details:find("#define FOO_ALIAS foo", 1, true) and not details:find("INCOMING", 1, true),
    "A macro expanding to a function incorrectly opened the function graph"
  )
  details = open(10, "BIT_MASK", true)
  assert(details:find("#define BIT_MASK", 1, true), "Function-like macro details were omitted")
  details = open(3, "LABEL", true)
  assert(details:find('"panel"', 1, true), "String macro value was omitted")
  details = open(12, "foo", true)
  assert(details:find("#define foo(n) foo(n)", 1, true), "A same-named macro wrapper opened the function graph")
  details = open(8, "foo", false)
  assert(details:find("INCOMING", 1, true) and not vim.wo.wrap, "Returning to a function did not restore the tree")
  assert(not package.loaded["zephyr-kconfig"], "Kconfig loaded for unrelated symbols")
  open(13, "CONFIG_ZERO", true)
  assert(
    vim.wait(3000, function()
      return text():find("Kconfig.device:5", 1, true)
    end, 10),
    text()
  )
  for _, detail in ipairs({
    "board.conf:2",
    "default  123 if OTHER",
    "range  0 1024",
    "depends on  DRIVER",
    "depends on  READY",
    "Value for the driver.",
  }) do
    assert(text():find(detail, 1, true), text())
  end
  assert(not text():find("999") and not text():find("this were"))
  local function jump(token, file, row)
    local target = vim.fn.search(token, "w")
    assert(target > 0)
    vim.fn.maparg("<CR>", "n", false, true).callback()
    assert(
      vim.api.nvim_get_current_win() == editor and vim.api.nvim_buf_get_name(0) == file and vim.fn.line(".") == row
    )
  end
  jump("board.conf:2", fragment, 2)
  open(13, "CONFIG_ZERO", true)
  jump("Kconfig.device:5", kconfig, 5)
  local requests = 0
  assert(open(14, "CONFIG_DISABLED", true):find("Not set", 1, true))
  local request = client.request
  function client:request(method, ...)
    if method == "textDocument/hover" or method == "textDocument/definition" then
      requests = requests + 1
    end
    return request(self, method, ...)
  end
  vim.api.nvim_set_current_win(editor)
  local function follow(row, token, expected, info, detail)
    local cursor = { row, assert(lines[row]:find(token, 1, true)) - 1 }
    vim.api.nvim_win_set_cursor(editor, cursor)
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = source })
    assert(
      vim.wait(3000, function()
        local model = viewer.last_model
        return model.root.item.name == expected
          and not not model.info == info
          and model.pending == 0
          and (not detail or text():find(detail, 1, true))
      end, 10),
      "Follow missed " .. token .. ": " .. text()
    )
    assert(vim.api.nvim_get_current_win() == editor and vim.deep_equal(cursor, vim.api.nvim_win_get_cursor(editor)))
    assert(vim.api.nvim_win_get_buf(tree) == tree_buf and #vim.api.nvim_list_wins() == 2)
  end
  follow(10, "LIMIT", "LIMIT", true, "64")
  follow(13, "CONFIG_ZERO", "CONFIG_ZERO", true, "Kconfig.device:5")
  assert(text():find("VALUE\n0", 1, true))
  follow(14, "CONFIG_DISABLED", "CONFIG_DISABLED", true, "Not set")
  follow(16, "CONFIG_UNKNOWN", "CONFIG_UNKNOWN", true, "Unavailable")
  vim.fn.writefile({ "CONFIG_DISABLED=42" }, root .. "/zephyr/.config")
  follow(14, "CONFIG_DISABLED", "CONFIG_DISABLED", true, "KCONFIG\n42")
  follow(18, "CONFIG_FLAG", "CONFIG_FLAG", true, "VALUE\n1")
  follow(10, "READY", "READY", true, "7")
  local before = requests
  follow(10, "LIMIT", "LIMIT", true, "64")
  assert(requests == before, "Cached macro queried the LSP again")
  follow(2, "LIMIT", "LIMIT", true, "#define LIMIT")
  vim.wait(400, function()
    return false
  end)
  assert(not text():find("EXPANSION", 1, true), "Definition reused the expansion of a usage")
  follow(10, "threshold", "threshold", true, "const unsigned")
  follow(10, "BIT_MASK", "BIT_MASK", true, "#define BIT_MASK")
  follow(10, "FOO_ALIAS", "FOO_ALIAS", true, "#define FOO_ALIAS")
  follow(10, " + ", "caller", false)
  follow(8, "counter", "counter", true, "counter = 3")
  follow(8, " + ", "foo", false)
  vim.api.nvim_buf_set_lines(source, 0, 1, false, { "#define BASE 8" })
  follow(10, "LIMIT", "LIMIT", true, "16 (0x10)")
  vim.api.nvim_set_current_win(tree)
  vim.fn.maparg("<CR>", "n", false, true).callback()
  assert(vim.api.nvim_get_current_win() == editor and vim.fn.line(".") == 2, "Enter missed macro definition")
  client:stop(true)
  print("PASS: real clangd macro, constant and variable values share the call tree pane")
end, debug.traceback)
if ok then
  vim.cmd("qall!")
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd("cquit 1")
end
