-- SPDX-License-Identifier: Apache-2.0
local M = {}
local uv = vim.uv

local function warn(message)
  vim.notify(message, vim.log.levels.WARN, { title = "Zephyr build" })
end

local function describe(path, root)
  local db = path .. "/compile_commands.json"
  if vim.fn.filereadable(db) ~= 1 or vim.fn.filereadable(path .. "/zephyr/.config") ~= 1 then
    return
  end
  local metadata = {}
  local ok, lines = pcall(vim.fn.readfile, path .. "/CMakeCache.txt")
  for _, line in ipairs(ok and lines or {}) do
    local key, value = line:match("^([A-Z_]+):%w+=(.+)")
    if key then
      metadata[key] = value
    end
  end
  local app = metadata.APPLICATION_SOURCE_DIR
  local label = vim.fs.relpath(root, path) or path
  local readable, settings = pcall(vim.fn.readfile, path .. "/zephyr/.config")
  for _, line in ipairs(readable and settings or {}) do
    local key, value = line:match('^CONFIG_([A-Z]+)="([^"]+)"$')
    if key == "BOARD" or key == "SOC" then
      metadata[key] = value
    end
    if metadata.SOC and metadata.BOARD then
      break
    end
  end
  for _, key in ipairs({ "BOARD", "SOC" }) do
    if metadata[key] then
      label = label .. "  ·  " .. metadata[key]
    end
  end
  if app then
    label = label .. "  ·  " .. (vim.fs.relpath(root, app) or app)
  end
  return { database = db, label = label }
end

-- Restart only clients using this project. :lsp restart clangd affects other roots too.
local function restart(root)
  for _, client in ipairs(vim.lsp.get_clients({ name = "clangd" })) do
    if client.root_dir and uv.fs_realpath(client.root_dir) == root then
      local buffers = vim.tbl_keys(client.attached_buffers)
      client:stop()
      local id = vim.lsp.start(client.config, {
        attach = false,
        reuse_client = function()
          return false
        end,
      })
      if not id then
        warn("Build selected, but clangd could not restart.")
      else
        for _, buf in ipairs(buffers) do
          if vim.api.nvim_buf_is_loaded(buf) then
            vim.lsp.buf_attach_client(buf, id)
          end
        end
      end
    end
  end
end

function M.select(root, paths, alive)
  local link = root .. "/compile_commands.json"
  local stat = uv.fs_lstat(link)
  if stat and stat.type ~= "link" then
    return warn("Keeping existing file: " .. link .. ". Only symlinks can be switched.")
  end
  local original = uv.fs_readlink(link)
  local current = uv.fs_realpath(link)
  local choices = {}
  for _, path in ipairs(paths) do
    local item = describe(path, root)
    if item and item.database ~= link then
      item.active = current == uv.fs_realpath(item.database)
      choices[#choices + 1] = item
    end
  end
  if #choices == 0 then
    return warn("No Zephyr build with generated Devicetree, .config and compile_commands.json found.")
  end
  vim.ui.select(choices, {
    prompt = "Select Zephyr build (update compile_commands.json symlink)",
    format_item = function(item)
      return (item.active and "* " or "  ") .. item.label
    end,
  }, function(item)
    if not item or not alive() or item.active then
      return
    end
    if
      (uv.fs_lstat(link) and not original)
      or uv.fs_readlink(link) ~= original
      or vim.fn.filereadable(item.database) ~= 1
    then
      return warn("Build selection changed on disk. Run Space z b again.")
    end
    local temp = link .. ".tmp-" .. tostring(uv.hrtime())
    local ok, err = uv.fs_symlink(item.database, temp)
    if not ok then
      return warn(err)
    end
    ok, err = uv.fs_rename(temp, link)
    if not ok then
      uv.fs_unlink(temp)
      return warn(err)
    end
    restart(root)
    vim.notify("Active Zephyr build: " .. item.label)
  end)
end

return M
