return {
  {
    "dlyongemallo/diffview-plus.nvim",
    main = "diffview",
    lazy = true,
    dependencies = { "nvim-mini/mini.icons" },
    cmd = {
      "DiffviewOpen",
      "DiffviewToggle",
      "DiffviewFileHistory",
      "DiffviewClose",
      "DiffviewDiffFiles",
      "DiffviewFocusFiles",
      "DiffviewToggleFiles",
      "DiffviewRefresh",
      "DiffviewLog",
    },
    keys = {
      { "<leader>gv", "<cmd>DiffviewOpen<cr>", desc = "Git Diff View" },
      {
        "<leader>gV",
        function()
          local file = vim.api.nvim_buf_get_name(0)
          if file == "" or vim.bo.buftype ~= "" then
            vim.notify("Open a source file to view its Git history", vim.log.levels.INFO)
            return
          end
          require("diffview").file_history(nil, { "--", file })
        end,
        desc = "Git File History (Diffview)",
      },
      { "<leader>gH", "<cmd>DiffviewFileHistory<cr>", desc = "Git Repository History (Diffview)" },
      { "<leader>gq", "<cmd>DiffviewClose<cr>", desc = "Close Git Diff View" },
    },
    opts = function()
      local actions = require("diffview.actions")
      local navigation = {
        { "n", "]q", actions.select_next_entry, { desc = "Next changed file" } },
        { "n", "[q", actions.select_prev_entry, { desc = "Previous changed file" } },
      }
      return {
        use_icons = true,
        enhanced_diff_hl = true,
        keymaps = {
          view = navigation,
          file_panel = navigation,
          file_history_panel = navigation,
        },
      }
    end,
  },
}
