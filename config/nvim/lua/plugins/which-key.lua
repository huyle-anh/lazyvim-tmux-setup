return {
  {
    "folke/which-key.nvim",
    opts = {
      spec = {
        { "<leader>g", group = "Git & Diffview", mode = { "n", "x" } },
        { "<leader>t", group = "terminal" },
        { "<leader>z", group = "Zephyr" },
        -- Empty groups are hidden outside buffers with matching keys.
        { "<leader>r", group = "review", mode = { "n", "x" } },
      },
    },
  },
}
