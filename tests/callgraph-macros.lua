local ok, message = xpcall(function()
  if vim.env.CALLGRAPH_SNACKS == "1" then
    local plugins = require("lazy.core.config").plugins
    plugins["copilot.lua"].config = function() end
    plugins["nvim-lspconfig"].config = function() end
    plugins["nvim-treesitter"].config = function() end
    plugins["mason.nvim"].config = function(_, opts)
      require("mason").setup(opts)
    end
    LazyVim.opts("nvim-treesitter").ensure_installed = {}
  end
  local root = vim.env.CALLGRAPH_FIXTURE
  vim.opt.rtp:prepend(vim.env.CALLGRAPH_TEST_ROOT .. "/config/nvim")
  local port, app, mem = root .. "/port.c", root .. "/app.c", root .. "/mem.c"
  vim.fn.writefile({ "int target(int n);", "int leaf(int n);" }, root .. "/api.h")
  vim.fn.writefile(
    { '#include "api.h"', "int target(int n) { return leaf(n); }", "int wrapper(int n) { return target(n); }" },
    port
  )
  vim.fn.writefile({
    '#include "api.h"',
    "#define ALLOC target",
    "int render(int n) { /* ộ */ return ALLOC(n) + ALLOC(n); }",
    "static int init(void) { return render(1); }",
    "int (*registration)(void) = init;",
  }, app)
  vim.fn.writefile({ "int leaf(int n) { return n; }" }, mem)
  local entries = {}
  for _, path in ipairs({ port, app, mem }) do
    entries[#entries + 1] = { directory = root, file = path, arguments = { "cc", "-c", path } }
  end
  vim.fn.writefile({ vim.json.encode(entries) }, root .. "/compile_commands.json")
  vim.cmd.edit(port)
  local source, source_win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local id = vim.lsp.start({
    name = "clangd",
    root_dir = root,
    capabilities = { general = { positionEncodings = { "utf-16" } } },
    cmd = { vim.env.CALLGRAPH_CLANGD, "--background-index=false", "--clang-tidy=false", "--log=error" },
  })
  assert(vim.wait(10000, function()
    return vim.lsp.get_client_by_id(id).initialized
  end, 10))
  local client = vim.lsp.get_client_by_id(id)
  for _, path in ipairs({ port, app, mem }) do
    local buf = vim.fn.bufadd(path)
    vim.fn.bufload(buf)
    vim.lsp.buf_attach_client(buf, id)
    local response = client:request_sync(
      "textDocument/documentSymbol",
      { textDocument = { uri = vim.uri_from_fname(path) } },
      10000,
      buf
    )
    assert(response and not response.err, "clangd did not parse " .. path)
  end
  local expected_sites, expected_out = {}, nil
  local viewer = require("callgraph-view")
  if vim.env.CALLGRAPH_SNACKS == "1" then
    for _, key in ipairs(LazyVim.opts("nvim-lspconfig").servers["*"].keys) do
      if key[1] == "gai" or key[1] == "gao" then
        vim.keymap.set("n", key[1], key[2], { buffer = source })
      end
    end
    vim.api.nvim_win_set_cursor(0, { 2, 6 })
    vim.fn.maparg("gai", "n", false, true).callback()
    local picker
    assert(
      vim.wait(5000, function()
        picker = Snacks.picker.get()[1]
        return picker ~= nil
      end, 10),
      "gai did not open incoming calls"
    )
    assert(
      vim.wait(10000, function()
        return not picker:is_active() and picker.list:count() == 3
      end, 10),
      "gai lost same-file or repeated macro call sites"
    )
    for _, result in ipairs(picker:items()) do
      expected_sites[result.file .. ":" .. result.pos[1] .. ":" .. result.pos[2]] = true
    end
    local chosen
    for index, result in ipairs(picker:items()) do
      if result.name == "render" then
        assert(result.file == app and result.pos[1] == 3)
        picker.list:view(index)
        chosen = true
        break
      end
    end
    assert(chosen, "gai omitted macro caller")
    picker:action("confirm")
    assert(vim.wait(5000, function()
      return vim.api.nvim_buf_get_name(0) == app
    end, 10))
    local col = vim.api.nvim_win_get_cursor(0)[2]
    assert(vim.api.nvim_get_current_line():sub(col + 1, col + 5) == "ALLOC", "gai jumped to the wrong UTF-16 column")
    vim.api.nvim_set_current_win(source_win)
    vim.api.nvim_win_set_buf(source_win, source)
    vim.api.nvim_win_set_cursor(0, { 2, 6 })
    vim.fn.maparg("gao", "n", false, true).callback()
    assert(
      vim.wait(10000, function()
        return vim.api.nvim_buf_get_name(0) == mem
      end, 10),
      "gao did not open its single outgoing result"
    )
    assert(
      vim.api.nvim_win_get_cursor(0)[1] == 1 and vim.api.nvim_win_get_cursor(0)[2] == 4,
      "gao opened a prototype or call site instead of the callee definition"
    )
    vim.api.nvim_set_current_win(source_win)
    vim.api.nvim_win_set_buf(source_win, source)
    expected_out = { mem, 1, 4 }
    print("PASS: LazyVim gai/gao navigate to real macro call sites and callee definitions")
  end
  vim.api.nvim_win_set_cursor(0, { 2, 6 })
  viewer.run()
  local function ready()
    return vim.bo.filetype == "callgraph" and viewer.last_model.root and viewer.last_model.pending == 0
  end
  assert(vim.wait(10000, ready, 10))
  local model = viewer.last_model
  assert(model.root.item.name == "target" and model.node_count == 4, "Cross-file call hierarchy was incomplete")
  local tree_win = vim.api.nvim_get_current_win()
  local function select(name)
    for row, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
      if line:find(name, 1, true) then
        vim.api.nvim_win_set_cursor(0, { row, 0 })
        return
      end
    end
    error("Missing graph symbol " .. name)
  end
  local function press(key)
    vim.fn.maparg(key, "n", false, true).callback()
  end
  local tree_buf = vim.api.nvim_get_current_buf()
  local function position()
    local pos = vim.api.nvim_win_get_cursor(source_win)
    return { vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(source_win)), pos[1], pos[2] }
  end
  local seen, count = {}, 0
  for row, line in ipairs(vim.api.nvim_buf_get_lines(tree_buf, 0, -1, false)) do
    local outgoing = line:find("leaf", 1, true)
    if outgoing or line:find("render", 1, true) or line:find("wrapper", 1, true) then
      vim.api.nvim_win_set_cursor(tree_win, { row, 0 })
      vim.api.nvim_exec_autocmds("CursorMoved", { buffer = tree_buf })
      vim.wait(150, function()
        return false
      end, 10)
      local preview = position()
      press("<CR>")
      assert(
        vim.api.nvim_get_current_win() == source_win and vim.deep_equal(preview, position()),
        "Enter diverged from preview"
      )
      if outgoing then
        assert(vim.deep_equal(preview, expected_out or { mem, 1, 4 }), "Outgoing target differs from gao")
      else
        local key = table.concat(preview, ":")
        assert(not seen[key] and (not expected_out or expected_sites[key]), "Incoming target differs from gai: " .. key)
        seen[key], count = true, count + 1
      end
      vim.api.nvim_set_current_win(tree_win)
    end
  end
  assert(
    count == 3 and model.node_count == 4,
    "Repeated incoming sites must have distinct rows without expanding branches"
  )
  for key in pairs(expected_sites) do
    assert(seen[key], "Missing gai target " .. key)
  end
  select("render")
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = vim.api.nvim_get_current_buf() })
  assert(
    vim.wait(5000, function()
      return vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(source_win)) == app
        and vim.api.nvim_win_get_cursor(source_win)[1] == 3
    end, 10),
    "Incoming macro caller did not appear in the code pane"
  )
  assert(vim.api.nvim_get_current_win() == tree_win, "Real clangd preview moved focus out of the tree")
  local preview_col = vim.api.nvim_win_get_cursor(source_win)[2]
  assert(
    vim.api
      .nvim_buf_get_lines(vim.api.nvim_win_get_buf(source_win), 2, 3, false)[1]
      :sub(preview_col + 1, preview_col + 5) == "ALLOC",
    "Incoming preview used the wrong UTF-16 call-site column"
  )
  local count = 0
  vim.ui.select = function(sites, _, callback)
    count = #sites
    callback(sites[2])
  end
  press("gs")
  assert(count == 2 and vim.api.nvim_buf_get_name(0) == app, "Macro call sites lost their caller")
  local cursor = vim.api.nvim_win_get_cursor(0)
  assert(
    cursor[1] == 3 and vim.api.nvim_get_current_line():sub(cursor[2] + 1, cursor[2] + 5) == "ALLOC",
    "Call site did not select the actual macro invocation"
  )
  vim.cmd("wincmd p")
  select("render")
  press("gd")
  assert(vim.api.nvim_buf_get_name(0) == app and vim.api.nvim_win_get_cursor(0)[1] == 3)
  vim.cmd("wincmd p")
  select("leaf")
  press("gd")
  assert(
    vim.api.nvim_buf_get_name(0) == mem and vim.api.nvim_win_get_cursor(0)[1] == 1,
    "Cross-file source jumped to a header prototype"
  )
  vim.cmd("wincmd p")
  select("render")
  press("l")
  assert(vim.wait(10000, function()
    return model.pending == 0
  end, 10))
  select("init")
  press("l")
  assert(vim.wait(10000, function()
    return model.pending == 0
  end, 10))
  local text = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  assert(text:find("registration [variable]", 1, true), "Callback registration was mislabeled as a function")
  vim.api.nvim_buf_set_lines(source, 0, 0, false, { "/* moved target */" })
  select("Current:")
  press("gd")
  assert(vim.api.nvim_get_current_win() == tree_win, "Source edit allowed stale navigation")
  press("r")
  assert(vim.wait(10000, ready, 10))
  assert(model.root.item.selectionRange.start.line == 2, "Real clangd refresh lost the original symbol")
  select("Current:")
  press("gd")
  assert(vim.api.nvim_get_current_win() == source_win and vim.api.nvim_win_get_cursor(0)[1] == 3)
  if vim.env.CALLGRAPH_SNACKS == "1" then
    vim.api.nvim_set_current_win(tree_win)
    press("f")
    vim.api.nvim_set_current_win(source_win)
    vim.api.nvim_win_set_buf(source_win, vim.fn.bufnr(app))
    vim.api.nvim_win_set_cursor(source_win, { 3, 35 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = vim.fn.bufnr(app) })
    assert(
      vim.wait(10000, function()
        return viewer.last_model.root.item.name == "render"
      end, 10),
      "Configured Follow did not select the macro caller"
    )
    vim.api.nvim_win_set_cursor(source_win, { 4, 30 })
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = vim.fn.bufnr(app) })
    vim.api.nvim_feedkeys(vim.keycode([[:<C-r>=luaeval("vim.wait(800)")<CR><Esc>]]), "xt", false)
    assert(
      vim.wait(10000, function()
        return viewer.last_model.root.item.name == "init"
      end, 10),
      "Configured Follow did not resume after command-line mode"
    )
    assert(vim.api.nvim_get_current_win() == source_win, "Configured Follow changed source focus")
    vim.api.nvim_set_current_win(tree_win)
    press("f")
    print("PASS: configured Follow resumes after command-line mode with real clangd")
  end
  client:stop(true)
  print("PASS: real clangd macro sites, callback kinds and refresh")
end, debug.traceback)
if ok then
  vim.cmd("qall!")
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd("cquit 1")
end
