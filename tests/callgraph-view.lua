local ok, message = xpcall(function()
  local root = vim.env.CALLGRAPH_FIXTURE
  vim.opt.rtp:prepend(vim.env.CALLGRAPH_TEST_ROOT .. "/config/nvim")
  dofile(vim.env.CALLGRAPH_TEST_ROOT .. "/config/nvim/lua/config/keymaps.lua")
  assert(
    not package.loaded["callgraph-view"]
      and not package.loaded["callgraph-tree"]
      and not package.loaded["callgraph-info"]
  )
  vim.o.columns, vim.o.lines = 160, 50
  local viewer = require("callgraph-view")
  local notices = {}
  vim.notify = function(text)
    notices[#notices + 1] = text
  end
  local function notified(text)
    for _, notice in ipairs(notices) do
      if notice:find(text, 1, true) then
        return true
      end
    end
    return false
  end
  local function wait(predicate, reason)
    assert(vim.wait(3000, predicate, 5), reason)
  end
  local path, caller_path = root .. "/source file.c", root .. "/unopened caller.c"
  vim.fn.writefile(
    { "void target(void) {}", "", "void timer(void) {}", "int main(void) {}", "void callee(void) {}" },
    path
  )
  vim.fn.writefile({ "", "void caller(void) {}" }, caller_path)
  vim.cmd.edit(vim.fn.fnameescape(path))
  local source_buf, source_win = vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win()
  local source_wrap = vim.wo.wrap
  local function item(name, line, file)
    local range = { start = { line = line, character = 5 }, ["end"] = { line = line, character = 11 } }
    return { name = name, kind = 12, uri = vim.uri_from_fname(file or path), range = range, selectionRange = range }
  end
  local target, caller, timer = item("target", 0), item("caller", 1, caller_path), item("timer", 2)
  local main, callee = item("main", 3), item("callee", 4)
  local client = { id = 17, offset_encoding = "utf-16" }
  local calls, cancelled, held = {}, {}, {}
  local hold, hold_calls, failure, empty, fanout, supported, outgoing = false, false, false, false, false, true, true
  local next_id = 0
  function client:supports_method(method)
    if method == "textDocument/hover" or method == "textDocument/definition" then
      return false
    end
    return supported and (method ~= "callHierarchy/outgoingCalls" or outgoing)
  end
  function client:cancel_request(id)
    cancelled[#cancelled + 1] = id
  end
  vim.lsp.get_clients = function()
    return supported and { client } or {}
  end
  function client:request(method, params, callback)
    next_id = next_id + 1
    calls[#calls + 1] = { method = method, params = params }
    local function reply()
      local result = {}
      if method == "textDocument/prepareCallHierarchy" then
        result = empty and {} or { target }
      elseif fanout then
        for i = 1, 100 do
          result[#result + 1] = { from = item("function_" .. i, i), to = item("function_" .. i, i) }
        end
      elseif method == "callHierarchy/incomingCalls" then
        if params.item.name == "target" then
          result = { { from = caller }, { from = caller }, { from = timer } }
        elseif params.item.name == "caller" then
          result = { { from = main }, { from = target } }
        elseif params.item.name == "timer" then
          result = { { from = main } }
        end
      else
        if params.item.name == "target" then
          result = { { to = callee } }
        elseif params.item.name == "callee" then
          result = { { to = main } }
        end
      end
      callback(failure and { message = "fixture failure" } or nil, vim.deepcopy(result))
    end
    if hold or (hold_calls and method ~= "textDocument/prepareCallHierarchy") then
      held[#held + 1] = reply
    else
      vim.defer_fn(reply, 5)
    end
    return true, next_id
  end
  local function reset()
    viewer.cancel()
    for _, win in ipairs(vim.api.nvim_list_wins()) do
      if win ~= source_win then
        vim.api.nvim_win_close(win, true)
      end
    end
    vim.api.nvim_set_current_win(source_win)
    vim.api.nvim_win_set_buf(source_win, source_buf)
    calls, held, notices = {}, {}, {}
    hold, hold_calls, failure, empty, fanout, supported, outgoing = false, false, false, false, false, true, true
  end
  local function lines()
    return vim.api.nvim_buf_get_lines(0, 0, -1, false)
  end
  local function find(text)
    for row, line in ipairs(lines()) do
      if line:find(text, 1, true) then
        return row
      end
    end
  end
  local function press(key)
    vim.fn.maparg(key, "n", false, true).callback()
  end
  local function select(text)
    vim.api.nvim_win_set_cursor(0, { assert(find(text), "Missing " .. text), 0 })
  end
  local function ready()
    return viewer.last_model
      and viewer.last_model.root
      and viewer.last_model.pending == 0
      and vim.bo.filetype == "callgraph"
  end

  vim.cmd("CallGraphView")
  wait(ready, "Both call sections did not load")
  assert(find("Current: target") and find("INCOMING") and find("OUTGOING"))
  assert(find("caller [+]") and find("callee [+]") and not find("main"))
  assert(#calls == 3, "Initial view fetched more than one level")
  local initial_tree = vim.api.nvim_get_current_win()
  select("caller")
  press("<Right>")
  wait(function()
    return find("main") and find("[cycle]")
  end, "Caller branch did not load")
  assert(#calls == 4 and calls[4].method == "callHierarchy/incomingCalls")
  press("h")
  assert(not find("[cycle]"))
  press("l")
  assert(find("[cycle]") and #calls == 4, "Cached branch was fetched again")
  select("main")
  press("<CR>")
  assert(vim.api.nvim_get_current_win() == source_win and vim.api.nvim_win_get_cursor(0)[1] == 4 and #calls == 4)
  vim.cmd("wincmd p")
  assert(vim.api.nvim_get_current_win() == initial_tree)
  press("l")
  wait(function()
    return find("main [no callers found]")
  end, "Leaf was not loaded")
  press("<CR>")
  assert(vim.api.nvim_get_current_win() == source_win and #calls == 5, "Cached leaf was fetched again")
  vim.cmd("wincmd p")
  select("timer")
  press("l")
  wait(function()
    return find("[shared]")
  end, "Shared caller was not marked")
  select("[shared]")
  local shared_row = vim.api.nvim_win_get_cursor(0)[1]
  press("<CR>")
  assert(vim.api.nvim_get_current_win() == source_win and vim.api.nvim_win_get_cursor(0)[1] == 4)
  vim.cmd("wincmd p")
  assert(vim.api.nvim_win_get_cursor(0)[1] == shared_row)
  press("l")
  assert(lines()[vim.api.nvim_win_get_cursor(0)[1]]:find("main", 1, true))
  assert(not lines()[vim.api.nvim_win_get_cursor(0)[1]]:find("[shared]", 1, true))
  select("callee")
  press("l")
  wait(function()
    return viewer.last_model.pending == 0
  end, "Callee branch did not load")
  assert(vim.bo.filetype == "callgraph", "Expansion opened a function that still had child calls")
  assert(calls[#calls].method == "callHierarchy/outgoingCalls")
  select("main [+]")
  press("l")
  wait(function()
    return find("main [no callees found]")
  end, "Outgoing leaf did not show the callee marker")
  assert(find("main [no callers found]"), "Outgoing expansion changed the incoming marker")
  local count = #calls
  select("Current:")
  press("<Tab>")
  assert(lines()[vim.api.nvim_win_get_cursor(0)[1]]:find("INCOMING", 1, true))
  press("<S-Tab>")
  assert(vim.api.nvim_win_get_cursor(0)[1] == 1)
  select("caller")
  press("K")
  local details = false
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then
      local text = table.concat(vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(win), 0, -1, false), "\n")
      details = details or text:find(caller_path, 1, true) ~= nil
      vim.api.nvim_win_close(win, true)
    end
  end
  assert(details, "K omitted full source location")
  local tree_win, tree_buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  press("h")
  local before, row = lines(), vim.api.nvim_win_get_cursor(0)[1]
  press("gd")
  assert(vim.api.nvim_get_current_win() == source_win and vim.api.nvim_buf_get_name(0) == caller_path)
  assert(vim.api.nvim_win_get_buf(tree_win) == tree_buf, "gd replaced the tree")
  vim.cmd("wincmd p")
  assert(vim.api.nvim_get_current_win() == tree_win and vim.deep_equal(lines(), before))
  assert(vim.api.nvim_win_get_cursor(0)[1] == row and #calls == count)
  vim.api.nvim_win_close(source_win, true)
  press("gd")
  source_win = vim.api.nvim_get_current_win()
  assert(source_win ~= tree_win and vim.wo.wrap == source_wrap)
  vim.cmd("wincmd p")
  assert(vim.api.nvim_get_current_win() == tree_win and vim.deep_equal(lines(), before))
  vim.api.nvim_win_set_width(tree_win, 36)
  vim.api.nvim_exec_autocmds("WinResized", {})
  for _, line in ipairs(lines()) do
    assert(vim.fn.strdisplaywidth(line) <= vim.api.nvim_win_get_width(tree_win) - 2, "Tree exceeded pane width")
  end
  assert(#calls == count, "Resizing queried LSP")

  reset()
  viewer.run()
  wait(ready, "Deferred expansion fixture did not load")
  select("caller")
  press("l")
  wait(function()
    return find("main")
  end, "Deferred expansion branch missing")
  select("main")
  hold_calls = true
  count = #calls
  press("l")
  press("l")
  assert(#calls == count + 1, "Repeated expansion duplicated an in-flight request")
  local leaf_reply = held[#held]
  vim.api.nvim_set_current_win(source_win)
  vim.api.nvim_win_set_cursor(source_win, { 1, 0 })
  leaf_reply()
  assert(
    vim.api.nvim_get_current_win() == source_win and vim.api.nvim_win_get_cursor(0)[1] == 1,
    "Late leaf reply changed the source being read"
  )

  reset()
  viewer.run()
  wait(ready, "Cancelled expansion fixture did not load")
  select("caller")
  press("l")
  wait(function()
    return find("main")
  end, "Cancelled expansion branch missing")
  select("main")
  hold_calls = true
  press("l")
  viewer.cancel()
  hold_calls = false
  press("l")
  wait(function()
    return find("main [no callers found]")
  end, "Cancelled leaf could not reload")
  assert(vim.bo.filetype == "callgraph", "Cancelled expansion opened source during a later l expansion")

  reset()
  outgoing = false
  viewer.run()
  wait(ready, "Partial server support did not load")
  assert(find("OUTGOING [unsupported]") and #calls == 2)
  reset()
  fanout = true
  viewer.run({ max_nodes = 4, max_edges = 2 })
  wait(ready, "Bounded tree did not load")
  assert(viewer.last_model.node_count <= 4 and viewer.last_model.edge_count <= 2 and find("[limit]"))
  reset()
  supported = false
  viewer.run()
  assert(notified("No attached LSP"))
  reset()
  empty = true
  viewer.run()
  wait(function()
    return notified("function name")
  end, "Empty prepare result was not handled")
  reset()
  failure = true
  viewer.run()
  wait(function()
    return notified("fixture failure")
  end, "Preparation failure was hidden")
  reset()
  hold = true
  viewer.run()
  viewer.cancel()
  assert(#cancelled > 0)
  held[1]()
  assert(vim.api.nvim_get_current_win() == source_win and vim.bo.filetype ~= "callgraph")
  reset()
  hold = true
  viewer.run()
  local delayed = held[1]
  vim.api.nvim_win_set_cursor(source_win, { 3, 5 })
  delayed()
  assert(vim.api.nvim_get_current_win() == source_win and viewer.last_model.closed, "Stale prepare stole focus")
  vim.api.nvim_win_set_cursor(source_win, { 1, 0 })
  reset()
  hold = true
  local first = viewer.run()
  vim.cmd("tab split")
  local second = viewer.run()
  assert(first.pending == 1 and not first.closed, "New tab cancelled the first preparation")
  vim.cmd("tabprevious")
  viewer.cancel()
  assert(first.pending == 0 and second.pending == 1, "Cancelled requests in the wrong tab")
  vim.cmd("tabnext")
  second:close()
  vim.cmd("tabclose")
  reset()
  hold = true
  viewer.run()
  local late = held[1]
  vim.cmd("vsplit")
  local other = vim.api.nvim_get_current_win()
  late()
  assert(vim.api.nvim_get_current_win() == other, "Preparation stole focus")
  vim.cmd.close()
  reset()
  hold = true
  viewer.run({ timeout = 20 })
  wait(function()
    return notified("timed out")
  end, "Request timeout did not finish")

  reset()
  viewer.run()
  wait(ready, "Retry fixture did not load")
  select("caller")
  failure = true
  press("l")
  wait(function()
    return find("caller [retry]")
  end, "Branch failure was hidden")
  failure = false
  press("l")
  wait(function()
    return find("[cycle]")
  end, "Branch retry failed")
  select("timer")
  hold_calls = true
  press("l")
  local pending = held[#held]
  viewer.cancel()
  pending()
  assert(find("timer [+]") and not find("[shared]"), "Late cancelled result changed the tree")
  hold_calls = false
  press("l")
  wait(function()
    return find("[shared]")
  end, "Cancelled branch could not be resumed")

  reset()
  viewer.run()
  wait(ready, "Queue fixture did not load")
  hold_calls = true
  count = #calls
  for _, name in ipairs({ "caller", "timer", "callee" }) do
    select(name)
    press("l")
  end
  assert(#calls == count + 2, "More than two LSP requests ran concurrently")
  tree_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_close(tree_win, true)
  for _, reply in ipairs(held) do
    reply()
  end
  assert(vim.api.nvim_get_current_win() == source_win, "Closed tree was reopened by late results")

  reset()
  viewer.run()
  wait(ready, "Edited-source fixture did not load")
  vim.api.nvim_buf_set_lines(source_buf, 0, 1, false, { "void target(void) { /* edited */ }" })
  count = #calls
  select("caller")
  press("l")
  assert(#calls == count and find("caller [retry]"), "Edited source used stale hierarchy data")

  reset()
  vim.api.nvim_buf_set_lines(source_buf, 0, 1, false, { "void target(void) {}" })
  viewer.run()
  wait(ready, "Missing-LSP fixture did not load")
  select("caller")
  hold_calls = true
  press("l")
  local in_flight = #cancelled
  vim.api.nvim_set_current_win(source_win)
  supported = false
  viewer.run()
  assert(notified("No attached LSP"))
  assert(#cancelled == in_flight and viewer.last_model.pending == 1, "Missing LSP cancelled the visible graph")

  reset()
  local future = os.time() + 3600
  vim.uv.fs_utime(caller_path, future, future)
  viewer.run()
  wait(ready, "Future-timestamp fixture did not load")
  assert(find("caller [+]") and not find("[retry]"), "Future file timestamp was treated as a change")
  vim.uv.fs_utime(caller_path, os.time(), os.time())

  reset()
  local clean_path, dirty_path = root .. "/clean.h", root .. "/dirty.h"
  local header_path, template_path = root .. "/foo.h", root .. "/foo.h.in"
  for _, file in ipairs({ clean_path, dirty_path, header_path, template_path }) do
    vim.fn.writefile({ "int value;" }, file)
  end
  local dirty_buf, template_buf = vim.fn.bufadd(dirty_path), vim.fn.bufadd(template_path)
  for _, buf in ipairs({ dirty_buf, template_buf }) do
    vim.fn.bufload(buf)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "int edited;" })
  end
  viewer.run()
  wait(ready, "Unloaded-buffer fixture did not load")
  local model = viewer.last_model
  local clean_buf = vim.fn.bufadd(clean_path)
  vim.fn.bufload(clean_buf)
  assert(model:watch(vim.uri_from_fname(clean_path)) and model:watch(vim.uri_from_fname(dirty_path)))
  vim.cmd.bdelete(clean_buf)
  assert(model:valid(), "Unloading an unchanged buffer invalidated the graph")
  assert(model:watch(vim.uri_from_fname(header_path)), "A similar buffer name was treated as the header")
  assert(model:valid(), "A similar buffer name invalidated the header")
  vim.cmd.bwipeout({ args = { tostring(dirty_buf) }, bang = true })
  assert(not model:valid(), "Wiping an edited buffer kept the graph valid")
  vim.cmd.bwipeout({ args = { tostring(template_buf) }, bang = true })

  reset()
  viewer.run()
  wait(ready, "Split fixture did not load")
  tree_win, tree_buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
  vim.cmd("split")
  vim.api.nvim_win_close(tree_win, true)
  assert(not vim.api.nvim_buf_is_valid(tree_buf), "Closing the original tree window left its buffer behind")
  assert(not package.loaded.snacks and not package.loaded.call_graph and not package.loaded["snacks.image"])
  assert(vim.fn.glob(root .. "/.call_graph*") == "")
  print("PASS: native call tree loads branches on demand and preserves navigation")
end, debug.traceback)
if ok then
  vim.cmd("qall!")
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd("cquit 1")
end
