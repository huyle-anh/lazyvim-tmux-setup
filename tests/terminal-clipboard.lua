-- SPDX-License-Identifier: Apache-2.0
vim.o.mouse = 'a'
dofile(vim.env.CLIPBOARD_TEST_ROOT .. '/config/nvim/lua/config/autocmds.lua')
local command = { 'bash', '--noprofile', '--norc', '-c', "printf 'SELECT_COPY_NVIM\\n'; cat" }
local inner = vim.env.CLIPBOARD_TEST_INNER == '1'
if inner then
  command = { 'tmux', '-L', 'lazyvim', '-f', vim.fn.expand('~/.config/tmux/lazyvim.conf'),
    'new-session', '-s', 'copy', unpack(command) }
end
local channel = vim.fn.jobstart(command, { term = true })
if inner then vim.cmd('startinsert') end
local function step(callback)
  vim.defer_fn(function()
    local ok, error_message = pcall(callback)
    if not ok then
      vim.fn.writefile({ tostring(error_message) }, vim.env.COPY_TEST_RESULT)
      vim.cmd('cquit 1')
    end
  end, 150)
end
step(function()
  assert(channel > 0)
  assert(vim.wait(2000, function()
    return vim.api.nvim_buf_get_lines(0, 0, 1, false)[1] == 'SELECT_COPY_NVIM'
  end), vim.inspect(vim.api.nvim_buf_get_lines(0, 0, -1, false)))
  vim.api.nvim_input_mouse('left', 'press', '', 0, 0, 0)
  step(function()
    vim.api.nvim_input_mouse('left', 'drag', '', 0, 0, inner and 16 or 15)
    step(function()
      if not inner then
        assert(vim.api.nvim_get_mode().mode:match('[vV]'), 'Mouse drag did not select text')
      end
      vim.api.nvim_input_mouse('left', 'release', '', 0, 0, inner and 16 or 15)
      step(function()
        assert(vim.wait(2000, function()
          return vim.fn.filereadable(vim.env.COPY_TEST_OUTPUT) == 1
        end), 'Mouse release did not invoke clipboard helper')
        local copied = table.concat(vim.fn.readfile(vim.env.COPY_TEST_OUTPUT, 'b'), '\n')
        assert(copied == 'SELECT_COPY_NVIM' or (inner and copied == 'SELECT_COPY_NVIM\n'), vim.inspect(copied))
        assert(vim.api.nvim_get_mode().mode == 't', 'Terminal did not resume input')
        vim.fn.jobstop(channel)
        vim.fn.writefile({ 'PASS: Neovim mouse drag/release copies and resumes input' }, vim.env.COPY_TEST_RESULT)
        vim.cmd('qall!')
      end)
    end)
  end)
end)
