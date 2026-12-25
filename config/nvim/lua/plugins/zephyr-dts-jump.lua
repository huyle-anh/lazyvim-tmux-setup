return {
  {
    "nvim-lua/plenary.nvim",
    init = function()
      vim.api.nvim_create_user_command("ZephyrDtsRefresh", function()
        require("zephyr-devicetree").refresh()
      end, { desc = "Clear Zephyr Devicetree caches and forget selected builds" })
    end,
    keys = {
      {
        "<leader>dt",
        function()
          require("zephyr-devicetree").jump()
        end,
        desc = "Jump to Zephyr Devicetree node/property",
      },
      {
        "<leader>zb",
        function()
          require("zephyr-devicetree").select_build()
        end,
        desc = "Select Zephyr build",
      },
    },
  },
}
