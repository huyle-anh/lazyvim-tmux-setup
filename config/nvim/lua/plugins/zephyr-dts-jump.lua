local function jump()
  require("zephyr-devicetree").jump()
end

return {
  {
    "nvim-lua/plenary.nvim",
    init = function()
      vim.api.nvim_create_user_command("ZephyrDtsRefresh", function()
        require("zephyr-devicetree").refresh()
      end, { desc = "Clear Zephyr Devicetree caches and forget selected builds" })
    end,
    keys = function(_, keys)
      table.insert(keys, { "<leader>zd", jump, desc = "Jump to Devicetree node or property" })
      if not LazyVim.has("nvim-dap") then
        table.insert(keys, { "<leader>dt", jump, desc = "Jump to Zephyr Devicetree (alias)" })
      end
      table.insert(keys, {
        "<leader>zb",
        function()
          require("zephyr-devicetree").select_build()
        end,
        desc = "Select Zephyr build",
      })
    end,
  },
}
