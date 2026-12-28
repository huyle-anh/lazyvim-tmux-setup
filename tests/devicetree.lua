-- SPDX-License-Identifier: Apache-2.0
local root, repo, case = vim.env.DTS_TEST_ROOT, vim.env.DTS_TEST_REPO, vim.env.DTS_TEST_CASE
vim.opt.rtp:prepend(repo .. "/config/nvim")
vim.o.swapfile, vim.o.hidden, vim.o.autoread = false, true, true
local M
if case ~= "startup" then
  M = require("zephyr-devicetree")
end
local messages, menus = {}, {}
vim.notify = function(message)
  messages[#messages + 1] = message
end
vim.ui.select = function(items, opts, callback)
  menus[#menus + 1] = { items = items, prompt = opts.prompt }
  callback(items[1])
end

local function write(path, lines)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  vim.fn.writefile(lines, path)
end

local function project(name)
  local path = root .. "/" .. name
  write(path .. "/.git", { "test marker" })
  return path
end

local function build(project_path, name, extra)
  local path = project_path .. "/" .. name
  local dts = {
    "/ {",
    "  soc {",
    "    uart0: serial@1000 {",
    "      current-speed = <115200>;",
    '      status = "okay";',
    "    };",
    "    uart1: serial@2000 {",
    "      current-speed = <9600>;",
    "    };",
    "  };",
    "};",
  }
  if extra then
    table.insert(dts, 1, "// rebuilt: additional source line")
  end
  write(path .. "/zephyr/zephyr.dts", dts)
  write(path .. "/zephyr/include/generated/zephyr/devicetree_generated.h", {
    "#define DT_N_NODELABEL_uart0 DT_N_S_soc_S_serial_1000",
    "#define DT_N_ALIAS_console DT_N_S_soc_S_serial_1000",
    "#define DT_CHOSEN_zephyr_console DT_N_S_soc_S_serial_1000",
    '#define DT_N_S_soc_S_serial_1000_PATH "/soc/serial@1000"',
    '#define DT_N_S_soc_S_serial_2000_PATH "/soc/serial@2000"',
    "#define DT_N_INST_0_vendor_device DT_N_S_soc_S_serial_1000",
    "#define DT_N_INST_1_vendor_device DT_N_S_soc_S_serial_2000",
    "#define DT_N_S_soc_S_serial_1000_STATUS_okay 1",
    "#define DT_N_S_soc_S_serial_2000_STATUS_okay 1",
  })
  return path, path .. "/zephyr/zephyr.dts", path .. "/zephyr/include/generated/zephyr/devicetree_generated.h"
end

local function source(path, expression)
  local file = path .. "/driver's 測試.c"
  write(file, { "#define DT_DRV_COMPAT vendor_device", "static int x = " .. expression .. ";" })
  vim.cmd.edit(vim.fn.fnameescape(file))
  vim.api.nvim_win_set_cursor(0, { 2, 18 })
  return file
end

local function reopen(file, row, col)
  vim.cmd.edit(vim.fn.fnameescape(file))
  vim.api.nvim_win_set_cursor(0, { row or 2, col or 18 })
end

local function at(file, line)
  return vim.api.nvim_buf_get_name(0) == file and (not line or vim.api.nvim_win_get_cursor(0)[1] == line)
end

local function wait_for(predicate)
  assert(vim.wait(5000, predicate, 5), "Timed out: " .. vim.inspect({ messages = messages, menus = menus }))
end

local function generated()
  local p = project("app with spaces")
  local b, dts = build(p, "out/debug's 測試")
  vim.g.zephyr_build_dir = "out/debug's 測試"
  for _, item in ipairs({
    { "DT_NODELABEL(uart0)", 3 },
    { "DT_ALIAS(console)", 3 },
    { "DT_CHOSEN(zephyr_console)", 3 },
    { "DT_PATH(soc, serial_1000)", 3 },
    { "DT_DRV_INST(0)", 3 },
    { "DT_INST(1, vendor_device)", 7 },
    { "DT_PROP(DT_NODELABEL(uart0), current_speed)", 4 },
    { "DT_INST_PROP(0, current_speed)", 4 },
    { "DT_N_S_soc_S_serial_1000", 3 },
  }) do
    source(p, item[1])
    M.jump()
    assert(
      at(dts, item[2]),
      item[1] .. ": " .. vim.inspect({ vim.api.nvim_buf_get_name(0), vim.api.nvim_win_get_cursor(0), messages })
    )
  end
  -- The property expression must win over a nested node macro on another line.
  local file = p .. "/multiline.c"
  write(file, {
    "#define DT_DRV_COMPAT vendor_device",
    "static int x = DT_PROP(",
    "  DT_NODELABEL(uart0),",
    "  current_speed);",
    "// DT_NODELABEL(ignored) {",
    'const char *text = "DT_NODELABEL(ignored) }";',
  })
  reopen(file, 3, 8)
  M.jump()
  assert(at(dts, 4), "Lost enclosing multiline property")
  -- Comments, escaped quotes, character constants, division and UTF-8 must
  -- preserve offsets while hiding macro lookalikes and quoted braces.
  write(file, {
    'const char *a = "\\" DT_NODELABEL(ignored) { 測試";',
    "char quote = '\\''; /* DT_NODELABEL(ignored) } */",
    "// DT_NODELABEL(ignored)",
    "static int x = 4 / 2 + DT_PROP(DT_NODELABEL(uart0), current_speed);",
  })
  vim.cmd("edit! " .. vim.fn.fnameescape(file))
  vim.api.nvim_win_set_cursor(0, { 4, 48 })
  M.jump()
  assert(at(dts, 4), "Masked text changed byte offsets or exposed quoted/commented macros")
  -- Existing compile database links retain their fast path.
  vim.g.zephyr_build_dir = nil
  write(b .. "/compile_commands.json", { "[]" })
  assert(vim.uv.fs_symlink(b .. "/compile_commands.json", p .. "/compile_commands.json"))
  source(p, "DT_NODELABEL(uart0)")
  M.jump()
  assert(at(dts, 3))
  -- Child and variable instance expressions keep their existing behavior.
  vim.g.zephyr_build_dir = b
  write(dts, {
    "/ {",
    "  soc {",
    "    serial@1000 {",
    "      channel@0 {",
    "        current-speed = <115200>;",
    "      };",
    "    };",
    "  };",
    "};",
  })
  vim.fn.writefile(
    { '#define DT_N_S_soc_S_serial_1000_S_channel_0_PATH "/soc/serial@1000/channel@0"' },
    b .. "/zephyr/include/generated/zephyr/devicetree_generated.h",
    "a"
  )
  source(p, "DT_PROP(DT_INST_CHILD(0, channel_0), current_speed)")
  M.jump()
  assert(at(dts, 5))
  source(p, "DT_DRV_INST(n)")
  local previous_menu = #menus
  M.jump()
  assert(at(dts, 3) and #menus == previous_menu + 1)
end

local function cache()
  local p = project("cache-app")
  local b, dts, header = build(p, "another-build-name")
  vim.g.zephyr_build_dir = b
  local file = source(p, "DT_PROP(DT_NODELABEL(uart0), current_speed)")
  vim.cmd.edit(vim.fn.fnameescape(dts .. "i"))
  vim.api.nvim_buf_set_lines(0, 0, -1, false, { "/ {", "};" })
  assert(M.loaded_buf(dts) == nil, "Unloaded DTS matched a sibling buffer")
  reopen(file)
  local readfile, reads = vim.fn.readfile, {}
  vim.fn.readfile = function(path, ...)
    reads[path] = (reads[path] or 0) + 1
    return readfile(path, ...)
  end
  M.jump()
  assert(at(dts, 4))
  local header_reads, dts_reads = reads[header], reads[dts]
  reopen(file)
  M.jump()
  assert(at(dts, 4))
  assert(reads[header] == header_reads and reads[dts] == dts_reads, "Warm jump re-read generated files")
  -- A header-only change must invalidate the node resolution as well.
  write(header, {
    "#define DT_N_NODELABEL_uart0 DT_N_S_soc_S_serial_2000",
    '#define DT_N_S_soc_S_serial_2000_PATH "/soc/serial@2000"',
  })
  reopen(file)
  M.jump()
  assert(at(dts, 8), "Header-only change did not invalidate the cache")
  build(p, "another-build-name", true)
  reopen(file)
  M.jump()
  assert(at(dts, 5), "Rebuild kept old cached line numbers")
  assert(reads[header] > header_reads and reads[dts] > dts_reads)
  assert(vim.api.nvim_get_current_line():find("current%-speed"), "Loaded buffer was not refreshed")
  -- Unsaved DTS changes must be indexed without being discarded.
  vim.api.nvim_buf_set_lines(0, 0, 0, false, { "// unsaved" })
  reopen(file)
  M.jump()
  assert(at(dts, 6) and vim.bo.modified, "Unsaved DTS buffer was overwritten or ignored")
  -- changedtick must invalidate cached C expressions too.
  reopen(file)
  vim.api.nvim_buf_set_lines(0, 1, 2, false, { "static int x = DT_INST(1, vendor_device);" })
  M.jump()
  assert(at(dts, 9), "Edited C buffer reused an old expression")
  local p2 = project("second-app")
  local b2, dts2 = build(p2, "another-build-name")
  vim.g.zephyr_build_dir = b2
  source(p2, "DT_NODELABEL(uart0)")
  M.jump()
  assert(at(dts2, 3), "Cache crossed project/build boundaries")
  vim.fn.readfile = readfile
end

local function discovery()
  local p = project("discovery-app")
  local _, first = build(p, "ignored-build")
  build(p, "out/custom-target")
  write(p .. "/.gitignore", { "ignored-build/", "out/" })
  local file = source(p, "DT_NODELABEL(uart0)")
  local system, calls = vim.system, 0
  vim.system = function(...)
    calls = calls + 1
    return system(...)
  end
  M.jump()
  assert(at(file), "Discovery did not return asynchronously")
  wait_for(function()
    return at(first)
  end)
  assert(#menus == 1 and #menus[1].items == 2)
  local initial_calls = calls
  reopen(file)
  M.jump()
  assert(at(first) and calls == initial_calls and #menus == 1, "Selected build was not reused")
  M.refresh()
  reopen(file)
  M.jump()
  wait_for(function()
    return #menus == 2
  end)
  assert(calls > initial_calls)
  -- Deleted builds must not remain selected.
  vim.fn.delete(p .. "/ignored-build", "rf")
  reopen(file)
  M.jump()
  assert(at(p .. "/out/custom-target/zephyr/zephyr.dts"))
  -- A negative discovery result must not permanently hide a later build.
  local empty = project("initially-empty")
  local empty_file = source(empty, "DT_NODELABEL(uart0)")
  write(empty .. "/board.overlay", { '&uart0 { status = "okay"; };' })
  vim.ui.select = function(_, _, callback)
    callback(nil)
  end
  local complete = false
  vim.ui.select = function(_, _, callback)
    complete = true
    callback(nil)
  end
  M.jump()
  wait_for(function()
    return complete
  end)
  local _, new_dts = build(empty, "brand-new-build")
  vim.wait(2050, function()
    return false
  end, 20)
  reopen(empty_file)
  M.jump()
  wait_for(function()
    return at(new_dts)
  end)
  vim.system = system
end

local function source_only()
  local p = project("source-app")
  local board = p .. "/board's 測試.dts"
  write(board, {
    "/ {",
    "  aliases {",
    "    console = &uart0;",
    "  };",
    "  chosen {",
    "    zephyr,console = &uart0;",
    "  };",
    "  soc {",
    "    uart0: serial@1000 {",
    '      compatible = "vendor,device";',
    "    };",
    "  };",
    "};",
  })
  local overlay = p .. "/app.overlay"
  write(overlay, { "&uart0 {", "  current-speed = <9600>;", "};" })
  local selected
  vim.ui.select = function(items, opts, callback)
    assert(opts.prompt:find("Source candidates", 1, true))
    assert(#items > 0)
    assert(type(opts.format_item(items[1])) == "string")
    selected = items
    callback(items[1])
  end
  local file = source(p, "DT_NODELABEL(uart0)")
  M.jump()
  wait_for(function()
    return selected ~= nil
  end)
  assert(#selected == 2, vim.inspect(selected))
  assert(not at(file))
  for _, expression in ipairs({
    "DT_DRV_INST(0)",
    "DT_PATH(soc, serial_1000)",
    "DT_ALIAS(console)",
    "DT_CHOSEN(zephyr_console)",
    "DT_PATH()",
  }) do
    selected = nil
    source(p, expression)
    M.jump()
    wait_for(function()
      return selected ~= nil
    end)
    assert(selected[1].path == board)
  end
  -- Zephyr source can live outside the application Git repository.
  local base = root .. "/zephyr-tree"
  write(base .. "/dts/vendor/soc.dtsi", { "uart9: serial@9000 {", "};" })
  vim.env.ZEPHYR_BASE = base
  selected = nil
  source(p, "DT_NODELABEL(uart9)")
  M.jump()
  wait_for(function()
    return selected ~= nil
  end)
  assert(selected[1].path == base .. "/dts/vendor/soc.dtsi")
  -- A compile database link with no generated DTS still permits source lookup.
  write(p .. "/out/compile_commands.json", { "[]" })
  assert(vim.uv.fs_symlink(p .. "/out/compile_commands.json", p .. "/compile_commands.json"))
  selected = nil
  source(p, "DT_NODELABEL(uart0)")
  M.jump()
  wait_for(function()
    return selected ~= nil
  end)
end

local function stale()
  local p = project("stale-app")
  local _, dts = build(p, "out")
  local file = source(p, "DT_NODELABEL(uart0)")
  local system, pending = vim.system, {}
  vim.system = function(command, _, callback)
    local job = { callback = callback, command = command, killed = false }
    job.kill = function()
      job.killed = true
    end
    pending[#pending + 1] = job
    return job
  end
  local function finish(job)
    job.callback({ code = 0, stdout = dts .. "\0", stderr = "" })
    vim.wait(25, function()
      return false
    end, 1)
  end
  M.jump()
  vim.api.nvim_win_set_cursor(0, { 1, 0 })
  finish(pending[1])
  assert(at(file), "Old discovery jumped after moving the cursor")
  reopen(file)
  M.jump()
  vim.cmd.vsplit()
  finish(pending[2])
  assert(at(file), "Old discovery jumped into another window")
  vim.cmd.close()
  reopen(file)
  M.jump()
  M.jump()
  assert(pending[3].killed, "Previous search was not cancelled")
  finish(pending[3])
  assert(at(file), "Out-of-order result stole focus")
  finish(pending[4])
  assert(at(dts, 3), "Current request did not navigate")
  M.refresh()
  reopen(file)
  M.jump()
  local failure = pending[#pending]
  failure.callback({ code = 2, stdout = "", stderr = "test scanner failure" })
  wait_for(function()
    return messages[#messages]:find("test scanner failure", 1, true) ~= nil
  end)
  assert(at(file))
  -- A rebuild during an instance menu must not use the old header/index.
  vim.system = system
  vim.g.zephyr_build_dir = p .. "/out"
  source(p, "DT_DRV_INST(n)")
  vim.ui.select = function(items, _, callback)
    build(p, "out", true)
    callback(items[1])
  end
  M.jump()
  assert(at(file) and messages[#messages]:find("Build data changed", 1, true))
  vim.system = system
end

local function selector()
  local dir = project("select")
  local first = build(dir, "custom build")
  local second, dts = build(dir, ".ignored")
  local db = dir .. "/compile_commands.json"
  for _, path in ipairs({ first, second }) do
    write(path .. "/compile_commands.json", { "[]" })
    write(path .. "/zephyr/.config", { "CONFIG_TEST=y" })
    write(path .. "/CMakeCache.txt", { "BOARD:STRING=demo_board", "APPLICATION_SOURCE_DIR:PATH=" .. dir .. "/demo" })
  end
  local file = source(dir, "DT_NODELABEL(uart0)")
  assert(vim.uv.fs_symlink(first .. "/compile_commands.json", db))
  local chosen
  vim.ui.select = function(items, opts, callback)
    assert(#items == 2)
    assert(opts.format_item(items[1]):find("demo_board", 1, true))
    chosen = function(i)
      callback(items[i])
    end
  end
  local function pick()
    chosen = nil
    M.select_build()
    assert(vim.wait(3000, function()
      return chosen ~= nil
    end))
  end
  pick()
  chosen(nil)
  assert(vim.uv.fs_realpath(db) == first .. "/compile_commands.json")
  pick()
  chosen(1)
  assert(vim.uv.fs_realpath(db) == second .. "/compile_commands.json", vim.inspect(messages))
  M.jump()
  assert(vim.wait(2000, function()
    return at(dts)
  end))
  reopen(file)
  pick()
  vim.uv.fs_unlink(db)
  write(db, { "keep" })
  chosen(2)
  assert(vim.fn.readfile(db)[1] == "keep", "Replaced a regular compilation database")
end

local function startup()
  local spec = dofile(repo .. "/config/nvim/lua/plugins/zephyr-dts-jump.lua")
  spec[1].init()
  local function mappings(dap)
    LazyVim = {
      has = function(plugin)
        return plugin == "nvim-dap" and dap
      end,
    }
    local keys = {}
    spec[1].keys(nil, keys)
    local result = {}
    for _, key in ipairs(keys) do
      result[key[1]] = key[2]
    end
    return result
  end
  local plain, debug = mappings(false), mappings(true)
  assert(plain["<leader>zd"] and plain["<leader>zd"] == plain["<leader>dt"])
  assert(debug["<leader>zd"] and debug["<leader>zb"] and not debug["<leader>dt"])
  assert(vim.fn.exists(":ZephyrDtsRefresh") == 2)
  assert(not package.loaded["zephyr-devicetree"], "Module was loaded during startup")
  local system = vim.system
  vim.system = function()
    error("Unexpected process on refresh")
  end
  vim.cmd("ZephyrDtsRefresh")
  assert(package.loaded["zephyr-devicetree"], "Refresh command did not load module")
  vim.system = system
end

local ok, message = xpcall(function()
  assert(({
    generated = generated,
    cache = cache,
    discovery = discovery,
    source = source_only,
    stale = stale,
    startup = startup,
    selector = selector,
  })[case])()
end, debug.traceback)
if not ok then
  vim.api.nvim_err_writeln(message)
  vim.cmd("cquit 1")
end
print("PASS: " .. case)
