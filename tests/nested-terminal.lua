-- SPDX-License-Identifier: Apache-2.0
local root = vim.env.NESTED_TERMINAL_TEST_ROOT
local role = vim.env.NESTED_TERMINAL_ROLE
local api = vim.api
vim.g.mapleader = ' '
vim.opt.rtp:prepend(vim.env.SNACKS_TEST_DIR)
vim.opt.rtp:prepend(root .. '/config/nvim')
local spec = dofile(root .. '/config/nvim/lua/plugins/terminal.lua')[1]
-- Include LazyVim's buffer-local keys, which take precedence over global keys.
local defaults = { enabled = true, win = { keys = {
  hide_slash = { '<C-/>', 'hide', mode = 't' },
  hide_underscore = { '<C-_>', 'hide', mode = 't' },
} } }
require('snacks').setup(vim.tbl_deep_extend('force', { terminal = defaults }, spec.opts))
dofile(root .. '/config/nvim/lua/config/keymaps.lua')
local editor = api.nvim_get_current_win()
local cmd = { vim.fn.expand('~/.local/bin/lazyvim-tmux') }

if role == 'inner' then
  package.preload['callgraph-view'] = function()
    local view = dofile(root .. '/config/nvim/lua/callgraph-view.lua')
    view.run = dofile(root .. '/tests/terminal-graph.lua')
    return view
  end
else
  vim.defer_fn(function()
    vim.fn.maparg('<C-/>', 'n', false, true).callback()
    local channel = vim.bo.channel
    api.nvim_chan_send(channel, 'tmux attach -t nested\n')
    assert(vim.wait(3000, function()
      local clients = vim.fn.system({ 'tmux', '-L', 'lazyvim', 'list-clients', '-F', '#{session_name}' })
      return vim.v.shell_error == 0 and vim.trim(clients) == 'nested'
    end), 'Could not attach the outer terminal to tmux')
    local launch = 'env NESTED_TERMINAL_ROLE=inner ' .. vim.fn.shellescape(vim.v.progpath)
      .. ' -u NONE -i NONE -n -c ' .. vim.fn.shellescape('luafile ' .. root .. '/tests/nested-terminal.lua')
    api.nvim_chan_send(channel, launch .. '\n')
  end, 100)
end

local timer = assert(vim.uv.new_timer())
timer:start(0, 30, vim.schedule_wrap(function()
  local terminal = Snacks.terminal.get(cmd, { cwd = vim.fn.getcwd(), create = false })
  local tree = package.loaded['callgraph-tree']
  local graph = tree and tree.get()
  local visible = terminal and terminal:win_valid() or false
  local docked = visible and graph and not terminal:is_floating()
    and api.nvim_win_get_position(terminal.win)[1] > api.nvim_win_get_position(graph.win)[1]
    and api.nvim_win_get_position(terminal.win)[2] == api.nvim_win_get_position(graph.win)[2]
  local state = {
    mode = api.nvim_get_mode().mode, terminal = visible,
    channel = terminal and vim.bo[terminal.buf].channel or 0,
    graph = graph ~= nil, docked = docked or false,
    editor_size = { api.nvim_win_get_width(editor), api.nvim_win_get_height(editor) },
  }
  local path = vim.env.NESTED_TERMINAL_STATE .. '/' .. role .. '.json'
  vim.fn.writefile({ vim.json.encode(state) }, path .. '.tmp')
  assert(vim.uv.fs_rename(path .. '.tmp', path))
end))
api.nvim_create_autocmd('VimLeavePre', {
  callback = function()
    timer:stop()
    timer:close()
  end,
})
