-- SPDX-License-Identifier: Apache-2.0
local ok, message = xpcall(function()
  -- Initialize which-key in headless Neovim. Avoid tool downloads in the fixture.
  LazyVim.opts("nvim-treesitter").ensure_installed = {}
  local config = require("lazy.core.config")
  config.plugins["copilot.lua"].config = function() end
  config.plugins["nvim-lspconfig"].config = function() end
  config.plugins["mason.nvim"].config = function(_, opts)
    require("mason").setup(opts)
  end
  vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy", modeline = false })
  vim.api.nvim_exec_autocmds("VimEnter", { modeline = false })
  assert(vim.wait(1500, function()
    return require("which-key.config").loaded
  end, 10))
  local function key(lhs, mode)
    return vim.fn.maparg(lhs, mode or "n", false, true)
  end
  local function group(lhs, mode)
    local tree = require("which-key.buf").get({ mode = mode or "n", update = true }).tree
    local node = tree:find(lhs)
    return node and node.desc
  end
  local function same_action(lhs, original, mode)
    local a, b = key(lhs, mode), key(original, mode)
    assert(a.buffer == 1 and b.buffer == 1 and a.callback and a.callback == b.callback, lhs .. " alias mismatch")
  end
  local function outside_review()
    assert(not group(" r") and not group(" r", "x"))
    assert(key(" e").buffer == 0 and key(" gq").buffer == 0)
    assert(not key(" h").buffer and not key(" rs").buffer)
    assert(key(" gS").desc == "Git Stash")
    assert(key(" gv").desc == "Git Diff View" and key(" gm").desc == "Compare GitHub PR or GitLab MR")
  end
  assert(group(" t") == "terminal" and group(" z") == "Zephyr")
  assert(group(" g") == "Git & Diffview" and group(" g", "x") == "Git & Diffview")
  assert(key(" tt").desc and key(" zb").desc and key(" zd").desc and key(" dt").desc)
  assert(not package.loaded["zephyr-devicetree"])
  outside_review()
  local plugin = assert(config.plugins["octo.nvim"])
  assert(plugin.lazy and not plugin._.loaded and not package.loaded.octo, "Octo loaded during startup")
  assert(vim.fn.exists(":Octo") == 2)
  assert(vim.fn.maparg(" gp", "n", false, true).desc == "List PRs (Octo)")
  io.stdout:write("PASS: Octo stays unloaded at startup", "\n")
  LazyVim.opts("octo.nvim").gh_env = { OCTO_TEST_LOG = vim.env.OCTO_TEST_LOG }
  require("lazy").load({ plugins = { "octo.nvim" } })
  outside_review()
  local opts = require("octo.config").values
  assert(opts.picker == "snacks" and not opts.default_to_projects_v2)
  local icon, highlight = opts.file_panel.icons("driver.c")
  assert(type(icon) == "string" and #icon > 0 and type(highlight) == "string")
  assert(not config.plugins["nvim-web-devicons"] and not config.plugins["telescope.nvim"])

  -- Keep the real Octo provider and CLI job; capture only the picker UI boundary.
  local picker, picked = require("snacks.picker"), nil
  local real_pick = picker.pick
  picker.pick = function(items)
    picked = items
    return {
      opts = items,
      list = {
        count = function()
          return #items.items
        end,
      },
      update_titles = function() end,
      update = function() end,
      find = function(_, options)
        if options.on_done then
          options.on_done()
        end
      end,
    }
  end
  vim.cmd("Octo pr list setup-test/review-fixture")
  assert(
    vim.wait(5000, function()
      return picked ~= nil and #picked.items > 0
    end, 10),
    "PR picker never received the fixture"
  )
  assert(picked.items[1].number == 17 and picked.items[1].title == "Octo integration fixture")
  assert(picked.items[1].file:find("octo://", 1, true))
  assert(vim.g.octo_viewer == "fixture")
  local function requests(command)
    local count = 0
    for _, line in ipairs(vim.fn.readfile(vim.env.OCTO_TEST_LOG)) do
      local args = vim.json.decode(line)
      if args[1] == command and (command ~= "auth" or #args > 2) then
        count = count + 1
      end
    end
    return count
  end
  assert(requests("config") == 1 and requests("auth") == 0, "First PR list performed redundant auth probing")
  local gh = require("octo.gh")
  opts.gh_env.OCTO_TEST_CONFIG_USER_MISSING = "1"
  assert(gh.get_user_name("github.com") == "fixture")
  assert(requests("config") == 2 and requests("auth") == 1, "Missing local login did not fall back to auth")
  opts.gh_env.OCTO_TEST_CONFIG_USER_MISSING = nil
  opts.gh_env.GITHUB_TOKEN = "local-fixture-token"
  assert(gh.get_user_name("github.com") == "fixture")
  assert(requests("config") == 2 and requests("auth") == 2, "Token authentication must bypass the stored login")
  opts.gh_env.GITHUB_TOKEN = nil
  local original_env, env_calls = opts.gh_env, 0
  opts.gh_env = function()
    env_calls = env_calls + 1
    return original_env
  end
  assert(gh.get_user_name("github.com") == "fixture")
  assert(env_calls == 1 and requests("config") == 2 and requests("auth") == 3)
  opts.gh_env = original_env
  io.stdout:write("PASS: PR list uses local login with auth fallback for tokens and dynamic environments", "\n")

  -- Stop before choosing a template: exercise creation setup without any mutation.
  for _, state in ipairs({ "missing", "null", "empty", "present" }) do
    picked = nil
    require("octo.commands").create_issue("setup-test/templates-" .. state)
    assert(picked and picked.title == "Issue Templates", "Issue creation picker missing: " .. state)
    local items = picked.items
    assert(items[#items].template.name == "DO NOT USE A TEMPLATE")
    if state == "present" then
      assert(#items == 2 and items[1].template.name == "Bug report")
      assert(items[1].template.body == "Describe the problem")
    else
      assert(#items == 1, "Expected an empty template list: " .. state)
    end
  end
  io.stdout:write("PASS: Issue creation handles missing, null, empty and existing templates", "\n")

  -- Simulate the full first-Issue request through the local gh executable.
  local before = gh.api.get({ "repos/setup-test/zero-issues/issues", opts = { mode = "sync" } })
  assert(#vim.json.decode(before) == 0, "Fixture must start without any Issues")
  local original_input, original_confirm = vim.fn.input, vim.fn.confirm
  vim.fn.input = function()
    return "First issue fixture"
  end
  vim.fn.confirm = function()
    return 2 -- Do not use the current buffer as the body.
  end
  require("octo.commands").create_issue("setup-test/zero-issues")
  assert(picked and picked.title == "Issue Templates")
  picked.actions.confirm(nil, picked.items[#picked.items])
  vim.fn.input, vim.fn.confirm = original_input, original_confirm
  assert(
    vim.wait(5000, function()
      local buffer = require("octo.utils").get_current_buffer()
      return buffer and buffer.repo == "setup-test/zero-issues" and buffer.number == 1 and buffer.ready
    end, 10),
    "First Issue did not open in an editable Octo buffer"
  )
  local first_issue = require("octo.utils").get_current_buffer()
  assert(first_issue:issue().title == "First issue fixture")
  assert(vim.bo[first_issue.bufnr].filetype == "octo" and vim.bo[first_issue.bufnr].buftype == "acwrite")
  io.stdout:write(
    "PASS: repository with zero Issues creates Issue #1 and opens its editor using local GitHub fixture",
    "\n"
  )
  picker.pick = real_pick
  outside_review()

  -- Exercise the pinned plugin's mapping installer without publishing a review.
  for _, kind in ipairs({ "pull_request", "review_thread", "submit_win" }) do
    local buf = vim.api.nvim_create_buf(false, true)
    require("octo.utils").apply_mappings(kind, buf)
    vim.api.nvim_buf_call(buf, function()
      if kind == "submit_win" then
        assert(not group(" r") and key("<C-a>").callback and key("<C-m>").callback and key("<C-r>").callback)
        return
      end
      assert(group(" r") == "review" and not key(" rS").buffer)
      same_action(" rc", "\\ca")
      same_action(" rr", "\\cr")
      same_action(" rt", "\\rt")
      same_action(" rT", "\\rT")
      if kind == "pull_request" then
        same_action(" rs", "\\ve")
        assert(key(" gq").buffer == 0)
      else
        same_action(" ra", "\\sa")
        same_action(" gq", "<C-c>")
      end
    end)
    vim.api.nvim_buf_delete(buf, { force = true })
  end

  -- Open a real review layout with local revisions; no review is posted/started.
  vim.o.columns, vim.o.lines = 120, 40
  local Rev = require("octo.reviews.rev").Rev
  local left, right = Rev:new(string.rep("a", 40)), Rev:new(string.rep("b", 40))
  local pr = {
    repo = "setup-test/review-fixture",
    number = 17,
    id = "PR_fixture",
    files = { ["driver.txt"] = "UNVIEWED" },
    left = left,
    right = right,
  }
  local entry = require("octo.reviews.file-entry").FileEntry:new({
    path = "driver.txt",
    status = "M",
    pull_request = pr,
    stats = { additions = 1, deletions = 1, changes = 2 },
    patch = "@@ -1 +1 @@\n-old value\n+new value",
  })
  entry.left_lines, entry.right_lines = { "old value" }, { "new value" }
  entry.left_fetched, entry.right_fetched = true, true
  local review = require("octo.reviews").Review:new(pr)
  local layout = require("octo.reviews.layout").Layout:new({ left = left, right = right, files = { entry } })
  review.layout = layout
  layout:open(review)
  assert(vim.wo[layout.left_winid].diff and vim.wo[layout.right_winid].diff)
  assert(vim.api.nvim_buf_get_lines(entry.left_bufid, 0, 1, false)[1] == "old value")
  assert(vim.api.nvim_buf_get_lines(entry.right_bufid, 0, 1, false)[1] == "new value")
  for _, buf in ipairs({ entry.left_bufid, entry.right_bufid, layout.file_panel.bufid }) do
    vim.api.nvim_buf_call(buf, function()
      assert(group(" r") == "review" and not key(" rs").buffer)
      same_action(" h", "\\b")
      same_action(" e", "\\e")
      same_action(" gq", "<C-c>")
      same_action(" rv", "\\ ")
      same_action(" rS", "\\vs")
      if buf == layout.file_panel.bufid then
        assert(key("R").buffer == 1 and not key(" rc").buffer)
      else
        assert(group(" r", "x") == "review")
        for _, mode in ipairs({ "n", "x" }) do
          same_action(" rc", "\\ca", mode)
          same_action(" ra", "\\sa", mode)
        end
      end
    end)
  end
  vim.api.nvim_set_current_win(layout.right_winid)
  vim.api.nvim_feedkeys(" h", "mx", false)
  assert(not layout.file_panel:is_open())
  vim.api.nvim_feedkeys(" h", "mx", false)
  assert(layout.file_panel:is_open())
  vim.api.nvim_feedkeys(" e", "mx", false)
  assert(vim.api.nvim_get_current_win() == layout.file_panel.winid)
  vim.api.nvim_feedkeys(" gq", "mx", false)
  assert(not vim.api.nvim_win_is_valid(layout.right_winid))
  outside_review()
  io.stdout:write("PASS: Octo lazy loading, Snacks PR picker and review diff", "\n")
end, debug.traceback)
if not ok then
  io.stderr:write(message, "\n")
  vim.cmd("cquit 1")
end
vim.cmd("qa!")
