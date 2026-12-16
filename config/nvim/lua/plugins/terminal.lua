-- Keep editor keys inside the terminal rather than changing the outer mode.
local geometry = setmetatable({}, { __mode = "k" })
local fields = {
  "position", "relative", "win", "width", "height", "row", "col", "anchor", "border",
  "min_width", "max_width", "min_height", "max_height",
}

local function toggle_fullscreen(win)
  if not win:valid() then
    return
  end
  local floating = win:is_floating()
  local previous = geometry[win]
  if previous then
    for _, field in ipairs(fields) do
      win.opts[field] = previous[field]
    end
    win.opts.wo.winbar = previous.winbar
    geometry[win] = nil
  else
    previous = { winbar = vim.wo[win.win].winbar }
    for _, field in ipairs(fields) do
      previous[field] = vim.deepcopy(win.opts[field])
    end
    local config = vim.api.nvim_win_get_config(win.win)
    previous.width = config.width
    previous.height = config.height
    if floating then
      previous.row, previous.col = config.row, config.col
      previous.anchor = config.anchor
    end
    geometry[win] = previous
    win.opts.position = "float"
    win.opts.relative = "editor"
    win.opts.win = nil
    win.opts.width, win.opts.height = 0, 0
    win.opts.row, win.opts.col = 0, 0
    win.opts.anchor = "NW"
    win.opts.border = "none"
    win.opts.min_width, win.opts.max_width = nil, nil
    win.opts.min_height, win.opts.max_height = nil, nil
    win.opts.wo.winbar = ""
  end
  if floating and win.opts.position == "float" then
    win:update()
  else
    -- Changing between a split and a float keeps the terminal buffer and job.
    win:hide()
    win:show()
  end
end

return {
  {
    "folke/snacks.nvim",
    opts = {
      terminal = {
        win = {
          keys = {
            term_normal = false,
            fullscreen = {
              "<F6>",
              toggle_fullscreen,
              mode = { "n", "t" },
              desc = "Toggle terminal fullscreen",
            },
          },
        },
      },
    },
  },
}
