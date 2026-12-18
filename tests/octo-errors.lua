-- SPDX-License-Identifier: Apache-2.0
local ok, message = xpcall(function()
  LazyVim.opts("octo.nvim").gh_env = { OCTO_TEST_LOG = vim.env.OCTO_TEST_LOG }
  require("lazy").load({ plugins = { "octo.nvim" } })
  -- Keep expected error notifications separate from the successful creation UI.
  local notices, picked = {}, false
  vim.notify = function(text)
    notices[#notices + 1] = text
  end
  require("snacks.picker").pick = function()
    picked = true
  end
  vim.cmd("Octo issue create setup-test/unavailable")
  assert(notices[1]:find("Cannot read GitHub repository setup-test/unavailable", 1, true))
  assert(notices[1]:find("Could not resolve to a Repository", 1, true))
  assert(notices[1]:find("gh auth status", 1, true))
  local created, failure = pcall(require("octo.commands").create_issue, "setup-test/repository-null")
  assert(not created and failure:find("Cannot read GitHub repository setup-test/repository-null", 1, true))
  assert(not picked, "Inaccessible repositories must stop before template selection or creation")
  print("PASS: inaccessible repositories report GitHub errors and stop Issue creation")
end, debug.traceback)
if not ok then
  vim.api.nvim_err_writeln(message)
  vim.cmd("cquit 1")
end
vim.cmd("qa!")
