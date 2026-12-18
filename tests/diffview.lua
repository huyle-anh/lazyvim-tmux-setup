-- SPDX-License-Identifier: Apache-2.0
local ok, message = xpcall(function()
  local plugin = assert(require("lazy.core.config").plugins["diffview-plus.nvim"])
  assert(plugin.lazy and not plugin._.loaded and not package.loaded.diffview)
  assert(vim.fn.exists(":DiffviewOpen") == 2)
  assert(vim.fn.maparg(" gv", "n", false, true).desc == "Git Diff View")
  assert(vim.fn.maparg(" gd", "n", false, true).desc == "Git Diff (hunks)")
  assert(not require("lazy.core.config").plugins["nvim-web-devicons"])
  -- This isolated HOME has no parsers or Mason packages. Their installer is
  -- tested separately; opening a source file here must stay local-only.
  LazyVim.opts("nvim-treesitter").ensure_installed = {}
  local plugins = require("lazy.core.config").plugins
  plugins["copilot.lua"].config = function() end
  plugins["nvim-lspconfig"].config = function() end
  plugins["mason.nvim"].config = function(_, opts)
    require("mason").setup(opts)
  end

  local repo = vim.fn.getcwd() .. "/diff repo with spaces"
  vim.fn.mkdir(repo, "p")
  local function git(...)
    local args = { "git", ... }
    local result = vim.system(args, { cwd = repo, text = true }):wait()
    assert(result.code == 0, result.stderr)
  end
  git("init", "-q", "-b", "main")
  git("config", "user.name", "Diffview Fixture")
  git("config", "user.email", "fixture@example.invalid")
  local file = repo .. "/driver notes.txt"
  vim.fn.writefile({ "old value" }, file)
  git("add", ".")
  git("commit", "-q", "-m", "Base commit")
  git("checkout", "-q", "-b", "review")
  vim.fn.writefile({ "new value" }, file)
  git("add", ".")
  git("commit", "-q", "-m", "PR source change")
  vim.fn.writefile({ "working value" }, file)
  vim.cmd("cd " .. vim.fn.fnameescape(repo))
  vim.cmd("edit " .. vim.fn.fnameescape(file))
  local source_buf = vim.api.nvim_get_current_buf()

  local function wait_for(predicate, failure)
    assert(vim.wait(5000, predicate, 10), failure)
  end
  local function check_diff(left, right)
    local view = assert(require("diffview.lib").get_current_view())
    wait_for(function()
      if not view.cur_layout or not view.cur_layout.a or not view.cur_layout.b then
        return false
      end
      local a, b = view.cur_layout.a, view.cur_layout.b
      if not a:is_file_open() or not b:is_file_open() then
        return false
      end
      return vim.api.nvim_buf_get_lines(a.file.bufnr, 0, 1, false)[1] == left
        and vim.api.nvim_buf_get_lines(b.file.bufnr, 0, 1, false)[1] == right
    end, "Expected diff: " .. left .. " -> " .. right)
    assert(vim.wo[view.cur_layout.a.id].diff and vim.wo[view.cur_layout.b.id].diff)
    assert(view.files.working[1].path == "driver notes.txt")
    assert(not vim.tbl_isempty(vim.fn.maparg("]q", "n", false, true)))
    vim.cmd("DiffviewClose")
    assert(require("diffview.lib").get_current_view() == nil)
  end

  vim.cmd("DiffviewOpen")
  check_diff("new value", "working value")
  local icon = require("diffview.hl").get_file_icon("driver.c", "c")
  assert(type(icon) == "string" and #icon > 1)
  vim.cmd("DiffviewOpen main...HEAD")
  check_diff("old value", "new value")
  assert(vim.api.nvim_buf_is_valid(source_buf), "Closing Diffview removed the user's source buffer")

  vim.api.nvim_set_current_buf(source_buf)
  vim.fn.maparg(" gV", "n", false, true).callback()
  local history = assert(require("diffview.lib").get_current_view())
  wait_for(function()
    return history.ready and #history.panel.entries == 2
  end, "File history did not load both commits")
  for _, entry in ipairs(history.panel.entries) do
    assert(#entry.files == 1 and entry.files[1].path == "driver notes.txt")
  end
  vim.cmd("DiffviewClose")
  assert(vim.fn.readfile(file)[1] == "working value", "Diffview changed working-tree content")
  print("PASS: Diffview lazy loading, working-tree/branch diffs and file history")
end, debug.traceback)
if not ok then
  vim.api.nvim_err_writeln(message)
  vim.cmd("cquit 1")
end
vim.cmd("qa!")
