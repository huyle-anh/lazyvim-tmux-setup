return {
	{
		"goolord/alpha-nvim",
		opts = function(_, dashboard)
			local theme = require("alpha.themes.dashboard")

			local header = {
				"██╗  ██╗ ██╗   ██╗ ██╗   ██╗ ██╗      ███████╗",
				"██║  ██║ ██║   ██║ ╚██╗ ██╔╝ ██║      ██╔════╝",
				"███████║ ██║   ██║  ╚████╔╝  ██║      █████╗  ",
				"██╔══██║ ██║   ██║   ╚██╔╝   ██║      ██╔══╝  ",
				"██║  ██║ ╚██████╔╝    ██║    ███████╗ ███████╗",
				"╚═╝  ╚═╝  ╚═════╝     ╚═╝    ╚══════╝ ╚══════╝",
				"",
				"Embedded Systems Engineer",
				" Embedded Linux · Board Bring-up · Firmware",
				"Zephyr · NuttX · FreeRTOS",
			}
			local width = 0
			for _, line in ipairs(header) do
				width = math.max(width, vim.fn.strdisplaywidth(line))
			end
			for index, line in ipairs(header) do
				local padding = math.floor((width - vim.fn.strdisplaywidth(line)) / 2)
				header[index] = string.rep(" ", padding) .. line
			end
			theme.section.header.val = header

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
				"LazyVim · Embedded Systems",
			}

			theme.opts.layout[1].val = 3

			return theme
		end,
	},
}
