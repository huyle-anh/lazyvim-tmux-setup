-- SPDX-License-Identifier: Apache-2.0
-- Exercise the real call graph pane without starting a language server.
return function()
  local tree = require('callgraph-tree')
  tree.open({
    win = vim.api.nvim_get_current_win(),
    buf = vim.api.nvim_get_current_buf(),
    generation = 1,
    root = { item = {
      name = 'main',
      uri = vim.uri_from_fname('/tmp/main.c'),
      selectionRange = { start = { line = 0, character = 0 } },
    } },
    sections = {},
    valid = function() return false end,
    close = function() end,
    changed = function(self) self.on_change() end,
  })
  return tree.get()
end
