-- SPDX-License-Identifier: Apache-2.0
-- Keep headless setup alive until background tool/parser installation completes.
local success, message = pcall(function()
  local registry = require("mason-registry")
  local ready = false
  registry.refresh(function() ready = true end)
  assert(vim.wait(120000, function() return ready end, 100), "Mason registry refresh timed out")

  local wanted = LazyVim.opts("mason.nvim").ensure_installed or {}
  for _, name in ipairs(wanted) do
    local package = registry.get_package(name)
    if not package:is_installed() and not package:is_installing() then
      package:install()
    end
  end
  local packages = registry.get_all_packages()
  local settled
  assert(vim.wait(240000, function()
    for _, package in ipairs(packages) do
      if package:is_installing() then
        settled = nil
        return false
      end
    end
    settled = settled or vim.uv.now()
    return vim.uv.now() - settled >= 1000
  end, 100), "Mason package installation timed out")
  for _, name in ipairs(wanted) do
    assert(registry.get_package(name):is_installed(), "Mason package failed: " .. name)
  end

  local parsers = LazyVim.opts("nvim-treesitter").ensure_installed or {}
  if #parsers > 0 then
    assert(require("nvim-treesitter").install(parsers):wait(240000), "Tree-sitter parser installation failed")
  end
end)
if not success then
  vim.api.nvim_err_writeln("Setup dependency installation failed: " .. tostring(message))
  vim.cmd("cquit 1")
end
