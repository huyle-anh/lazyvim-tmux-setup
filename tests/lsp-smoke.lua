-- SPDX-License-Identifier: Apache-2.0
local success, message = pcall(function()
  -- Copilot authentication is a separate manual step.
  local servers = LazyVim.opts('nvim-lspconfig').servers
  if servers.copilot then servers.copilot.enabled = false end
  local cases = {
    { 'main.c', 'clangd' }, { 'CMakeLists.txt', 'neocmake' },
    { 'package.json', 'jsonls' }, { 'init.lua', 'lua_ls' },
    { 'README.md', 'marksman' }, { 'config.toml', 'taplo' },
  }
  for _, item in ipairs(cases) do
    vim.cmd.edit(vim.fn.fnameescape(vim.env.LSP_SMOKE_ROOT .. '/' .. item[1]))
    local buf = vim.api.nvim_get_current_buf()
    assert(vim.wait(15000, function()
      for _, client in ipairs(vim.lsp.get_clients({ bufnr = buf, name = item[2] })) do
        if client.initialized then return true end
      end
      return false
    end, 100), 'Language server did not initialize: ' .. item[2])
    print('LSP ' .. item[2] .. ': initialized')
  end
end)
if success then
  vim.cmd('qall!')
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd('cquit 1')
end
