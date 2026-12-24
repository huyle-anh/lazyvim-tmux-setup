-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here

-- Keep the native call tree unloaded until a command or key requests it.
vim.api.nvim_create_user_command("CallGraphView", function(args)
  require("callgraph-view").run({ direction = args.args ~= "" and args.args or "both" })
end, {
  nargs = "?",
  complete = function()
    return { "both", "incoming", "outgoing" }
  end,
})
vim.api.nvim_create_user_command("CallGraphCancel", function()
  local viewer = package.loaded["callgraph-view"]
  if viewer then
    viewer.cancel()
  end
end, {})
vim.keymap.set("n", "<leader>cg", "<cmd>CallGraphView<cr>", { desc = "Call Graph (ASCII)" })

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
local function select_tmux_window_one(terminal)
  if not terminal or not terminal:win_valid() or vim.fn.executable("tmux") ~= 1 then
    return
  end
  local channel = vim.bo[terminal.buf].channel
  local tty = vim.api.nvim_get_chan_info(channel).pty
  if not tty then
    return
  end
  -- Match this terminal's client, rather than tmux's most recently used session.
  vim.system(
    { "tmux", "-L", "lazyvim", "list-clients", "-F", "#{client_tty}\t#{session_id}" },
    { text = true },
    vim.schedule_wrap(function(result)
      if result.code ~= 0 or not terminal:win_valid() or vim.bo[terminal.buf].channel ~= channel then
        return
      end
      for line in (result.stdout or ""):gmatch("[^\n]+") do
        local client_tty, session = line:match("^([^\t]+)\t(%$%d+)$")
        if client_tty == tty then
          -- A missing window 1 leaves the session unchanged. Never attach a client.
          vim.system({ "tmux", "-L", "lazyvim", "select-window", "-t", session .. ":1" })
          return
        end
      end
    end)
  )
end

local function open_inner_tmux(options)
  options = options or {}
  local cmd = { vim.fn.expand("~/.local/bin/lazyvim-tmux") }
  local opts = { cwd = options.cwd or vim.fn.getcwd(), win = { dock_callgraph = options.dock } }
  local terminal, created = Snacks.terminal.get(cmd, opts)
  -- Snacks reuses the original window options when reopening a hidden shell.
  if terminal and not created then
    if vim.api.nvim_get_current_buf() == terminal.buf or (options.toggle and terminal:on_current_tab()) then
      terminal:hide()
      return
    end
    if not terminal:win_valid() then
      terminal.opts.dock_callgraph = options.dock
    end
    terminal:show():focus()
  end
  select_tmux_window_one(terminal)
end

for _, key in ipairs({ "<C-/>", "<C-_>" }) do
  vim.keymap.set({ "n", "t" }, key, function()
    open_inner_tmux({ dock = true })
  end, {
    desc = "Terminal (tmux: backtick)",
  })
end

-- Normal mode reaches the nested editor without intercepting shell input.
vim.keymap.set("n", "<leader>tt", function()
  open_inner_tmux({ dock = true, toggle = true })
end, { desc = "Toggle terminal in this editor" })

-- Use the same isolated shell for the other standard terminal entry points.
vim.keymap.set("n", "<leader>fT", function()
  open_inner_tmux()
end, { desc = "Terminal (cwd)" })
vim.keymap.set("n", "<leader>ft", function()
  open_inner_tmux({ cwd = LazyVim.root() })
end, { desc = "Terminal (Root Dir)" })
