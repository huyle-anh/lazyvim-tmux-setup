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
  vim.fn.writefile({ "working value", "extra line", "another line" }, file)
  vim.cmd("cd " .. vim.fn.fnameescape(repo))
  vim.cmd("edit " .. vim.fn.fnameescape(file))
  local source_buf = vim.api.nvim_get_current_buf()

  local function wait_for(predicate, failure)
    assert(vim.wait(5000, predicate, 10), failure)
  end
  local function toggle_panel(view)
    local open = view.panel:is_open()
    local mapping = vim.fn.maparg(" h", "n", false, true)
    assert(mapping.buffer == 1 and mapping.desc == "Toggle file panel", "Missing local Space h")
    assert(vim.fn.maparg(" b", "n", false, true).buffer ~= 1, "Space b still toggles FILES")
    mapping.callback()
    wait_for(function()
      return view.panel:is_open() ~= open
    end, "Space h did not toggle FILES")
  end
  local original_fill = vim.opt.fillchars:get()
  local original_winhl = vim.wo.winhighlight
  local function gutter()
    return { vim.wo.statuscolumn, vim.wo.signcolumn, vim.wo.foldcolumn, vim.wo.numberwidth }
  end
  local original_gutter = gutter()
  local function check_colors(win, added)
    vim.api.nvim_win_call(win, function()
      assert(vim.wo.number and not vim.wo.relativenumber)
      assert(vim.deep_equal(gutter(), { "", "no", "0", 2 }), vim.inspect(gutter()))
      assert(vim.fn.getwininfo(win)[1].textoff == #tostring(vim.fn.line("$")) + 1)
      local fill = vim.opt.fillchars:get()
      assert(fill.diff == " " and fill.foldopen == original_fill.foldopen, vim.inspect(fill))
      local highlights = vim.opt_local.winhighlight:get()
      local function color(group)
        return vim.api.nvim_get_hl(0, { name = highlights[group] or group, link = false })
      end
      for group, bg in pairs({
        DiffAdd = added,
        DiffDelete = 0x16161E,
        DiffChange = 0x24344F,
        DiffText = 0x385783,
        DiffTextAdd = 0x385783,
      }) do
        local style = color(group)
        assert(style.bg == bg and not style.fg and not style.bold and not style.underline, group .. vim.inspect(style))
      end
      assert(color("WinSeparator").fg == 0x414868)
    end)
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
    assert(not view.cur_layout.c, "Ordinary diffs should still use two panes")
    assert(vim.wo[view.cur_layout.a.id].diff and vim.wo[view.cur_layout.b.id].diff)
    check_colors(view.cur_layout.a.id, 0x402832)
    check_colors(view.cur_layout.b.id, 0x203B34)
    if right == "working value" then
      vim.api.nvim_win_call(view.cur_layout.a.id, function()
        vim.cmd("diffupdate")
        assert(vim.fn.diff_filler(2) == 2, "Blank filler rows must still align both sides")
      end)
    end
    assert(view.files.working[1].path == "driver notes.txt")
    assert(not vim.tbl_isempty(vim.fn.maparg("]q", "n", false, true)))
    vim.api.nvim_set_current_win(view.panel.winid)
    toggle_panel(view)
    toggle_panel(view)
    assert(vim.api.nvim_win_get_width(view.panel.winid) == 35)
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
  vim.api.nvim_set_current_win(history.panel.winid)
  toggle_panel(history)
  toggle_panel(history)
  for _, entry in ipairs(history.panel.entries) do
    assert(#entry.files == 1 and entry.files[1].path == "driver notes.txt")
  end
  vim.cmd("DiffviewClose")
  assert(vim.fn.readfile(file)[1] == "working value", "Diffview changed working-tree content")

  -- Replay the review commit onto a different change to the same line.
  vim.fn.writefile({ "new value" }, file)
  git("checkout", "-q", "main")
  vim.fn.writefile({ "upstream value" }, file)
  vim.fn.writefile({ "unchanged" }, repo .. "/other.txt")
  git("add", "other.txt")
  git("commit", "-qam", "Upstream change")
  git("checkout", "-q", "review")
  local rebase = vim.system({ "git", "rebase", "main" }, { cwd = repo }):wait()
  assert(rebase.code == 1 and vim.fn.readfile(file)[1]:match("^<<<<<<<"), "Expected a rebase conflict")
  vim.fn.writefile({ "local change" }, repo .. "/other.txt")
  vim.o.columns, vim.o.lines = 180, 44
  vim.api.nvim_set_current_buf(source_buf)
  vim.cmd("edit!")
  vim.cmd("DiffviewOpen")
  local view = assert(require("diffview.lib").get_current_view())
  local function check_layout()
    wait_for(function()
      local l = view.cur_layout
      return l
        and l.d
        and l.a:is_file_open()
        and l.b:is_file_open()
        and l.c:is_file_open()
        and l.d:is_file_open()
        and view.panel:is_open()
        and vim.api.nvim_win_get_width(view.panel.winid) == 25
    end, "Expected four conflict panes with FILES beside MERGED")
    local l = view.cur_layout
    local pos, width = vim.api.nvim_win_get_position, vim.api.nvim_win_get_width
    local left, center, right = pos(l.a.id), pos(l.d.id), pos(l.c.id)
    assert(left[1] == center[1] and left[1] == right[1] and left[2] == 0)
    assert(left[2] < center[2] and center[2] < right[2] and right[2] + width(l.c.id) == vim.o.columns)
    local sizes = { width(l.a.id), width(l.d.id), width(l.c.id) }
    assert(math.max(unpack(sizes)) - math.min(unpack(sizes)) <= 1, vim.inspect(sizes))
    local files, merged = pos(view.panel.winid), pos(l.b.id)
    assert(files[1] == merged[1] and files[1] > left[1] and files[2] == 0 and merged[2] == 26)
    assert(width(l.b.id) == vim.o.columns - 26)
  end
  check_layout()
  local cycle = require("diffview.config").get_config().view.cycle_layouts.merge_tool
  assert(vim.deep_equal(cycle, { "diff4_mixed" }), vim.inspect(cycle))
  vim.api.nvim_set_current_win(view.cur_layout.b.id)
  toggle_panel(view)
  assert(vim.api.nvim_win_get_width(view.cur_layout.b.id) == vim.o.columns)
  toggle_panel(view)
  check_layout()
  vim.o.columns, vim.o.lines = 140, 36
  vim.api.nvim_exec_autocmds("VimResized", {})
  check_layout()
  vim.fn.maparg("]q", "n", false, true).callback()
  wait_for(function()
    return not view.cur_layout.c and view.panel:is_open() and vim.api.nvim_win_get_width(view.panel.winid) == 35
  end, "Ordinary file did not restore the full-height panel")
  vim.fn.maparg("[q", "n", false, true).callback()
  check_layout()
  local ours, merged, theirs, base = view.cur_layout.a, view.cur_layout.b, view.cur_layout.c, view.cur_layout.d
  assert(vim.api.nvim_buf_get_lines(base.file.bufnr, 0, 1, false)[1] == "old value")
  assert(vim.api.nvim_buf_get_lines(ours.file.bufnr, 0, 1, false)[1] == "upstream value")
  assert(vim.api.nvim_buf_get_lines(theirs.file.bufnr, 0, 1, false)[1] == "new value")
  vim.cmd("colorscheme tokyonight")
  for _, pane in ipairs({ ours, base, theirs, merged }) do
    vim.api.nvim_set_current_win(pane.id)
    check_colors(pane.id, 0x203B34)
  end
  assert(vim.bo.modifiable)
  vim.api.nvim_win_set_cursor(merged.id, { 1, 0 })
  vim.fn.maparg(" ct", "n", false, true).callback()
  wait_for(function()
    return vim.fn.getline(1) == "new value"
  end, "Choosing theirs should keep the commit being replayed")
  vim.cmd("write")
  vim.cmd("DiffviewClose")
  assert(vim.deep_equal(vim.opt.fillchars:get(), original_fill), "Diff filler leaked into the editor")
  assert(vim.wo.winhighlight == original_winhl, "Diff colors leaked into the editor")
  assert(vim.deep_equal(gutter(), original_gutter), "Diff gutter leaked into the editor")
  assert(vim.deep_equal(vim.fn.readfile(file), { "new value" }))
  local status = vim.system({ "git", "status", "--porcelain" }, { cwd = repo, text = true }):wait()
  assert(status.stdout:match("^UU "), "Saving a resolution should leave staging to the user")
  git("rev-parse", "--verify", "REBASE_HEAD")
  print("PASS: Diffview lazy loading, working-tree/branch diffs and file history")
end, debug.traceback)
if not ok then
  vim.api.nvim_err_writeln(message)
  vim.cmd("cquit 1")
end
vim.cmd("qa!")
