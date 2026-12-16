-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here

-- gc incoming calls
--vim.keymap.set("n", "gc", vim.lsp.buf.incoming_calls, {
--	desc = "Incoming Calls",
--})
vim.keymap.set("n", "<leader>gc", function()
  vim.cmd("Trouble lsp_incoming_calls toggle focus=true")
end, {
  desc = "Incoming Calls",
})
-- space gD
vim.keymap.set("n", "<leader>gD", "<cmd>Gitsigns diffthis<cr>", {
  desc = "Git Diff Current File",
})

-- enter on lazyvim terminal
vim.keymap.set("n", "<CR>", function()
  if vim.bo.buftype == "terminal" then
    vim.cmd("startinsert")
  else
    vim.cmd("normal! <CR>")
  end
end, {
  desc = "Return to Terminal mode",
})

-- Keep the inner tmux prefix independent from the surrounding tmux.
local function open_inner_tmux(cwd)
  Snacks.terminal.focus({ vim.fn.expand("~/.local/bin/lazyvim-tmux") }, {
    cwd = cwd or vim.fn.getcwd(),
  })
end

for _, key in ipairs({ "<C-/>", "<C-_>" }) do
  vim.keymap.set({ "n", "t" }, key, open_inner_tmux, {
    desc = "Terminal (tmux: backtick)",
  })
end

-- Use the same isolated shell for the other standard terminal entry points.
vim.keymap.set("n", "<leader>fT", function()
  open_inner_tmux()
end, { desc = "Terminal (cwd)" })
vim.keymap.set("n", "<leader>ft", function()
  open_inner_tmux(LazyVim.root())
end, { desc = "Terminal (Root Dir)" })
