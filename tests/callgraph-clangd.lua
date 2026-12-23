local ok, message = xpcall(function()
  local root = vim.env.CALLGRAPH_FIXTURE
  vim.opt.rtp:prepend(vim.env.CALLGRAPH_TEST_ROOT .. "/config/nvim")
  local path = root .. "/main.c"
  vim.fn.writefile({
    "static int leaf(void) { return 1; }",
    "static int middle(void) { return leaf(); }",
    "int main(void) { return middle(); }",
  }, path)
  vim.fn.writefile(
    { vim.json.encode({ { directory = root, file = path, arguments = { "cc", "-c", path } } }) },
    root .. "/compile_commands.json"
  )
  vim.cmd.edit(vim.fn.fnameescape(path))
  local source = vim.api.nvim_get_current_buf()
  local win = vim.api.nvim_get_current_win()
  local id = vim.lsp.start({
    name = "clangd",
    root_dir = root,
    cmd = { vim.env.CALLGRAPH_CLANGD, "--background-index", "--clang-tidy=false", "--log=error" },
  })
  assert(vim.wait(10000, function()
    return vim.lsp.get_client_by_id(id).initialized
  end, 10))
  local client = vim.lsp.get_client_by_id(id)
  local symbols = client:request_sync(
    "textDocument/documentSymbol",
    { textDocument = { uri = vim.uri_from_fname(path) } },
    10000,
    source
  )
  assert(symbols and not symbols.err, "clangd did not parse the C fixture")
  local viewer = require("callgraph-view")
  vim.api.nvim_win_set_cursor(0, { 1, 12 })
  viewer.run()
  assert(
    vim.wait(10000, function()
      return vim.bo.filetype == "callgraph"
    end, 10),
    "Incoming graph missing"
  )
  assert(vim.wait(10000, function()
    return viewer.last_model.pending == 0
  end, 10))
  assert(viewer.last_model.node_count == 2 and viewer.last_model.root.item.name == "leaf")
  local function expand(name)
    for row, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
      if line:find(name, 1, true) then
        vim.api.nvim_win_set_cursor(0, { row, 0 })
        vim.fn.maparg("l", "n", false, true).callback()
        return
      end
    end
    error("Missing function: " .. name)
  end
  expand("middle")
  assert(vim.wait(10000, function()
    return viewer.last_model.node_count == 3
  end, 10))
  local tree_win = vim.api.nvim_get_current_win()
  local initial_windows = #vim.api.nvim_list_wins()
  for row, line in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
    if line:find("main [+]", 1, true) then
      vim.api.nvim_win_set_cursor(0, { row, 0 })
    end
  end
  vim.fn.maparg("<CR>", "n", false, true).callback()
  assert(vim.wait(10000, function()
    return vim.api.nvim_get_current_win() == win
  end, 10))
  assert(vim.api.nvim_win_get_cursor(0)[1] == 3)
  vim.cmd("wincmd p")
  assert(vim.api.nvim_get_current_win() == tree_win)
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_win_set_buf(win, source)
  vim.api.nvim_win_set_cursor(0, { 3, 5 })
  viewer.run({ direction = "outgoing" })
  assert(
    vim.wait(10000, function()
      return vim.bo.filetype == "callgraph"
    end, 10),
    "Outgoing graph missing"
  )
  assert(vim.wait(10000, function()
    return viewer.last_model.pending == 0
  end, 10))
  assert(viewer.last_model.node_count == 2 and viewer.last_model.root.item.name == "main")
  assert(
    vim.api.nvim_get_current_win() == tree_win and #vim.api.nvim_list_wins() == initial_windows,
    "A different real clangd root opened another graph pane"
  )
  expand("middle")
  assert(vim.wait(10000, function()
    return viewer.last_model.node_count == 3
  end, 10))
  local stable_buf = vim.api.nvim_get_current_buf()
  vim.fn.maparg("f", "n", false, true).callback()
  vim.api.nvim_set_current_win(win)
  vim.api.nvim_win_set_buf(win, source)
  vim.api.nvim_win_set_cursor(win, { 2, 32 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = source })
  assert(
    vim.wait(10000, function()
      return viewer.last_model.root.item.name == "middle" and viewer.last_model.pending == 0
    end, 10),
    "Real clangd Follow did not identify the enclosing middle function"
  )
  assert(
    vim.api.nvim_get_current_win() == win and vim.api.nvim_win_get_cursor(win)[2] == 32,
    "Real clangd Follow changed editor focus or cursor"
  )
  assert(
    vim.api.nvim_win_get_buf(tree_win) == stable_buf and #vim.api.nvim_list_wins() == initial_windows,
    "Real clangd Follow replaced the tree pane"
  )
  vim.api.nvim_win_set_cursor(win, { 2, 34 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = source })
  assert(
    vim.wait(2500, function()
      return viewer.last_model.root.item.name == "leaf"
    end, 10),
    "Follow missed leaf()"
  )
  vim.api.nvim_win_set_cursor(win, { 2, 37 })
  vim.api.nvim_exec_autocmds("CursorMoved", { buffer = source })
  assert(
    vim.wait(2500, function()
      return viewer.last_model.root.item.name == "middle"
    end, 10),
    "Follow did not return to middle"
  )
  -- Esc moves one column left. Keep that position outside the callee name.
  vim.api.nvim_win_set_cursor(win, { 2, 32 })
  local before_edit = viewer.last_model
  vim.api.nvim_feedkeys(vim.keycode("i<Space><BS><Esc>"), "xt", false)
  assert(
    vim.wait(10000, function()
      return viewer.last_model ~= before_edit
        and viewer.last_model.root.item.name == "middle"
        and viewer.last_model.pending == 0
    end, 10),
    "Follow did not resume after real Insert mode editing"
  )
  client:stop(true)
  print("PASS: real clangd incoming/outgoing graphs")
end, debug.traceback)
if ok then
  vim.cmd("qall!")
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd("cquit 1")
end
