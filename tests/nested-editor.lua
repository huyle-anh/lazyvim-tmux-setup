-- SPDX-License-Identifier: Apache-2.0
vim.opt.rtp:prepend(vim.env.SNACKS_TEST_DIR)
local spec = dofile(vim.env.EDITOR_TEST_ROOT .. '/config/nvim/lua/plugins/terminal.lua')[1]
local opts = vim.tbl_deep_extend('force', { terminal = { enabled = true } }, spec.opts)
require('snacks').setup(opts)
dofile(vim.env.EDITOR_TEST_ROOT .. '/config/nvim/lua/config/keymaps.lua')
local function fail(message)
  vim.api.nvim_err_writeln(message)
  vim.cmd('cquit 1')
end
vim.defer_fn(function()
  local ok, error_message = pcall(function()
    vim.fn.maparg('<C-/>', 'n', false, true).callback()
    local buf, channel = vim.api.nvim_get_current_buf(), vim.bo.channel
    local mapping = vim.fn.maparg('<Esc>', 't', false, true)
    assert(vim.tbl_isempty(mapping), 'The outer terminal still maps Esc')
    vim.api.nvim_chan_send(channel, 'tmux attach -t editor\n')
    assert(vim.wait(3000, function()
      local output = vim.fn.system({ 'tmux', '-L', 'lazyvim', 'list-clients', '-F', '#{session_name}' })
      return vim.v.shell_error == 0 and vim.trim(output) == 'editor'
    end))
    vim.api.nvim_chan_send(channel,
      'git -C ' .. vim.fn.shellescape(vim.env.EDITOR_TEST_REPO) .. ' commit --allow-empty\n')
    assert(vim.wait(3000, function()
      local output = vim.fn.system({ 'tmux', '-L', 'lazyvim', 'capture-pane', '-p' })
      return vim.v.shell_error == 0 and output:find('COMMIT_EDITMSG', 1, true) ~= nil
    end), 'Git editor was not ready')
    vim.fn.writefile({ 'ready' }, vim.env.EDITOR_TEST_READY)
    local deadline = vim.uv.now() + 6000
    local function finish()
      local subject = vim.fn.system({ 'git', '-C', vim.env.EDITOR_TEST_REPO, 'log', '-1', '--format=%s' })
      if vim.v.shell_error == 0 and vim.trim(subject) == 'Independent terminal editor' then
        if vim.api.nvim_get_mode().mode ~= 't' then return fail('Outer terminal left input mode') end
        vim.fn.writefile({ 'PASS: Git used independent Vim; repeated Esc and :wq saved the commit; outer terminal stayed in input mode' }, vim.env.EDITOR_TEST_RESULT)
        local tty = vim.api.nvim_get_chan_info(channel).pty
        vim.fn.system({ 'tmux', '-L', 'lazyvim', 'detach-client', '-t', tty })
        vim.api.nvim_chan_send(channel, 'exit\n')
        vim.wait(1500, function() return vim.fn.jobwait({ channel }, 0)[1] ~= -1 end)
        vim.cmd('qall!')
      elseif vim.uv.now() > deadline then
        fail('Nested editor did not save; outer mode=' .. vim.api.nvim_get_mode().mode)
      else
        vim.defer_fn(finish, 100)
      end
    end
    vim.defer_fn(finish, 100)
  end)
  if not ok then fail(tostring(error_message)) end
end, 200)
