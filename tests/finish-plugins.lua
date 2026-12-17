-- SPDX-License-Identifier: Apache-2.0
local case = vim.env.DEPENDENCY_TEST_CASE
local installed, attempts, reports, parser_loads = {}, {}, {}, {}
local failure
local mappings = {
  clangd = 'clangd', lua_ls = 'lua-language-server', taplo = 'taplo',
  disabled = 'disabled-package', unmanaged = 'unmanaged-package',
}
local packages = {}
local function package(name)
  packages[name] = packages[name] or {
    is_installed = function() return installed[name] == true end,
    is_installing = function() return false end,
    get_install_path = function() return '/fake/mason/packages/' .. name end,
    install = function()
      attempts[name] = (attempts[name] or 0) + 1
      if not (case == 'failed-lsp' and name == 'lua-language-server') then installed[name] = true end
    end,
  }
  return packages[name]
end
local registry = {
  refresh = function(callback) callback() end,
  get_package = package,
}
local modules = {
  ['mason-registry'] = registry,
  ['mason.settings'] = { current = { install_root_dir = '/fake/mason' } },
  ['mason-lspconfig.mappings'] = { get_mason_map = function() return { lspconfig_to_package = mappings } end },
  ['nvim-treesitter'] = { install = function() return { wait = function() return case ~= 'failed-parser-install' end } end },
  ['nvim-treesitter.config'] = { get_install_dir = function() return '/fake/parser' end },
}
local now = 0
local fake = {
  tbl_keys = vim.tbl_keys, tbl_map = vim.tbl_map, fs = vim.fs, json = vim.json,
  env = { LAZYVIM_SETUP_REPORT = '/fake/report.json' },
  wait = function(_, callback) return callback() end,
  uv = { now = function() now = now + 2000; return now end },
  fn = {
    filereadable = function(path)
      return case == 'missing-parser' and path == '/fake/parser/c.so' and 0 or 1
    end,
    executable = function(path)
      return case == 'missing-link' and path == '/fake/mason/bin/clangd' and 0 or 1
    end,
    readfile = function(path)
      local name = assert(path:match('/packages/([^/]+)/'))
      return { vim.json.encode({ links = { bin = { [name] = 'binary' } } }) }
    end,
    writefile = function(lines) reports = vim.json.decode(lines[1]); return 0 end,
  },
  treesitter = { language = { add = function(name)
    assert(case ~= 'bad-parser-abi', 'Parser ABI mismatch')
    parser_loads[#parser_loads + 1] = name
  end } },
  api = { nvim_err_writeln = function(message) failure = message end },
  cmd = function(command) assert(command == 'cquit 1') end,
}
local env = setmetatable({
  vim = fake,
  require = function(name) return assert(modules[name], 'Unexpected module: ' .. name) end,
  LazyVim = { opts = function(name)
    if name == 'mason.nvim' then return { ensure_installed = { 'stylua', 'clangd' } } end
    if name == 'mason-lspconfig.nvim' then return { ensure_installed = { 'taplo' } } end
    if name == 'nvim-treesitter' then return { ensure_installed = { 'c' } } end
    assert(name == 'nvim-lspconfig')
    return { servers = { ['*'] = {}, clangd = {}, lua_ls = {},
      disabled = { enabled = false }, unmanaged = { mason = false }, native = {}, skipped = false } }
  end },
}, { __index = _G })
local chunk = assert(loadfile(vim.env.DEPENDENCY_TEST_ROOT .. '/scripts/finish-plugins.lua'))
setfenv(chunk, env)
chunk()
assert(attempts.clangd == 1 and attempts['lua-language-server'] == 1 and attempts.taplo == 1)
assert(not attempts['disabled-package'] and not attempts['unmanaged-package'])
if case == 'success' then
  assert(not failure, failure)
  assert(#reports.packages == 4 and #reports.parsers == 1)
  assert(#parser_loads == 1)
else
  assert(failure, 'Setup incorrectly succeeded: ' .. case)
  assert(not reports.version, 'Failed setup produced a success report')
end
print('PASS: ' .. case)
