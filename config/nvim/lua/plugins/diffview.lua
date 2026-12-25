local function set_diffview_highlights()
  -- Background-only highlights preserve syntax colors in the code panes.
  local hl = vim.api.nvim_set_hl
  hl(0, "DiffviewDiffAdd", { bg = "#203B34" })
  hl(0, "DiffviewDiffAddAsDelete", { bg = "#402832" })
  hl(0, "DiffviewDiffChange", { bg = "#24344F" })
  hl(0, "DiffviewDiffText", { bg = "#385783" })
  hl(0, "DiffviewDiffDeleteDim", { bg = "#16161E" })
  hl(0, "DiffviewDiffDelete", { link = "DiffviewDiffDeleteDim" })
  hl(0, "DiffviewWinSeparator", { fg = "#414868" })
end

local function panel_config()
  local view = require("diffview.lib").get_current_view()
  local layout = view and view.cur_layout
  if layout and layout.name == "diff4_mixed" and vim.api.nvim_win_is_valid(layout.b.id or -1) then
    return { relative = "win", win = layout.b.id, position = "left", width = 25, win_opts = { winfixheight = false } }
  end
  return { position = "left", width = 35 }
end

-- Diffview opens FILES before it knows which file layout will be used.
-- Move that existing window only when switching between layouts.
local function attach_panel(view)
  if not view.panel or view.panel.bufname ~= "DiffviewFilePanel" then
    return
  end
  view.emitter:on("file_open_post", function()
    if not view.panel:is_open() or view.tabpage ~= vim.api.nvim_get_current_tabpage() then
      return
    end
    local panel = view.panel.winid
    local config = panel_config()
    local top = view.cur_layout.a or view.cur_layout.b
    local below = vim.api.nvim_win_get_position(panel)[1] > vim.api.nvim_win_get_position(top.id)[1]
    if below == (config.win ~= nil) then
      return
    end
    vim.api.nvim_win_set_config(panel, { split = "left", win = config.win or -1 })
    vim.wo[panel].winfixheight = not config.win
    vim.api.nvim_win_set_width(panel, config.width)
    vim.cmd("wincmd =")
  end)
end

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
        "<leader>gm",
        function()
          require("diffview-request").open()
        end,
        desc = "Compare GitHub PR or GitLab MR",
      },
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
        { "n", "<leader>b", false },
        { "n", "<leader>h", actions.toggle_files, { desc = "Toggle file panel" } },
        { "n", "]q", actions.select_next_entry, { desc = "Next changed file" } },
        { "n", "[q", actions.select_prev_entry, { desc = "Previous changed file" } },
      }
      return {
        use_icons = true,
        enhanced_diff_hl = true,
        view = {
          merge_tool = { layout = "diff4_mixed" },
          cycle_layouts = { merge_tool = { "diff4_mixed" } },
        },
        file_panel = { win_config = panel_config },
        hooks = {
          view_post_layout = attach_panel,
          diff_buf_win_enter = function()
            -- Reserve only the digits and a space in narrow diff panes.
            vim.opt_local.statuscolumn = ""
            vim.opt_local.signcolumn = "no"
            vim.opt_local.foldcolumn = "0"
            vim.opt_local.numberwidth = 2
            local fill = vim.opt.fillchars:get()
            fill.diff = " "
            vim.opt_local.fillchars = fill
            vim.opt_local.winhighlight:append({
              WinSeparator = "DiffviewWinSeparator",
              DiffTextAdd = "DiffviewDiffText",
            })
          end,
        },
        keymaps = {
          view = navigation,
          file_panel = navigation,
          file_history_panel = navigation,
        },
      }
    end,
    config = function(_, opts)
      require("diffview").setup(opts)
      set_diffview_highlights()
      vim.api.nvim_create_autocmd("ColorScheme", {
        group = vim.api.nvim_create_augroup("DiffviewPalette", { clear = true }),
        callback = set_diffview_highlights,
      })
    end,
  },
}
