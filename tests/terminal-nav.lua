-- SPDX-License-Identifier: Apache-2.0
vim.opt.rtp:prepend(vim.env.SNACKS_TEST_DIR)
local spec = dofile(vim.env.FULLSCREEN_TEST_ROOT .. '/config/nvim/lua/plugins/terminal.lua')[1]
local lazyvim = dofile(vim.env.LAZYVIM_TEST_DIR .. '/lua/lazyvim/plugins/util.lua')[1]
require('snacks').setup(vim.tbl_deep_extend('force', { terminal = { enabled = true } }, lazyvim.opts, spec.opts))
vim.o.columns, vim.o.lines = 120, 40

local above = vim.api.nvim_get_current_win()
local terminal = Snacks.terminal.open({ 'cat' }, { win = { position = 'bottom' } })
assert(not terminal:is_floating(), 'Expected a split terminal')
local function press(key)
  vim.api.nvim_set_current_win(terminal.win)
  local mapping = vim.fn.maparg(key, 't', false, true)
  assert(mapping.buffer == 1 and mapping.expr == 1 and mapping.callback, key .. ' is not a terminal mapping')
  return mapping.callback()
end

local keys = press('<C-l>')
assert(keys and vim.keycode(keys) == vim.keycode('<C-l>'),
  'Ctrl+l must reach the program when no window is to the right: ' .. vim.inspect(keys))
vim.wait(100)
assert(vim.api.nvim_get_current_win() == terminal.win, 'Ctrl+l left the terminal')

assert(not press('<C-k>'), 'Ctrl+k must not reach the program when a window is above')
assert(vim.wait(1000, function()
  return vim.api.nvim_get_current_win() == above
end), 'Ctrl+k no longer moves to the window above the terminal')
print('PASS: terminal navigation')
vim.cmd('qa!')
