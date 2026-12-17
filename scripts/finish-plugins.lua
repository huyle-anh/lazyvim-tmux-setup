-- SPDX-License-Identifier: Apache-2.0
-- Keep headless setup alive until background tool/parser installation completes.
local success, message = pcall(function()
  local registry = require("mason-registry")
  local ready = false
  registry.refresh(function() ready = true end)
  assert(vim.wait(120000, function() return ready end, 100), "Mason registry refresh timed out")

  local requested = {}
  for _, name in ipairs(LazyVim.opts("mason.nvim").ensure_installed or {}) do
    requested[name] = true
  end
  local mappings = require("mason-lspconfig.mappings").get_mason_map().lspconfig_to_package
  local servers = LazyVim.opts("nvim-lspconfig").servers or {}
  for name, options in pairs(servers) do
    if name ~= "*" and options ~= false then
      options = type(options) == "table" and options or {}
      if options.enabled ~= false and options.mason ~= false and mappings[name] then
        requested[mappings[name]] = true
      end
    end
  end
  for _, name in ipairs(LazyVim.opts("mason-lspconfig.nvim").ensure_installed or {}) do
    assert(mappings[name], "No Mason package for language server: " .. name)
    requested[mappings[name]] = true
  end
  local wanted = vim.tbl_keys(requested)
  table.sort(wanted)
  for _, name in ipairs(wanted) do
    local package = registry.get_package(name)
    if not package:is_installed() and not package:is_installing() then
      package:install()
    end
  end
  local packages = vim.tbl_map(function(name) return registry.get_package(name) end, wanted)
  local settled
  assert(vim.wait(240000, function()
    for _, package in ipairs(packages) do
      if package:is_installing() then
        settled = nil
        return false
      end
    end
    settled = settled or vim.uv.now()
    return vim.uv.now() - settled >= 1000
  end, 100), "Mason package installation timed out")
  local report = { version = 1, packages = {}, parsers = {} }
  local mason_root = require("mason.settings").current.install_root_dir
  for _, name in ipairs(wanted) do
    local package = registry.get_package(name)
    assert(package:is_installed(), "Mason package failed: " .. name)
    local receipt_path = vim.fs.joinpath(package:get_install_path(), "mason-receipt.json")
    assert(vim.fn.filereadable(receipt_path) == 1, "Mason receipt missing: " .. name)
    local receipt = vim.json.decode(table.concat(vim.fn.readfile(receipt_path), "\n"))
    local binaries = {}
    for binary in pairs((receipt.links or {}).bin or {}) do
      local path = vim.fs.joinpath(mason_root, "bin", binary)
      assert(vim.fn.executable(path) == 1, "Mason executable missing: " .. path)
      binaries[#binaries + 1] = path
    end
    table.sort(binaries)
    assert(#binaries > 0, "Mason package has no executable links: " .. name)
    report.packages[#report.packages + 1] = { name = name, receipt = receipt_path, binaries = binaries }
  end

  local parsers = LazyVim.opts("nvim-treesitter").ensure_installed or {}
  if #parsers > 0 then
    assert(require("nvim-treesitter").install(parsers):wait(240000), "Tree-sitter parser installation failed")
    for _, name in ipairs(parsers) do
      local path = vim.fs.joinpath(require("nvim-treesitter.config").get_install_dir("parser"), name .. ".so")
      assert(vim.fn.filereadable(path) == 1, "Tree-sitter parser missing: " .. name)
      vim.treesitter.language.add(name, { path = path })
      report.parsers[#report.parsers + 1] = { name = name, path = path }
    end
  end
  if vim.env.LAZYVIM_SETUP_REPORT then
    assert(vim.fn.writefile({ vim.json.encode(report) }, vim.env.LAZYVIM_SETUP_REPORT) == 0,
      "Could not write dependency report")
  end
end)
if not success then
  vim.api.nvim_err_writeln("Setup dependency installation failed: " .. tostring(message))
  vim.cmd("cquit 1")
end
