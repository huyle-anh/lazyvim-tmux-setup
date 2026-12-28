local root = vim.env.CALLGRAPH_FIXTURE
vim.opt.rtp:prepend(vim.env.CALLGRAPH_TEST_ROOT .. "/config/nvim")
local function write(name, lines)
  local file = root .. "/" .. name
  vim.fn.mkdir(vim.fs.dirname(file), "p")
  vim.fn.writefile(lines, file)
  return file
end
local source = write("serial.c", {
  "#define DT_DRV_COMPAT test_uart",
  "static int startup(void) { return 0; }",
  "void *dev = DEVICE_DT_GET(DT_CHOSEN(zephyr_console));",
  "#define MAKE(n) \\",
  " DEVICE_DT_INST_DEFINE(n, startup, NULL, &data_##n, NULL, PRE_KERNEL_1, CONFIG_PRIORITY, &api);",
  "DT_INST_FOREACH_STATUS_OKAY(MAKE)",
  "SYS_INIT(startup, POST_KERNEL, 42);",
  "int speed = DT_PROP(DT_NODELABEL(uart0), current_speed);",
  "DEVICE_DT_DEFINE(DT_NODELABEL(uart0), startup, NULL, NULL, NULL, POST_KERNEL, 61, NULL);",
  "int off = DT_NODELABEL(uart1);",
})
write("compile_commands.json", { vim.json.encode({ { file = source, directory = root } }) })
local base = write("soc.dtsi", { "uart0: serial@1000 {", "};" })
local board = write("test.overlay", { "&uart0 {", ' status = "okay";', "};" })
local binding = write("test,uart.yaml", { "description: UART" })
write("zephyr/.config", { "CONFIG_PRIORITY=50" })
local dts = write("zephyr/zephyr.dts", {
  "/ {",
  " /* node '/serial@1000' defined in " .. base .. ":1 */",
  " uart0: serial@1000 {",
  '  status = "okay"; /* in ' .. board .. ":2 */",
  "  current-speed = < 0x1c200 >;",
  " };",
  " uart1: serial@2000 {",
  " };",
  "};",
})
local function header(status)
  write("zephyr/include/generated/zephyr/devicetree_generated.h", {
    "/* Node identifier: DT_N_S_serial_1000",
    " * " .. binding,
    " */",
    "#define DT_CHOSEN_zephyr_console DT_N_S_serial_1000",
    "#define DT_N_NODELABEL_uart0 DT_N_S_serial_1000",
    "#define DT_N_NODELABEL_uart1 DT_N_S_serial_2000",
    "#define DT_N_INST_0_test_uart DT_N_S_serial_1000",
    "#define DT_N_INST_1_test_uart DT_N_S_serial_2000",
    "#define DT_N_S_serial_1000_STATUS_okay 1",
    "#define DT_N_S_serial_2000_STATUS_" .. status .. " 1",
    '#define DT_N_S_serial_1000_PATH "/serial@1000"',
    '#define DT_N_S_serial_2000_PATH "/serial@2000"',
    '#define DT_N_S_serial_1000_P_compatible {"test,uart"}',
    "#define DT_N_S_serial_1000_REG_IDX_0_VAL_ADDRESS 4096",
    "#define DT_N_S_serial_1000_IRQ_IDX_0_VAL_irq 45",
  })
end
header("disabled")
vim.cmd.edit(source)
vim.bo.filetype = "c"
if vim.treesitter.language.add("c") then
  vim.treesitter.start(0, "c")
  vim.treesitter.get_parser(0):parse()
end
local editor, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
local client = {
  stop = function() end,
  id = 42,
  offset_encoding = "utf-16",
  supports_method = function()
    return true
  end,
  request = function(_, method, _, cb)
    assert(method == "textDocument/documentSymbol", method)
    cb(nil, {})
    return true, 1
  end,
}
vim.lsp.get_clients = function(opts)
  return opts and { client } or {}
end
local view = require("callgraph-view")
local pane
local function open(row, token, follow)
  vim.api.nvim_set_current_win(editor)
  vim.api.nvim_win_set_buf(editor, buf)
  local line = vim.api.nvim_buf_get_lines(buf, row - 1, row, false)[1]
  vim.api.nvim_win_set_cursor(editor, { row, line:find(token, 1, true) - 1 })
  if follow then
    vim.api.nvim_exec_autocmds("CursorMoved", { buffer = buf })
  else
    view.run()
    pane = pane or vim.api.nvim_get_current_win()
    assert(pane == vim.api.nvim_get_current_win() and pane ~= editor)
  end
  assert(#vim.api.nvim_list_wins() == 2)
end
local function lines()
  return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(pane), 0, -1, false)
end
local function expect(pattern)
  assert(
    vim.wait(2000, function()
      return table.concat(lines(), "\n"):match(pattern) ~= nil
    end, 10),
    pattern .. "\n" .. table.concat(lines(), "\n")
  )
end
local function press(pattern, key, file, row)
  vim.api.nvim_set_current_win(pane)
  for i, line in ipairs(lines()) do
    if line:match(pattern) then
      vim.api.nvim_win_set_cursor(pane, { i, 0 })
      vim.fn.maparg(key, "n", false, true).callback()
      if file then
        assert(vim.api.nvim_get_current_win() == editor and vim.api.nvim_buf_get_name(0) == file)
        assert(vim.api.nvim_win_get_cursor(editor)[1] == row)
      end
      return
    end
  end
  error(pattern)
end
open(3, "DEVICE_DT_GET")
expect("Node%s+uart0")
expect("Address%s+0x1000")
expect("IRQ%s+45")
expect("serial.c:5")
expect("DRIVER CANDIDATES")
assert(not table.concat(lines()):find("INITIALIZATION"))
press("soc.dtsi", "<CR>", base, 1)
press("overlay", "<CR>", board, 1)
press("yaml", "<CR>", binding, 1)
press("serial.c:5", "<CR>", source, 5)
open(8, "DT_PROP", true)
expect("> current%-speed%s+115200")
assert(vim.api.nvim_get_current_win() == editor)
press("current%-speed", "<CR>", dts, 5)
open(5, "DEVICE_DT_INST_DEFINE")
expect("Priority%s+50")
expect("Data%s+&data_0")
press("^DEVICETREE", "l")
expect("Node%s+uart0")
press("^DEVICETREE", "h")
expect("DEVICETREE %[%+%]")
press("Function", "<CR>", source, 2)
open(7, "SYS_INIT", true)
expect("Priority%s+42")
open(9, "DEVICE_DT_DEFINE")
expect("Priority%s+61")
open(10, "uart1", true)
expect("Status%s+disabled")
header("okay")
press("^DEVICETREE", "r")
expect("Status%s+okay")
open(5, "DEVICE_DT_INST_DEFINE")
expect("ENABLED INSTANCES")
expect("1  uart1")
assert(not table.concat(lines()):find("&data_0"))
vim.g.zephyr_build_dir = root .. "/missing"
local zephyr = vim.fn.tempname()
vim.fn.mkdir(zephyr .. "/dts", "p")
for i = 1, 30 do
  vim.fn.writefile({ "uart0: serial@" .. i .. " {", "};" }, zephyr .. "/dts/board" .. i .. ".dtsi")
end
vim.env.ZEPHYR_BASE = zephyr
open(8, "DT_NODELABEL")
expect("SOURCE CANDIDATES")
expect("soc.dtsi:1")
expect("Showing up to 20 matches")
print("PASS: Zephyr inspectors")
