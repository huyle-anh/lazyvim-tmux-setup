local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not (vim.uv or vim.loop).fs_stat(lazypath) then
  local lazyrepo = "https://github.com/folke/lazy.nvim.git"
  local out = vim.fn.system({ "git", "clone", "--filter=blob:none", "--branch=stable", lazyrepo, lazypath })
  if vim.v.shell_error ~= 0 then
    if #vim.api.nvim_list_uis() == 0 then
      error("Failed to clone lazy.nvim: " .. out)
    end
    vim.api.nvim_echo({
      { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
      { out, "WarningMsg" },
      { "\nPress any key to exit..." },
    }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
  local checkout = vim.fn.system({ "git", "-C", lazypath, "checkout", "--detach", "85c7ff3711b730b4030d03144f6db6375044ae82" })
  if vim.v.shell_error ~= 0 then
    error("Could not restore pinned lazy.nvim: " .. checkout)
  end
end
vim.opt.rtp:prepend(lazypath)

local spec = {
  { "LazyVim/LazyVim", import = "lazyvim.plugins" },
  { import = "plugins" },
}
-- Keep pins available across the first bootstrap's incremental imports.
if vim.env.LAZYVIM_SETUP_LOCK then
  local lock = vim.json.decode(table.concat(vim.fn.readfile(vim.env.LAZYVIM_SETUP_LOCK), "\n"))
  for name, entry in pairs(lock) do
    spec[#spec + 1] = { name, optional = true, commit = entry.commit }
  end
end

require("lazy").setup({
  spec = spec,
  defaults = {
    -- By default, only LazyVim plugins will be lazy-loaded. Your custom plugins will load during startup.
    -- If you know what you're doing, you can set this to `true` to have all your custom plugins lazy-loaded by default.
    lazy = false,
    -- It's recommended to leave version=false for now, since a lot the plugin that support versioning,
    -- have outdated releases, which may break your Neovim install.
    version = false, -- always use the latest git commit
    -- version = "*", -- try installing the latest stable version for plugins that support semver
  },
  install = { colorscheme = { "tokyonight", "habamax" } },
  checker = {
    enabled = not vim.env.LAZYVIM_SETUP_LOCK, -- check for updates outside setup
    notify = false, -- notify on update
  }, -- automatically check for plugin updates
  performance = {
    rtp = {
      -- disable some rtp plugins
      disabled_plugins = {
        "gzip",
        -- "matchit",
        -- "matchparen",
        -- "netrwPlugin",
        "tarPlugin",
        "tohtml",
        "tutor",
        "zipPlugin",
      },
    },
  },
})
