local ok, message = xpcall(function()
  -- User keymaps are installed by LazyVim's VeryLazy event in an interactive UI.
  vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy", modeline = false })
  local config = require("lazy.core.config")
  assert(not config.plugins["call-graph.nvim"], "Removed plugin is still configured")
  assert(not package.loaded["callgraph-view"] and not package.loaded["snacks.image"])
  assert(not package.loaded["callgraph-tree"], "Tree layout loaded at startup")
  assert(not package.loaded["callgraph-follow"], "Follow loaded at startup")
  assert(not package.loaded["callgraph-info"], "Symbol inspection loaded at startup")
  assert(vim.fn.maparg(" cg", "n", false, true).desc == "Call Graph & Symbol Inspector")
  assert(vim.fn.maparg(" cG", "n") == "")
  assert(vim.fn.exists(":CallGraphView") == 2 and vim.fn.exists(":CallGraphExport") == 0)
  assert(vim.fn.exists(":CallGraphI") == 0)
  vim.cmd("CallGraphView")
  assert(package.loaded["callgraph-view"] and not package.loaded["snacks.image"])
  assert(not package.loaded["callgraph-tree"], "Tree layout loaded before opening a graph")
  print("PASS: native call graph loads on demand without image plugins")
end, debug.traceback)
if ok then
  vim.cmd("qall!")
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd("cquit 1")
end
