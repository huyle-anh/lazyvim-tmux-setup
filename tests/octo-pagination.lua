-- SPDX-License-Identifier: Apache-2.0
local ok, message = xpcall(function()
  -- Picker input enters insert mode; AI server installation is unrelated to
  -- this local GitHub fixture and is validated separately by full setup.
  require("lazy.core.config").plugins["copilot.lua"].config = function() end
  LazyVim.opts("octo.nvim").gh_env = { OCTO_TEST_LOG = vim.env.OCTO_TEST_LOG }
  require("lazy").load({ plugins = { "octo.nvim" } })
  local custom_actions = 0
  require("octo.config").values.picker_config.snacks.actions.pull_requests = {
    {
      name = "fixture_action",
      lhs = "<F8>",
      fn = function()
        custom_actions = custom_actions + 1
      end,
    },
  }
  local pickers = require("snacks.picker")
  local function wait_for(predicate, reason)
    assert(vim.wait(5000, predicate, 10), reason)
  end
  local function ready(picker, count)
    wait_for(function()
      return not picker.closed
        and #picker.opts.items == count
        and not picker:is_active()
        and not picker.title:find("Loading", 1, true)
    end, "Picker did not finish loading " .. count .. " items")
  end
  local function open(kind, name, filters)
    vim.cmd("Octo " .. kind .. " list setup-test/" .. name .. (filters or ""))
    local picker = assert(pickers.get()[1])
    assert(picker.title:find("Loading", 1, true), "Initial loading state missing")
    return picker
  end
  local function request_count(cursor)
    local count = 0
    for _, line in ipairs(vim.fn.readfile(vim.env.OCTO_TEST_LOG)) do
      local args = vim.json.decode(line)
      if vim.tbl_contains(args, "endCursor=" .. cursor) then
        count = count + 1
      end
    end
    return count
  end
  local function set_search(picker, text)
    local original = vim.ui.input
    vim.ui.input = function(_, callback)
      callback(text)
    end
    picker.opts.actions.search_github(picker)
    vim.ui.input = original
  end

  vim.o.columns, vim.o.lines = 160, 45
  local picker = open("pr", "paged", " baseRefName=main labels=security")
  ready(picker, 100)
  picker.opts.actions.fixture_action(picker, picker.opts.items[1])
  assert(custom_actions == 1, "Custom Octo picker actions were lost")
  assert(picker.title:find("100/205", 1, true) and picker.title:find("More available", 1, true))
  local keys = {}
  for _, key in ipairs(vim.api.nvim_buf_get_keymap(picker.input.win.buf, "i")) do
    keys[vim.api.nvim_replace_termcodes(key.lhs, true, false, true)] = key
  end
  assert(keys[vim.keycode("<C-l>")].desc == "Load more")
  assert(keys[vim.keycode("<C-g>")].desc == "Search GitHub")
  assert(keys[vim.keycode("<C-r>")].desc == "merge pull request", "Octo merge key was overwritten")
  local footer = vim.api.nvim_win_get_config(picker.input.win.win).footer
  local footer_text = type(footer) == "table"
      and table.concat(vim.tbl_map(function(chunk)
        return chunk[1]
      end, footer))
    or tostring(footer)
  assert(footer_text:find("Load more", 1, true) and footer_text:find("Search GitHub", 1, true), footer_text)

  picker.input:set("old-target")
  picker:find({ refresh = false })
  wait_for(function()
    return picker.list:count() == 0 and picker.title:find("No matches in 100/205", 1, true)
  end, "No-match hint must distinguish unloaded results")
  local before = request_count("cursor-100")
  picker.opts.actions.load_more(picker)
  picker.opts.actions.load_more(picker)
  assert(picker.title:find("Loading more", 1, true))
  ready(picker, 200)
  assert(request_count("cursor-100") == before + 1, "Repeated load-more sent duplicate requests")
  assert(picker.input:get() == "old-target" and picker.list:count() == 1, "Appending reset the filter")
  picker.opts.actions.load_more(picker)
  ready(picker, 205)
  wait_for(function()
    return picker.title:find("All items loaded", 1, true)
  end, picker.title)
  local last = request_count("cursor-200")
  picker.opts.actions.load_more(picker)
  assert(request_count("cursor-200") == last, "Exhausted list fetched another page")
  picker.input:set("no-such-item")
  picker:find({ refresh = false })
  wait_for(function()
    return picker.title:find("No matches in 205/205", 1, true) and picker.title:find("No more pages", 1, true)
  end, "Fully loaded no-match results still offered another page")

  local opened
  local utils = require("octo.utils")
  local original_open = utils.get_pull_request
  utils.get_pull_request = function(number, repo)
    opened = { number, repo }
  end
  picker.opts.actions.confirm(picker, picker.opts.items[176])
  utils.get_pull_request = original_open
  assert(picker.closed and opened[1] == 825 and opened[2] == "setup-test/paged")

  picker = open("issue", "paged", " labels=security createdBy=fixture")
  ready(picker, 100)
  local original_items = picker.opts.items
  set_search(picker, nil)
  assert(picker.opts.items == original_items, "Cancelling search changed the list")
  set_search(picker, "old-target")
  ready(picker, 1)
  assert(picker.title:find("GitHub", 1, true) and picker.title:find("1/1", 1, true))
  assert(picker.opts.items[1].number == 825 and picker.opts.items[1].kind == "issue")
  assert(picker.input:get() == "", "GitHub search retained the local-only filter")
  set_search(picker, "")
  ready(picker, 100)
  set_search(picker, "many-results")
  ready(picker, 100)
  for count = 200, 1000, 100 do
    picker.opts.actions.load_more(picker)
    ready(picker, count)
  end
  assert(picker.title:find("1000/1005", 1, true) and picker.title:find("Narrow your search", 1, true))
  picker.opts.actions.load_more(picker)
  assert(request_count("cursor-1000") == 0, "Search exceeded GitHub's 1000-result limit")
  picker:close()

  picker = open("pr", "paged-duplicate")
  ready(picker, 100)
  picker.opts.actions.load_more(picker)
  ready(picker, 199)
  picker.opts.actions.load_more(picker)
  ready(picker, 204)
  assert(picker.title:find("No more pages", 1, true), "Changed server results were labelled as a complete snapshot")
  picker:close()

  picker = open("pr", "paged-delay")
  ready(picker, 100)
  picker.opts.actions.load_more(picker)
  set_search(picker, "old-target")
  ready(picker, 1)
  vim.wait(300, function()
    return false
  end, 10)
  assert(#picker.opts.items == 1 and picker.title:find("GitHub", 1, true), "Stale page overwrote search results")
  picker:close()
  picker = open("issue", "paged-empty")
  ready(picker, 0)
  assert(picker.title:find("0/0", 1, true) and picker.title:find("All items loaded", 1, true))
  picker:close()

  local original_notify, notices = vim.notify, {}
  vim.notify = function(text, level, opts)
    if opts and opts.title == "Octo" then
      notices[#notices + 1] = text
    else
      original_notify(text, level, opts)
    end
  end
  picker = open("pr", "paged-failure")
  ready(picker, 100)
  picker.opts.actions.load_more(picker)
  wait_for(function()
    return picker.title:find("Load failed", 1, true)
  end, "Page failure was hidden")
  assert(#picker.opts.items == 100 and notices[#notices]:find("Temporary GitHub failure", 1, true))
  picker.opts.actions.load_more(picker)
  ready(picker, 200)
  picker:close()
  for _, name in ipairs({ "paged-malformed", "paged-bad-cursor" }) do
    picker = open("pr", name)
    wait_for(function()
      return picker.title:find("Load failed", 1, true)
    end, "Invalid page was accepted")
    assert(#picker.opts.items == 0)
    picker:close()
  end
  vim.notify = original_notify

  picker = open("issue", "paged-delay")
  ready(picker, 100)
  picker.opts.actions.load_more(picker)
  picker:close()
  vim.wait(300, function()
    return false
  end, 10)
  assert(#pickers.get() == 0, "A response reopened a closed picker")

  local pr_filters, issue_filters = false, false
  for _, line in ipairs(vim.fn.readfile(vim.env.OCTO_TEST_LOG)) do
    local args = vim.json.decode(line)
    if args[1] == "api" and args[2] == "graphql" then
      assert(not vim.tbl_contains(args, "--paginate"), "Paged lists must make one request per action")
      if vim.tbl_contains(args, "base_ref_name=main") then
        pr_filters = true
        assert(vim.tbl_contains(args, "labels=security"))
      end
      if vim.tbl_contains(args, "filter_by[createdBy]=fixture") then
        issue_filters = true
        assert(vim.tbl_contains(args, "filter_by[labels]=security"))
      end
    end
  end
  assert(pr_filters and issue_filters, "PR/Issue filters were not forwarded")
  print("PASS: Octo pagination, visible progress, GitHub search, retry and cancellation")
end, debug.traceback)
if not ok then
  vim.api.nvim_err_writeln(message)
  vim.cmd("cquit 1")
end
vim.cmd("qa!")
