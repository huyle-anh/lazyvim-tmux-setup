-- SPDX-License-Identifier: Apache-2.0
local root = vim.env.DEPENDENCY_TEST_ROOT
local locks = vim.json.decode(table.concat(vim.fn.readfile(root .. '/config/nvim/lazy-lock.json'), '\n'))
for _, setup in ipairs({ false, true }) do
  local captured
  local fake = {
    env = { LAZYVIM_SETUP_LOCK = setup and (root .. '/config/nvim/lazy-lock.json') or nil },
    json = vim.json, uv = { fs_stat = function() return true end },
    fn = { stdpath = function() return '/fake/data' end, readfile = vim.fn.readfile },
    opt = { rtp = { prepend = function() end } },
  }
  local env = setmetatable({ vim = fake, require = function(name)
    assert(name == 'lazy')
    return { setup = function(options) captured = options end }
  end }, { __index = _G })
  local chunk = assert(loadfile(root .. '/config/nvim/lua/config/lazy.lua'))
  setfenv(chunk, env)
  chunk()
  assert(captured.checker.enabled == not setup)
  if setup then
    local found = {}
    for _, entry in ipairs(captured.spec) do
      if entry.commit then
        assert(entry.optional == true)
        assert(locks[entry[1]].commit == entry.commit)
        found[entry[1]] = true
      end
    end
    assert(vim.tbl_count(found) == vim.tbl_count(locks))
  else
    assert(#captured.spec == 2, 'Normal startup must not force setup pins')
  end
end
print('PASS: setup pins every plugin before incremental imports; normal startup unchanged')
local keypress = false
local failure_env = setmetatable({ vim = {
  env = {}, uv = { fs_stat = function() return false end }, v = { shell_error = 1 },
  fn = {
    stdpath = function() return '/fake/data' end,
    system = function() return 'Could not resolve host' end,
    getchar = function() keypress = true end,
  },
  api = { nvim_list_uis = function() return {} end },
} }, { __index = _G })
local failed_bootstrap = assert(loadfile(root .. '/config/nvim/lua/config/lazy.lua'))
setfenv(failed_bootstrap, failure_env)
local ok, message = pcall(failed_bootstrap)
assert(not ok and tostring(message):find('Failed to clone lazy.nvim', 1, true))
assert(not keypress, 'Headless setup waited for a key after clone failure')
print('PASS: headless clone failure does not wait for input')
