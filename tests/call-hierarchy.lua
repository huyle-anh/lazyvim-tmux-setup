-- SPDX-License-Identifier: Apache-2.0
local ok, message = xpcall(function()
  local source = require("snacks.picker.source.lsp")
  local Async = require("snacks.picker.util.async")
  local range = { start = { line = 2, character = 4 }, ["end"] = { line = 2, character = 10 } }
  local symbol = {
    name = "target",
    kind = 12,
    uri = "file:///fixture/main.c",
    range = range,
    selectionRange = range,
  }
  local client = { id = 12345, offset_encoding = "utf-16", wrapped = true }
  function client:supports_method()
    return true
  end
  vim.lsp.get_clients = function()
    return { client }
  end

  for _, incoming in ipairs({ true, false }) do
    for _, empty in ipairs({ false, true }) do
      local method = incoming and "callHierarchy/incomingCalls" or "callHierarchy/outgoingCalls"
      local requests, items = {}, {}
      function client:request(request_method, params, callback)
        requests[#requests + 1] = request_method
        local id = #requests
        vim.defer_fn(function()
          local result
          if request_method == "textDocument/prepareCallHierarchy" then
            result = { vim.deepcopy(symbol) }
          else
            assert(request_method == method, "Unexpected call hierarchy method")
            assert(params.item.name == "target", "Prepared symbol was not forwarded")
            local related = vim.deepcopy(symbol)
            related.name = incoming and "caller" or "callee"
            result = empty and {} or { { from = related, to = related, fromRanges = { range } } }
          end
          callback(nil, result, { method = request_method, params = params, client_id = self.id })
        end, 5)
        return true, id
      end

      local finder = source.call_hierarchy({}, {
        current_buf = vim.api.nvim_get_current_buf(),
        current_win = vim.api.nvim_get_current_win(),
      }, incoming)
      local job = Async.new(function()
        finder(function(item)
          items[#items + 1] = item
        end)
      end)
      local completed = vim.wait(1500, function()
        return not job:running()
      end, 5)
      if not completed then
        job:abort()
      end
      assert(completed, method .. " did not finish after the LSP replied")
      assert(vim.deep_equal(requests, { "textDocument/prepareCallHierarchy", method }))
      assert(#items == (empty and 0 or 1), "Unexpected call hierarchy result count")
      if not empty then
        assert(items[1].name == (incoming and "caller" or "callee"))
        assert(items[1].file == "/fixture/main.c")
        assert(vim.deep_equal(items[1].pos, { 3, 4 }))
      end
    end
  end
  print("PASS: incoming/outgoing calls finish with delayed and empty LSP results")
end, debug.traceback)
if ok then
  vim.cmd("qall!")
else
  vim.api.nvim_err_writeln(tostring(message))
  vim.cmd("cquit 1")
end
