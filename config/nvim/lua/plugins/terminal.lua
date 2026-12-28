-- Keep editor keys inside the terminal rather than changing the outer mode.
local fullscreen = setmetatable({}, { __mode = "k" })
local undocked = setmetatable({}, { __mode = "k" })
local fields = {
  "position", "relative", "win", "width", "height", "row", "col", "anchor", "border",
  "min_width", "max_width", "min_height", "max_height",
}

local function copy_geometry(source, target)
  for _, field in ipairs(fields) do
    target[field] = vim.deepcopy(source[field])
  end
end

-- Snacks calls on_buf before each show, including when reusing a hidden job.
local function place_terminal(win)
  local opts = win.opts
  local saved = undocked[win]
  if fullscreen[win] or (not saved and not opts.dock_callgraph) then
    return
  end
  local tree = opts.dock_callgraph and package.loaded["callgraph-tree"]
  local graph = tree and tree.get()
  if graph and vim.api.nvim_win_get_height(graph.win) >= 2 * math.max(1, vim.o.winminheight) + 1 then
    if not saved then
      undocked[win] = {}
      copy_geometry(opts, undocked[win])
    end
    if opts.win ~= graph.win then
      opts.height = 0.5
    end
    opts.position, opts.relative, opts.win = "bottom", "win", graph.win
    opts.border = "none"
  elseif saved then
    copy_geometry(saved, opts)
    undocked[win] = nil
  end
end

local function toggle_fullscreen(win)
  if not win:valid() then
    return
  end
  local floating = win:is_floating()
  local previous = fullscreen[win]
  if previous then
    copy_geometry(previous, win.opts)
    win.opts.wo.winbar = previous.winbar
    fullscreen[win] = nil
  else
    previous = { winbar = vim.wo[win.win].winbar }
    copy_geometry(win.opts, previous)
    local config = vim.api.nvim_win_get_config(win.win)
    previous.width = config.width
    previous.height = config.height
    if floating then
      previous.row, previous.col = config.row, config.col
      previous.anchor = config.anchor
    end
    fullscreen[win] = previous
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

local function term_nav(dir)
  return function(win)
    if win:is_floating() or vim.fn.winnr(dir) == vim.fn.winnr() then
      return "<C-" .. dir .. ">"
    end
    vim.schedule(function()
      vim.cmd.wincmd(dir)
    end)
  end
end

return {
  {
    "folke/snacks.nvim",
    opts = {
      terminal = {
        win = {
          on_buf = place_terminal,
          keys = {
            term_normal = false,
            nav_h = { "<C-h>", term_nav("h"), desc = "Go to Left Window", expr = true, mode = "t" },
            nav_j = { "<C-j>", term_nav("j"), desc = "Go to Lower Window", expr = true, mode = "t" },
            nav_k = { "<C-k>", term_nav("k"), desc = "Go to Upper Window", expr = true, mode = "t" },
            nav_l = { "<C-l>", term_nav("l"), desc = "Go to Right Window", expr = true, mode = "t" },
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
