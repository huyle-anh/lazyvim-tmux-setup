return {
	{
		"CopilotC-Nvim/CopilotChat.nvim",
		opts = {
			model = "claude-sonnet-5.5",
			language = "Vietnamese",
			insert_at_end = true,
			window = {
				layout = "vertical",
				width = 0.42,
				height = 0.85,
				relative = "editor",
				border = "rounded",
			},
		},
		init = function()
			vim.api.nvim_create_autocmd("BufEnter", {
				group = vim.api.nvim_create_augroup("CopilotChatWindow", { clear = true }),
				pattern = "copilot-chat",
				callback = function()
					vim.opt_local.list = false
				end,
			})
		end,
		keys = {
			{
				"<leader>af",
				function()
					local chat = require("CopilotChat")
					local window = chat.config.window
					local floating = window.layout ~= "float"

					window.layout = floating and "float" or "vertical"
					window.width = floating and 0.85 or 0.42
					chat.open()
				end,
				desc = "Switch Chat Layout (CopilotChat)",
				mode = { "n", "x" },
			},
			{
				"<leader>as",
				"<cmd>CopilotChatStop<cr>",
				desc = "Stop Response (CopilotChat)",
				mode = { "n", "x" },
			},
		},
	},
}
