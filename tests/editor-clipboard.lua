-- SPDX-License-Identifier: Apache-2.0
vim.o.mouse = "a"
if vim.env.CLIPBOARD_EDITOR_CASE ~= "double_click" then
  vim.o.mousetime = 0
end
vim.o.clipboard = ""
vim.o.number, vim.o.relativenumber = false, false
vim.o.signcolumn, vim.o.foldcolumn = "no", "0"
vim.o.showtabline, vim.o.laststatus = 0, 0
dofile(vim.env.CLIPBOARD_TEST_ROOT .. "/config/nvim/lua/config/autocmds.lua")
local case = vim.env.CLIPBOARD_EDITOR_CASE
local suffix = ({ code = "c", markdown = "md", text = "txt", unicode = "txt", multiline = "md", double_click = "txt" })[case]
local lines = case == "multiline" and { "alpha", "bravo", "unchanged" }
  or { case == "unicode" and "tiếng Việt" or "SELECT_COPY_EDITOR", "unchanged" }
local path = vim.env.HOME .. "/selection." .. (suffix or "c")
vim.fn.writefile(lines, path)
vim.cmd.edit(path)
local copied_path = vim.env.COPY_TEST_OUTPUT
local row = case == "multiline" and 1 or 0
local column = vim.fn.strdisplaywidth(lines[row + 1]) - 1
local expected = case == "multiline" and "alpha\nbravo" or lines[1]
local start_row, start_col = 0, 0
if case == "callgraph" or case == "macro" then
  vim.opt.rtp:prepend(vim.env.CLIPBOARD_TEST_ROOT .. "/config/nvim")
  local item = {
    name = "d1_allocmem",
    kind = 12,
    uri = vim.uri_from_bufnr(0),
    selectionRange = { start = { line = 0, character = 0 } },
  }
  local model = {
    win = vim.api.nvim_get_current_win(),
    root = { item = item },
    sections = {},
    generation = 0,
    changed = function(self, reason)
      self.on_change(reason)
    end,
    valid = function()
      return false
    end,
    close = function() end,
  }
  expected = item.name
  if case == "macro" then
    expected = "#define D1_MEM_ALIGNMENT 32U"
    item.name, item.detail_kind = "D1_MEM_ALIGNMENT", "macro"
    model.info = { lines = { "DEFINITION", expected }, locations = {} }
  end
  require("callgraph-tree").open(model)
  local line = vim.fn.search(expected, "cw")
  assert(line > 0 and not vim.bo.modifiable)
  vim.cmd("redraw")
  local pos = vim.fn.screenpos(vim.api.nvim_get_current_win(), line, vim.fn.col("."))
  start_row, start_col = pos.row - 1, pos.col - 1
  row, column = start_row, start_col + #expected - 1
end
local before = vim.api.nvim_buf_get_lines(0, 0, -1, false)
local function step(callback)
  vim.defer_fn(function()
    local ok, message = pcall(callback)
    if not ok then
      vim.fn.writefile({ tostring(message) }, vim.env.COPY_TEST_RESULT)
      vim.cmd("cquit 1")
    end
  end, 100)
end
local function unchanged_clipboard()
  assert(vim.fn.filereadable(copied_path) == 0, "An unrelated action invoked the clipboard helper")
end
step(function()
  vim.api.nvim_input("viwy")
  step(function()
    unchanged_clipboard()
    vim.api.nvim_input_mouse("left", "press", "", 0, start_row, start_col)
    step(function()
      vim.api.nvim_input_mouse("left", "release", "", 0, start_row, start_col)
      step(function()
        unchanged_clipboard()
        vim.api.nvim_input_mouse("left", "press", "", 0, start_row, start_col)
        step(function()
          vim.api.nvim_input_mouse("left", "drag", "", 0, row, column)
          step(function()
            assert(vim.api.nvim_get_mode().mode == "v", "Mouse drag did not create a Visual selection")
            vim.api.nvim_input_mouse("left", "release", "", 0, row, column)
            step(function()
              assert(
                vim.wait(2000, function()
                  return vim.fn.filereadable(copied_path) == 1
                end),
                "Editor mouse release did not invoke clipboard helper"
              )
              local copied = table.concat(vim.fn.readfile(copied_path, "b"), "\n")
              assert(copied == expected, "Incorrect clipboard contents: " .. vim.inspect(copied))
              assert(vim.api.nvim_get_mode().mode == "n", "Editor did not remain in Normal mode")
              assert(vim.deep_equal(before, vim.api.nvim_buf_get_lines(0, 0, -1, false)), "Copy modified the file")
              assert(not vim.bo.modified, "Copy marked the file modified")
              vim.fn.writefile({ "PASS: editor mouse selection copies " .. case }, vim.env.COPY_TEST_RESULT)
              vim.cmd("qall!")
            end)
          end)
        end)
      end)
    end)
  end)
end)
