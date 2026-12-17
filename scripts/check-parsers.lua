-- SPDX-License-Identifier: Apache-2.0
-- Validate installed parsers without loading plugins or installing anything.
local success, message = pcall(function()
  local report = vim.json.decode(table.concat(vim.fn.readfile(vim.env.LAZYVIM_SETUP_REPORT), "\n"))
  for _, parser in ipairs(report.parsers) do
    assert(vim.fn.filereadable(parser.path) == 1, "Parser missing: " .. parser.name)
    vim.treesitter.language.add(parser.name, { path = parser.path })
    print("Parser " .. parser.name .. ": OK")
  end
end)
if not success then
  vim.api.nvim_err_writeln("Parser verification failed: " .. tostring(message))
  vim.cmd("cquit 1")
end
