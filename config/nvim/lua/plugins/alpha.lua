return {
	{
		"goolord/alpha-nvim",
		opts = function(_, dashboard)
			local theme = require("alpha.themes.dashboard")

			theme.section.header.val = {
				"██████╗ ███████╗██╗   ██╗",
				"██╔══██╗██╔════╝██║   ██║",
				"██║  ██║█████╗  ██║   ██║",
				"██║  ██║██╔══╝  ╚██╗ ██╔╝",
				"██████╔╝███████╗ ╚████╔╝ ",
				"╚═════╝ ╚══════╝  ╚═══╝  ",
				"",
				"     Zephyr Development",
			}

			theme.section.buttons.val = {
				theme.button("f", "  Find file", "<cmd>lua LazyVim.pick()()<cr>"),
				theme.button("g", "  Find text", '<cmd>lua LazyVim.pick("live_grep")()<cr>'),
				theme.button("r", "  Recent files", '<cmd>lua LazyVim.pick("oldfiles")()<cr>'),
				theme.button("s", "  Restore session", '<cmd>lua require("persistence").load()<cr>'),
				theme.button("e", "  Edit LazyVim config", "<cmd>lua vim.cmd.edit(vim.fn.stdpath('config') .. '/init.lua')<cr>"),
				theme.button("l", "󰒲  Plugin manager", "<cmd>Lazy<cr>"),
				theme.button("q", "  Quit", "<cmd>qa<cr>"),
			}

			theme.section.footer.val = {
				"LazyVim • clangd • Zephyr",
			}

			theme.opts.layout[1].val = 5

			return theme
		end,
	},
}
