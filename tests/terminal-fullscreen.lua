-- SPDX-License-Identifier: Apache-2.0
vim.opt.rtp:prepend(vim.env.SNACKS_TEST_DIR)
local spec = dofile(vim.env.FULLSCREEN_TEST_ROOT .. '/config/nvim/lua/plugins/terminal.lua')[1]
require('snacks').setup(vim.tbl_deep_extend('force', { terminal = { enabled = true } }, spec.opts))
dofile(vim.env.FULLSCREEN_TEST_ROOT .. '/config/nvim/lua/config/keymaps.lua')
vim.o.columns, vim.o.lines = 120, 40
assert(vim.tbl_isempty(vim.fn.maparg('<F6>', 'n', false, true)), 'F6 leaked outside terminal buffers')
local launcher = vim.fn.expand('~/.local/bin/lazyvim-tmux')
local cmd = { launcher }
local toggle = vim.fn.maparg('<C-/>', 'n', false, true)
toggle.callback()
local terminal = Snacks.terminal.get(cmd, { cwd = vim.fn.getcwd() })
local buf, channel = terminal.buf, vim.bo[terminal.buf].channel
assert(vim.wait(2000, function()
  local text = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n')
  return text:find('Tmux sessions', 1, true) ~= nil and text:find('│ fullscreen ', 1, true) ~= nil
end), 'A fresh Snacks terminal did not display existing tmux sessions')
local original = vim.api.nvim_win_get_config(terminal.win)
local original_window = terminal.win
local mapping = vim.fn.maparg('<F6>', 't', false, true)
assert(mapping.buffer == 1 and mapping.desc == 'Toggle terminal fullscreen')
assert(vim.fn.maparg('<F6>', 'n', false, true).buffer == 1)
local function assert_job()
  assert(terminal.buf == buf and vim.bo[buf].channel == channel, 'Fullscreen replaced the terminal job')
  assert(vim.fn.jobwait({ channel }, 0)[1] == -1, 'Terminal process stopped')
end
local function assert_full(win)
  local config = vim.api.nvim_win_get_config(win.win)
  assert(config.relative == 'editor')
  assert(config.width == vim.o.columns and config.height == vim.o.lines, vim.inspect(config))
  assert(config.row == 0 and config.col == 0)
end
mapping.callback()
assert_full(terminal)
assert(terminal.win == original_window, 'Floating toggle replaced the window')
assert_job()
vim.o.columns, vim.o.lines = 140, 44
vim.api.nvim_exec_autocmds('VimResized', {})
assert_full(terminal)
vim.api.nvim_chan_send(channel, 'tmux attach -t fullscreen\n')
assert(vim.wait(3000, function()
  local result = vim.fn.system({ 'tmux', '-L', 'lazyvim', 'list-clients', '-F', '#{session_name}' })
  return vim.v.shell_error == 0 and vim.trim(result) == 'fullscreen'
end), 'Could not attach test session')
local function tmux(...)
  local command = { 'tmux', '-L', 'lazyvim' }
  vim.list_extend(command, { ... })
  local result = vim.fn.system(command)
  assert(vim.v.shell_error == 0, result)
  return vim.trim(result)
end
local function window()
  return tmux('display-message', '-p', '-t', 'fullscreen', '#{window_index}')
end
tmux('new-window', '-t', 'fullscreen:2', '-n', 'second')
tmux('new-session', '-d', '-s', 'unrelated')
tmux('new-window', '-d', '-t', 'unrelated:2')
tmux('select-window', '-t', 'unrelated:2')
assert(window() == '2')
toggle.callback()
assert(not terminal:win_valid())
assert(window() == '2', 'Hiding the terminal changed its tmux window')
toggle.callback()
assert(vim.wait(2000, function() return window() == '1' end),
  'Reopening did not select window 1: ' .. vim.inspect(vim.api.nvim_get_chan_info(channel))
  .. '\nclients: ' .. tmux('list-clients', '-F', '#{client_tty}\t#{session_id}')
  .. '\nerrors: ' .. vim.v.errmsg)
assert(tmux('display-message', '-p', '-t', 'unrelated', '#{window_index}') == '2',
  'Reopening changed an unrelated session')
vim.api.nvim_chan_send(channel, '``')
assert(vim.wait(2000, function() return window() == '2' end),
  'Double backtick did not return to the last window after reopening')
vim.api.nvim_chan_send(channel, '``')
assert(vim.wait(2000, function() return window() == '1' end),
  'Double backtick did not toggle back to window 1')
assert(tmux('display-message', '-p', '-t', 'unrelated', '#{window_index}') == '2',
  'Double backtick changed an unrelated session')
tmux('kill-session', '-t', 'unrelated')
assert_full(terminal)
assert_job()
assert(#Snacks.terminal.list() == 1, 'Hiding created another terminal')
-- A session without window 1 remains on its current window.
tmux('select-window', '-t', 'fullscreen:2')
tmux('set-option', '-t', 'fullscreen', 'renumber-windows', 'off')
tmux('kill-window', '-t', 'fullscreen:1')
toggle.callback()
toggle.callback()
vim.wait(250, function() return false end)
assert(window() == '2', 'Reopening changed a session without window 1')
vim.fn.maparg('<F6>', 't', false, true).callback()
local restored = vim.api.nvim_win_get_config(terminal.win)
for _, field in ipairs({ 'relative', 'row', 'col', 'width', 'height', 'anchor', 'border' }) do
  assert(vim.deep_equal(restored[field], original[field]), field .. ': ' .. vim.inspect(restored))
end
assert_job()
local clients = vim.fn.system({ 'tmux', '-L', 'lazyvim', 'list-clients', '-F', '#{session_name}' })
assert(vim.trim(clients) == 'fullscreen', 'Fullscreen changed the tmux session')

-- A second terminal has its own geometry; splits can also restore their layout.
local other = Snacks.terminal.focus(cmd, {
  cwd = vim.fn.getcwd(), env = { FULLSCREEN_CASE = 'split' },
  win = { position = 'bottom', height = 12 },
})
assert(not other:is_floating())
local second_buf, second_channel = other.buf, vim.bo[other.buf].channel
local split_height = vim.api.nvim_win_get_height(other.win)
local second_mapping = vim.fn.maparg('<F6>', 't', false, true)
second_mapping.callback()
assert_full(other)
assert(vim.api.nvim_win_get_config(terminal.win).width == original.width, 'Second terminal altered the first')
second_mapping.callback()
assert(not other:is_floating() and vim.api.nvim_win_get_height(other.win) == split_height)
assert(other.buf == second_buf and vim.bo[other.buf].channel == second_channel)
assert(vim.fn.jobwait({ second_channel }, 0)[1] == -1)
vim.api.nvim_chan_send(second_channel, 'exit\n')
assert(vim.wait(1500, function() return vim.fn.jobwait({ second_channel }, 0)[1] ~= -1 end))

local tty = vim.api.nvim_get_chan_info(channel).pty
vim.fn.system({ 'tmux', '-L', 'lazyvim', 'detach-client', '-t', tty })
assert(vim.v.shell_error == 0)
toggle.callback()
toggle.callback()
vim.wait(250, function() return false end)
assert(tmux('list-clients') == '', 'Reopening a plain shell attached tmux')
vim.api.nvim_chan_send(channel, 'exit\n')
assert(vim.wait(1500, function() return vim.fn.jobwait({ channel }, 0)[1] ~= -1 end))
print('PASS: fullscreen/restore, resize, Ctrl+/ window 1, missing-window fallback, plain Bash and split layout')
