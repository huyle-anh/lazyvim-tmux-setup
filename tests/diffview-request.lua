-- SPDX-License-Identifier: Apache-2.0
local ok, message = xpcall(function()
  local api = vim.api
  assert(not package.loaded["diffview-request"])
  assert(vim.fn.maparg(" gm", "n", false, true).desc == "Compare GitHub PR or GitLab MR")
  -- This isolated HOME has no parsers or Mason packages. Their installer is
  -- tested separately; opening a source file here must stay local-only.
  LazyVim.opts("nvim-treesitter").ensure_installed = {}
  local plugins = require("lazy.core.config").plugins
  plugins["copilot.lua"].config = function() end
  plugins["nvim-lspconfig"].config = function() end
  plugins["mason.nvim"].config = function(_, opts)
    require("mason").setup(opts)
  end
  local root = vim.fn.getcwd() .. "/request fixture"
  vim.fn.mkdir(root, "p")
  local function git(...)
    local r = vim.system({ "git", ... }, { cwd = root, text = true }):wait()
    assert(r.code == 0, r.stderr)
    return vim.trim(r.stdout)
  end
  git("init", "-q", "-b", "main")
  git("config", "user.name", "Test")
  git("config", "user.email", "test@example.invalid")
  local file = root .. "/notes.txt"
  local function commit(text)
    vim.fn.writefile({ text }, file)
    git("add", "notes.txt")
    git("commit", "-qm", text)
    return git("rev-parse", "HEAD")
  end
  commit("base")
  git("switch", "-qc", "feature")
  local head = commit("request")
  vim.fn.writefile({ "added" }, root .. "/added.txt")
  git("add", "added.txt")
  local updated = commit("updated")

  git("update-ref", "refs/pull/23/head", head)
  git("update-ref", "refs/merge-requests/45/head", head)
  git("switch", "-q", "main")
  local before = commit("local")
  vim.fn.writefile({ "staged" }, file)
  git("add", "notes.txt")
  vim.fn.writefile({ "working" }, file)
  vim.fn.writefile({ "keep" }, root .. "/.git/FETCH_HEAD")
  local function remote(name, url)
    git("remote", "add", name, url)
    git("config", "--add", "url." .. root .. ".insteadOf", url)
  end
  remote("upstream", "git@github.com:owner/project.git")
  remote("origin", "https://gitlab.com/team/sub/project.git")
  vim.cmd("cd " .. vim.fn.fnameescape(root))
  vim.cmd("edit notes.txt")
  local input, choice, mode, errors
  local notice
  local notify = vim.notify
  vim.notify = function(text, level, opts)
    if opts and opts.title == "Diffview" then
      notice = text
      if level == vim.log.levels.ERROR then
        errors = text
      end
    else
      notify(text, level, opts)
    end
  end
  vim.ui.input = function(_, callback)
    callback(input)
  end
  vim.ui.select = function(items, opts, callback)
    if opts.prompt == "Select PR/MR remote" then
      for _, item in ipairs(items) do
        if item.name == choice then
          return callback(item)
        end
      end
      error("Unexpected remote picker")
    elseif opts.prompt:match("^Provider") then
      assert(choice == "internal")
      return callback("GitLab")
    end
    callback(items[mode])
  end
  local function current()
    return package.loaded["diffview.lib"] and require("diffview.lib").get_current_view()
  end
  local function open(value, name, index, left, right, check)
    input, choice, mode, errors = value, name, index, nil
    if not package.loaded["diffview-request"] then
      api.nvim_feedkeys(" gm", "mx", false)
    else
      require("diffview-request").open()
    end
    assert(
      vim.wait(5000, function()
        local view = current()
        local l = view and view.cur_layout
        return errors or (l and l.a and l.b and l.a:is_file_open() and l.b:is_file_open() and #view.files.working > 0)
      end, 10),
      "Diffview did not open: " .. value
    )
    if not right then
      assert(errors and errors:find(left, 1, true) and not current(), errors)
      return
    end
    assert(not errors, errors)
    if current().panel.cur_file.path ~= "notes.txt" then
      current():set_file_by_path("notes.txt", false, true)
      assert(vim.wait(2000, function()
        local l = current().cur_layout
        return l.b.file.path == "notes.txt" and l.b:is_file_open() and l.a:is_file_open()
      end, 10))
    end
    local l = current().cur_layout
    local function first(win)
      return api.nvim_buf_get_lines(win.file.bufnr, 0, 1, false)[1]
    end
    assert(first(l.a) == left and first(l.b) == right, first(l.a) .. " -> " .. first(l.b))
    if check then
      check(current(), first)
    end
    vim.cmd("DiffviewClose")
  end
  local before_keys = vim.fn.maparg("]q", "n", false, true)
  local before_r = vim.fn.maparg("R", "n", false, true)
  open("23", "upstream", 1, "request", "working")
  assert(vim.deep_equal(before_keys, vim.fn.maparg("]q", "n", false, true)), "Leaked navigation")
  assert(vim.deep_equal(before_r, vim.fn.maparg("R", "n", false, true)), "Leaked refresh")
  assert(git("rev-parse", "refs/lazyvim/pr/upstream/23") == head)
  open("https://gitlab.com/team/sub/project/-/merge_requests/45/diffs?view=diffs", nil, 2, "local", "request")
  assert(git("rev-parse", "refs/lazyvim/mr/origin/45") == head)
  open("https://github.com/owner/project/pull/23/files", nil, 3, "base", "request")
  open("#999", nil, 1, "Request not found")
  open("https://github.com/unrelated/repo/pull/23", nil, 1, "No matching")
  open("23 --all", nil, 1, "positive ID")
  open("!45", nil, 2, "local", "request")
  local function refresh(view, win, expected)
    notice, errors = nil, nil
    api.nvim_set_current_win(win)
    assert(vim.fn.maparg("R", "n") ~= "", "Missing refresh mapping")
    api.nvim_feedkeys("R", "mx", false)
    assert(
      vim.wait(2500, function()
        return notice and notice:find(expected, 1, true)
      end, 10),
      notice or "Refresh timed out"
    )
    assert(current() == view)
  end
  -- Use the same source buffer in the review and the original tab.
  local original = function()
    error("unexpected local R")
  end
  vim.keymap.set("n", "R", original, { buffer = 0 })
  open("#23", nil, 1, "request", "working", function(view, first)
    vim.cmd("tabprevious")
    assert(vim.fn.maparg("R", "n", false, true).callback == original, "R leaked on tab leave")
    api.nvim_set_current_tabpage(view.tabpage)
    assert(
      vim.wait(2000, function()
        return api.nvim_win_call(view.cur_layout.b.id, function()
          return vim.fn.maparg("R", "n", false, true).callback == view.request_refresh
        end)
      end, 10),
      "R not restored in review"
    )
    refresh(view, view.panel.winid, "already up to date")
    git("update-ref", "refs/pull/23/head", updated)
    refresh(view, view.cur_layout.b.id, head:sub(1, 7) .. " → " .. updated:sub(1, 7))
    assert(
      vim.wait(2500, function()
        return view.cur_layout.a:is_file_open() and first(view.cur_layout.a) == "updated"
      end, 10),
      "Stale working tree comparison"
    )
    assert(first(view.cur_layout.b) == "working")
    git("update-ref", "-d", "refs/pull/23/head")
    refresh(view, view.cur_layout.a.id, "Request not found")
    assert(first(view.cur_layout.a) == "updated")
    git("update-ref", "refs/pull/23/head", head)
  end)
  assert(vim.fn.maparg("R", "n", false, true).callback == original, "R was not restored")
  assert(vim.deep_equal(before_keys, vim.fn.maparg("]q", "n", false, true)), "Diffview navigation leaked")
  open("!45", nil, 2, "local", "request", function(view, first)
    git("update-ref", "refs/merge-requests/45/head", updated)
    refresh(view, view.cur_layout.a.id, "MR !45 from origin updated")
    assert(
      vim.wait(2500, function()
        return view.cur_layout.b:is_file_open() and first(view.cur_layout.b) == "updated"
      end, 10),
      "Stale HEAD comparison"
    )
    assert(view.panel.cur_file.path == "notes.txt" and #view.files.working == 2)
    assert(first(view.cur_layout.a) == "local")
  end)
  -- Rewind the remote head to simulate a force-push.
  open("!45", nil, 3, "base", "updated", function(view, first)
    git("update-ref", "refs/merge-requests/45/head", head)
    refresh(view, view.panel.winid, "MR !45 from origin updated")
    assert(
      vim.wait(2500, function()
        return view.cur_layout.b:is_file_open() and first(view.cur_layout.b) == "request"
      end, 10),
      "Stale merge base comparison"
    )
    assert(first(view.cur_layout.a) == "base")
  end)
  remote("internal", "ssh://git@code.example.invalid:2222/team/project.git")
  open("45", "internal", 2, "local", "request")
  -- Simulate Git requesting a terminal. The PTY retry uses only the local fixture.
  local system = vim.system
  local retried = false
  local term = false
  api.nvim_create_autocmd("TermOpen", {
    once = true,
    callback = function()
      term = true
    end,
  })
  vim.system = function(cmd, opts, callback)
    if cmd[2] == "fetch" then
      assert(not retried and opts.env.GIT_TERMINAL_PROMPT == "0")
      retried = true
      callback({ code = 128, stderr = "fatal: terminal prompts disabled" })
      return
    end
    return system(cmd, opts, callback)
  end
  local lines = vim.o.lines
  vim.o.lines = 4
  open("https://gitlab.com/team/sub/project/-/merge_requests/45", nil, 1, "request", "working")
  vim.o.lines = lines
  vim.system = system
  assert(retried and term and #api.nvim_list_wins() == 1)
  assert(git("branch", "--show-current") == "main" and git("rev-parse", "HEAD") == before)
  assert(git("show", ":notes.txt") == "staged" and vim.fn.readfile(file)[1] == "working")
  assert(vim.fn.readfile(root .. "/.git/FETCH_HEAD")[1] == "keep")
  print("PASS: compare PR and MR refs without changing the checkout")
end, debug.traceback)
if not ok then
  vim.api.nvim_err_writeln(message)
  vim.cmd("cquit 1")
end
vim.cmd("qa!")
