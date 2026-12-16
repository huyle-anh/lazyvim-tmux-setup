-- SPDX-License-Identifier: Apache-2.0
-- Run only with an isolated HOME and TMUX_TMPDIR; requires completed plugin setup.
vim.defer_fn(function()
  local ok, message = pcall(function()
    local map = vim.fn.maparg('<C-/>', 'n', false, true)
    assert(map.desc == 'Terminal (tmux: backtick)', vim.inspect(map))
    assert(vim.fn.exists('#WindowsCodeInputTitle') == 0, 'Reverted IME feature was included')
    map.callback()
    local buf, channel = vim.api.nvim_get_current_buf(), vim.bo.channel
    assert(vim.bo.buftype == 'terminal')
    vim.api.nvim_chan_send(channel, "printf 'NEW_SHELL:%s\\n' \"${TMUX:-none}\"\n")
    assert(vim.wait(3000, function()
      return table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), '\n'):find('NEW_SHELL:none', 1, true) ~= nil
    end), 'Fresh terminal auto-attached a session')
    vim.api.nvim_chan_send(channel, 'tmux attach -t smoke\n')
    assert(vim.wait(3000, function()
      local result = vim.fn.system({ 'tmux', '-L', 'lazyvim', 'list-clients', '-F', '#{session_name}' })
      return vim.v.shell_error == 0 and vim.trim(result) == 'smoke'
    end), 'Manual attach failed')
    map.callback()
    map.callback()
    assert(vim.api.nvim_get_current_buf() == buf and vim.bo.channel == channel, 'Toggle replaced terminal')
    local tty = vim.api.nvim_get_chan_info(channel).pty
    vim.fn.system({ 'tmux', '-L', 'lazyvim', 'detach-client', '-t', tty })
    assert(vim.v.shell_error == 0)
    vim.api.nvim_chan_send(channel, 'exit\n')
    assert(vim.wait(1500, function() return vim.fn.jobwait({ channel }, 0)[1] ~= -1 end))
    local result = 'PASS: full LazyVim startup, Ctrl+/, explicit attach, retained terminal on toggle, detach to Bash; no IME feature'
    if vim.env.LV_SMOKE_RESULT then vim.fn.writefile({ result }, vim.env.LV_SMOKE_RESULT) end
    print(result)
  end)
  if not ok then
    vim.api.nvim_err_writeln(tostring(message))
    vim.cmd('cquit 1')
  end
  vim.cmd('qall!')
end, 500)
