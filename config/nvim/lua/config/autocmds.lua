-- Autocmds are automatically loaded on the VeryLazy event
-- Default autocmds that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/autocmds.lua
--
-- Add any additional autocmds here
-- with `vim.api.nvim_create_autocmd`
--
-- Or remove existing autocmds by their group name (which is prefixed with `lazyvim_` for the defaults)
-- e.g. vim.api.nvim_del_augroup_by_name("lazyvim_wrap_spell")
local function set_diff_highlights()
	vim.api.nvim_set_hl(0, "DiffAdd", {
		fg = "#d5ffd9",
		bg = "#1b512d",
	})

	vim.api.nvim_set_hl(0, "DiffDelete", {
		fg = "#ffe5e8",
		bg = "#7a3942",
		bold = true,
	})

	vim.api.nvim_set_hl(0, "DiffChange", {
		fg = "#fff4c2",
		bg = "#4a3f16",
	})

	vim.api.nvim_set_hl(0, "DiffText", {
		fg = "#1a1a00",
		bg = "#ffd75f",
		bold = true,
		underline = true,
	})

	vim.api.nvim_set_hl(0, "WinSeparator", {
		fg = "#d7af5f",
		bg = "NONE",
		bold = true,
	})

	vim.api.nvim_set_hl(0, "DiffviewWinSeparator", {
		fg = "#d7af5f",
		bg = "NONE",
		bold = true,
	})
end

vim.api.nvim_create_autocmd("ColorScheme", {
	group = vim.api.nvim_create_augroup(
	"CustomDiffHighlights",
	{ clear = true }
	),
	callback = set_diff_highlights,
})


vim.api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, {
	group = vim.api.nvim_create_augroup(
	"RefreshDiffHighlights",
	{ clear = true }
	),
	callback = function()
		if vim.wo.diff then
			set_diff_highlights()
		end
	end,
})

set_diff_highlights()

-- Copy terminal selections to the SSH client clipboard.
local clipboard_group = vim.api.nvim_create_augroup("TerminalMouseClipboard", { clear = true })

vim.keymap.set("x", "<LeftRelease>", function()
  if vim.bo.buftype == "terminal" then
    return "<LeftRelease>y<Cmd>startinsert<CR>"
  end
  return "<LeftRelease>"
end, { expr = true, desc = "Copy terminal mouse selection" })

vim.api.nvim_create_autocmd("TextYankPost", {
  group = clipboard_group,
  callback = function()
    if vim.bo.buftype ~= "terminal" or vim.v.event.operator ~= "y" then
      return
    end
    local text = table.concat(vim.v.event.regcontents, "\n")
    if vim.v.event.regtype == "V" then
      text = text .. "\n"
    end
    local errors = {}
    local job = vim.fn.jobstart({ vim.fn.expand("~/.local/bin/lazyvim-copy-clipboard") }, {
      stderr_buffered = true,
      on_stderr = function(_, data)
        for _, line in ipairs(data) do
          if line ~= "" then
            errors[#errors + 1] = line
          end
        end
      end,
      on_exit = function(_, code)
        if code ~= 0 then
          vim.schedule(function()
            vim.notify("Terminal copy failed: " .. table.concat(errors, "\n"), vim.log.levels.ERROR)
          end)
        end
      end,
    })
    if job <= 0 then
      vim.notify("Could not start clipboard helper", vim.log.levels.ERROR)
      return
    end
    vim.fn.chansend(job, text)
    vim.fn.chanclose(job, "stdin")
  end,
})
