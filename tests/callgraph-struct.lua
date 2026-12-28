local root = vim.env.CALLGRAPH_FIXTURE
vim.opt.rtp:prepend(vim.env.CALLGRAPH_TEST_ROOT .. "/config/nvim")
local api = vim.api
local header = root .. "/types.h"
vim.fn.writefile({
  "typedef struct { int ticks; } duration_t;",
  "struct node {",
  "    duration_t delay;",
  "    unsigned count;",
  "    struct node *next;",
  "    void (*reset)(int);",
  "#if 0",
  "    int unused;",
  "#endif",
  "};",
  "union data { int x; float y; };",
  "enum mode { FAST = 3, SLOW };",
}, header)
local path = root .. "/main.c"
local lines = {
  '#include "types.h"',
  "struct node *get(struct node *n) { return n; }",
  "unsigned run(struct node *sem, duration_t timeout) {",
  "    struct node *lock = get(sem);",
  "    return sem->count + timeout.ticks;",
  "}",
  "union data sample;",
  "enum mode current;",
}
vim.fn.writefile(lines, path)
vim.cmd.edit(path)
vim.bo.filetype = "c"
if vim.treesitter.language.add("c") then
  vim.treesitter.start(0, "c")
  vim.treesitter.get_parser(0):parse()
end
local source, editor = api.nvim_get_current_buf(), api.nvim_get_current_win()
local id = vim.lsp.start({
  name = "clangd",
  root_dir = root,
  cmd = { vim.env.CALLGRAPH_CLANGD, "--background-index=false", "--log=error" },
})
local client = vim.lsp.get_client_by_id(id)
assert(vim.wait(5000, function()
  return client.initialized
end, 10))
assert(
  client:request_sync(
    "textDocument/documentSymbol",
    { textDocument = { uri = vim.uri_from_bufnr(source) } },
    5000,
    source
  )
)
local viewer = require("callgraph-view")
local tree
local function text()
  return table.concat(api.nvim_buf_get_lines(tree, 0, -1, false), "\n")
end
local function expect(pattern)
  assert(
    vim.wait(3000, function()
      return viewer.last_model.pending == 0 and text():match(pattern)
    end, 10),
    pattern .. "\n" .. text()
  )
end
local function open(row, name, expected, follow)
  api.nvim_set_current_win(editor)
  api.nvim_win_set_buf(editor, source)
  local pos = { row, assert(lines[row]:find(name, 1, true)) - 1 }
  api.nvim_win_set_cursor(editor, pos)
  if follow then
    api.nvim_exec_autocmds("CursorMoved", { buffer = source })
  else
    viewer.run()
    assert(vim.wait(5000, function()
      return vim.bo.filetype == "callgraph"
    end, 10))
    tree = tree or api.nvim_get_current_buf()
  end
  expect(expected)
  assert(#api.nvim_list_wins() == 2 and api.nvim_win_is_valid(vim.fn.bufwinid(tree)))
  if follow then
    assert(api.nvim_get_current_win() == editor and vim.deep_equal(api.nvim_win_get_cursor(editor), pos))
  end
end
local function press(pattern, key, file, line)
  api.nvim_set_current_win(vim.fn.bufwinid(tree))
  assert(vim.fn.search(pattern, "w") > 0, pattern .. "\n" .. text())
  vim.fn.maparg(key, "n", false, true).callback()
  if file then
    assert(api.nvim_get_current_win() == editor and api.nvim_buf_get_name(0) == file and vim.fn.line(".") == line)
  end
end
open(3, "run", "INCOMING")
assert(not package.loaded["callgraph-struct"])
open(4, "sem", "STRUCT node", true)
expect("Kind%s+Parameter")
expect("reset%s+void %(%*%)%(int%)")
assert(not text():find("unused") and not text():find("ticks"))
press("delay", "l")
expect("ticks%s+int")
press("delay", "h")
assert(not text():find("ticks"))
press("next", "l")
expect("%[cycle%]")
local request = client.request
local delayed
function client:request(method, params, callback, buf)
  if method == "textDocument/references" then
    delayed = callback
    return true
  end
  return request(self, method, params, callback, buf)
end
press("REFERENCES", "l")
assert(delayed and text():match("REFERENCES %[loading%]"))
viewer.cancel()
delayed(nil, {})
assert(text():match("REFERENCES %[%+%]"))
client.request = request
press("REFERENCES", "l")
expect("main%.c:5:")
press("delay", "<CR>", header, 3)
open(4, "lock", "INITIALIZER")
press("get(sem)", "<CR>", path, 2)
open(5, "count", "Parent%s+struct node", true)
expect("count%s+unsigned int%s+◀")
press("count .*◀", "<CR>", header, 4)
open(3, "timeout", "ticks%s+int", true)
open(3, "duration_t", "^TYPEDEF", true)
open(3, "node", "^STRUCT", true)
open(7, "sample", "UNION data")
expect("y%s+float")
open(8, "current", "ENUM mode")
expect("FAST")
open(4, "get", "OUTGOING", true)
api.nvim_win_close(vim.fn.bufwinid(tree), true)
assert(vim.fn.bufloaded(header) == 0, "Closing the tree kept the struct header loaded")
client:stop(true)
print("PASS: clangd struct inspector")
