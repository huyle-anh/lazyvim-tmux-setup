-- SPDX-License-Identifier: Apache-2.0
local M = {}
local uv = vim.uv or vim.loop
local projects, buffers, builds = {}, {}, {}
local generation, active_job = 0, nil

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "Zephyr Devicetree", timeout = 10000 })
end

local function remember(cache, key, value, limit)
  value.used = uv.hrtime()
  cache[key] = value
  local count, oldest, stamp = 0, nil, math.huge
  for item, entry in pairs(cache) do
    count = count + 1
    if entry.used < stamp then
      oldest, stamp = item, entry.used
    end
  end
  if count > limit then
    cache[oldest] = nil
  end
  return value
end

local function normalize(path)
  return uv.fs_realpath(path) or vim.fs.normalize(vim.fn.fnamemodify(path, ":p"))
end

local function project_root(buf)
  local tree = package.loaded["callgraph-tree"]
  local view = tree and tree.get()
  local source = view and view.buf == vim.api.nvim_get_current_buf() and view.model.buf or 0
  local file = vim.api.nvim_buf_get_name(buf or source)
  local marker = vim.fs.find({ ".git", "west.yml", ".west", "compile_commands.json" }, {
    path = file ~= "" and vim.fs.dirname(file) or vim.fn.getcwd(),
    upward = true,
    limit = 1,
  })[1]
  return normalize(marker and vim.fs.dirname(marker) or vim.fn.getcwd())
end

-- Preserve byte offsets and newlines while hiding comments and quoted braces.
local function mask(text)
  local out, i = {}, 1
  while i <= #text do
    local first = text:find("[/\"']", i)
    if not first then
      out[#out + 1] = text:sub(i)
      break
    end
    out[#out + 1] = text:sub(i, first - 1)
    local c, pair = text:sub(first, first), text:sub(first, first + 1)
    local last
    if pair == "/*" then
      local close = text:find("*/", first + 2, true)
      last = close and close + 1 or #text
    elseif pair == "//" then
      local newline = text:find("\n", first + 2, true)
      last = newline and newline - 1 or #text
    elseif c == '"' or c == "'" then
      local cursor = first + 1
      last = #text
      while cursor <= #text do
        local char = text:sub(cursor, cursor)
        if char == "\\" then
          cursor = cursor + 2
        elseif char == c then
          last = cursor
          break
        else
          cursor = cursor + 1
        end
      end
    end
    if last then
      out[#out + 1] = text:sub(first, last):gsub("[^\n]", " ")
      i = last + 1
    else
      out[#out + 1], i = c, first + 1
    end
  end
  return table.concat(out)
end

local function arguments(text)
  local result, depth, start = {}, 0, 1
  for i = 1, #text do
    local c = text:sub(i, i)
    if c == "(" then
      depth = depth + 1
    end
    if c == ")" then
      depth = depth - 1
    end
    if c == "," and depth == 0 then
      result[#result + 1], start = vim.trim(text:sub(start, i - 1)), i + 1
    end
  end
  result[#result + 1] = vim.trim(text:sub(start))
  return result
end

local function parse_node(text, compat)
  text = vim.trim(text)
  if text:match("^DT_N[_%w]*$") then
    return { macro = text }
  end
  local name, args = text:match("^(DT_[%w_]+)%s*(%b())$")
  if not name then
    return
  end
  args = vim.trim(args:sub(2, -2))
  local prefixes = { DT_CHOSEN = "DT_CHOSEN_", DT_NODELABEL = "DT_N_NODELABEL_", DT_ALIAS = "DT_N_ALIAS_" }
  if prefixes[name] and args:match("^[%w_]+$") then
    return { macro = prefixes[name] .. args, kind = name, name = args }
  end
  if name == "DT_PATH" then
    local node, parts = "DT_N", arguments(args)
    if args == "" then
      return { macro = node, kind = name, name = "/" }
    end
    for _, part in ipairs(parts) do
      if not part:match("^[%w_]+$") then
        return
      end
      node = node .. "_S_" .. part
    end
    return { macro = node, kind = name, name = parts[#parts] }
  end
  local parts = arguments(args)
  if name == "DT_DRV_INST" or name == "DT_INST" then
    local driver = name == "DT_INST" and parts[2] or compat
    if driver == "DT_DRV_COMPAT" then
      driver = compat
    end
    if not driver or not driver:match("^[%w_]+$") or not parts[1]:match("^[%w_]+$") then
      return
    end
    return { instance = parts[1], compat = driver }
  end
  if name == "DT_CHILD" or name == "DT_INST_CHILD" then
    local parent = name == "DT_CHILD" and parts[1] or ("DT_DRV_INST(" .. parts[1] .. ")")
    parent = parse_node(parent, compat)
    if parent and parts[2] and parts[2]:match("^[%w_]+$") then
      return { parent = parent, child = parts[2] }
    end
  end
end

local property_macros = {
  DT_PROP = true,
  DT_PROP_OR = true,
  DT_PROP_LEN = true,
  DT_PROP_LEN_OR = true,
  DT_PROP_BY_IDX = true,
  DT_INST_PROP = true,
  DT_INST_PROP_OR = true,
  DT_INST_PROP_LEN = true,
  DT_INST_PROP_LEN_OR = true,
  DT_INST_PROP_BY_IDX = true,
}

local function expressions(buf)
  local tick = vim.api.nvim_buf_get_changedtick(buf)
  local entry = buffers[buf]
  if not entry or entry.tick ~= tick then
    local raw = table.concat(vim.api.nvim_buf_get_lines(buf, 0, -1, false), "\n")
    local text = mask(raw):gsub("\\\n", " \n")
    local compat = ("\n" .. text):match("\n%s*#%s*define%s+DT_DRV_COMPAT%s+([%w_]+)")
    entry = { tick = tick, length = #text, expressions = {}, text = text, raw = raw, compat = compat }
    for first, name, after in text:gmatch("()(%f[%w_]DT_[%w_]+)%s*()") do
      -- Match at the offset instead of copying the entire remaining buffer.
      local body = text:match("^%b()", after)
      local last = body and after + #body - 1 or first + #name - 1
      local original, node, property = text:sub(first, last)
      if body and property_macros[name] then
        local args = arguments(body:sub(2, -2))
        local expression = name:match("^DT_INST_") and ("DT_DRV_INST(" .. args[1] .. ")") or args[1]
        node, property = parse_node(expression, compat), args[2]
        if not property or not property:match("^[%w_]+$") then
          node = nil
        end
      else
        node = parse_node(original, compat)
      end
      if node then
        entry.expressions[#entry.expressions + 1] = {
          first = first,
          last = last,
          node = node,
          property = property,
          original = vim.trim(original),
        }
      end
    end
    remember(buffers, buf, entry, 8)
  end
  entry.used = uv.hrtime()
  return entry
end

local function expression_at_cursor(buf)
  local entry = expressions(buf)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local line_start = vim.api.nvim_buf_get_offset(buf, cursor[1] - 1) + 1
  local offset = line_start + cursor[2]
  local line_end = line_start + #vim.api.nvim_buf_get_lines(buf, cursor[1] - 1, cursor[1], false)[1]
  local best, best_score
  for _, expression in ipairs(entry.expressions) do
    if expression.first > line_end then
      break
    end
    local contains = expression.first <= offset and offset <= expression.last
    if contains or expression.last >= line_start then
      local score = contains and (expression.property and 0 or 1) or 2
      local distance = contains and 0
        or math.min(math.abs(expression.first - offset), math.abs(expression.last - offset))
      score = score * (entry.length + 1) + distance
      if not best_score or score < best_score then
        best, best_score = expression, score
      end
    end
  end
  return best
end

local function build_files(build)
  local dts = vim.fs.joinpath(build, "zephyr", "zephyr.dts")
  local header = vim.fs.joinpath(build, "zephyr", "include", "generated", "zephyr", "devicetree_generated.h")
  if vim.fn.filereadable(dts) == 1 and vim.fn.filereadable(header) == 1 then
    return dts, header
  end
end

local function loaded_buf(path)
  path = vim.fn.fnamemodify(path, ":p")
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) and vim.api.nvim_buf_get_name(buf) == path then
      return buf
    end
  end
end

local function fingerprint(path)
  local stat = uv.fs_stat(path)
  if not stat or stat.type ~= "file" then
    error("File missing: " .. path, 0)
  end
  local sig =
    table.concat({ stat.size, stat.mtime.sec, stat.mtime.nsec, stat.ctime.sec, stat.ctime.nsec, stat.ino }, ":")
  local buf = loaded_buf(path)
  if buf and vim.bo[buf].modified then
    return sig .. ":buffer:" .. buf .. ":" .. vim.api.nvim_buf_get_changedtick(buf), buf
  end
  return sig
end

local function read_lines(path, buf)
  return buf and vim.api.nvim_buf_get_lines(buf, 0, -1, false) or vim.fn.readfile(path)
end

local function build_data(build)
  build = normalize(build)
  local dts, header = build_files(build)
  if not dts then
    error("Build is missing generated Devicetree files: " .. build, 0)
  end
  local header_sig, header_buf = fingerprint(header)
  local dts_sig, dts_buf = fingerprint(dts)
  local entry = builds[build]
  if entry and entry.header_sig == header_sig and entry.dts_sig == dts_sig then
    entry.used = uv.hrtime()
    return entry
  end
  local defines, nodes, bindings, id = {}, {}, {}, nil
  for _, line in ipairs(read_lines(header, header_buf)) do
    if line:find("Node identifier:", 1, true) then
      id = line:match("Node identifier:%s*([%w_]+)")
    elseif id and line:match("^%s*%*/") then
      id = nil
    elseif id then
      bindings[id] = line:match("^%s*%*%s+(.+%.yaml)%s*$") or bindings[id]
    end
    local name, value = line:match("^#define%s+([%w_]+)%s+(.+)$")
    if name then
      defines[name] = value
    end
  end
  -- Mask once and index nodes and their direct properties in one pass.
  local stack = {}
  local raw = read_lines(dts, dts_buf)
  local masked = vim.split(mask(table.concat(raw, "\n")), "\n", { plain = true })
  for index, line in ipairs(masked) do
    local declaration = line:match("^%s*(.-)%s*{%s*$")
    if declaration then
      local name = vim.trim(declaration:gsub("[%w_]+%s*:%s*", ""))
      local parent = stack[#stack]
      local path = name == "/" and "/" or ((parent and parent.path ~= "/" and parent.path or "") .. "/" .. name)
      local node = { path = path, line = index, properties = {}, ordered = {} }
      nodes[path], stack[#stack + 1] = node, node
    elseif line:match("^%s*};") then
      stack[#stack] = nil
    elseif stack[#stack] then
      local property = line:match("^%s*([%w_,#%.+?%-]+)%s*[=;]")
      if property then
        local node = stack[#stack]
        node.properties[property:gsub("[^%w_]", "_")] = index
        local stop = index
        while stop < #raw and not masked[stop]:find(";", 1, true) and stop - index < 64 do
          stop = stop + 1
        end
        local ending = masked[stop]:find(";", 1, true)
        local value = "true"
        if line:find("=", 1, true) then
          local text = table.concat(raw, " ", index, stop)
          value = ending and vim.trim(text:sub(line:find("=", 1, true) + 1, #text - #raw[stop] + ending - 1))
            or "Unavailable"
        end
        node.ordered[#node.ordered + 1] = { name = property, value = value:gsub("%s+", " "), comment = raw[stop] }
      end
    end
  end
  if header_sig ~= fingerprint(header) or dts_sig ~= fingerprint(dts) then
    error("Devicetree files changed while reading; retry after the build finishes.", 0)
  end
  return remember(builds, build, {
    header_sig = header_sig,
    dts_sig = dts_sig,
    defines = defines,
    bindings = bindings,
    raw = raw,
    nodes = nodes,
    dts = dts,
    header = header,
  }, 4)
end

-- Requests are scoped to the originating cursor/buffer/window, including menus.
local function alive(request)
  return request.id == generation
    and vim.api.nvim_win_is_valid(request.win)
    and vim.api.nvim_get_current_win() == request.win
    and vim.api.nvim_win_get_buf(request.win) == request.buf
    and vim.api.nvim_buf_get_changedtick(request.buf) == request.tick
    and vim.deep_equal(vim.api.nvim_win_get_cursor(request.win), request.cursor)
    and vim.g.zephyr_build_dir == request.setting
end

local function cancel()
  generation = generation + 1
  if active_job then
    active_job:kill(15)
    active_job = nil
  end
end

local function run(request, command, callback)
  local job
  local ok, err = pcall(function()
    job = vim.system(
      command,
      { timeout = 15000 },
      vim.schedule_wrap(function(result)
        if active_job == job then
          active_job = nil
        end
        if alive(request) then
          callback(result)
        end
      end)
    )
  end)
  if not ok then
    notify("Could not start search: " .. tostring(err), vim.log.levels.ERROR)
    return
  end
  active_job = job
end

local function open_target(request, path, line, signature)
  if not alive(request) then
    return
  end
  local loaded = loaded_buf(path) ~= nil
  if not loaded and vim.fn.filereadable(path) ~= 1 then
    notify("Search result no longer exists; press Space z d to search again.", vim.log.levels.WARN)
    return
  end
  vim.cmd.edit(vim.fn.fnameescape(path))
  -- Rebuilds may replace a file that is already loaded in a hidden buffer.
  if loaded and signature and not vim.bo.modified and vim.b.zephyr_dts_signature ~= signature then
    vim.cmd("silent edit!")
  end
  if signature then
    vim.b.zephyr_dts_signature = signature
  end
  if line > vim.api.nvim_buf_line_count(0) then
    notify("Search result changed; press Space z d to search again.", vim.log.levels.WARN)
    return
  end
  vim.api.nvim_win_set_cursor(0, { line, 0 })
  vim.cmd("normal! zz")
end

function M.instances(defines, compatibility)
  local instances = {}
  for name, node in pairs(defines) do
    local index, compat = name:match("^DT_N_INST_(%d+)_(.+)$")
    if index and compat == compatibility and defines[node .. "_STATUS_okay"] == "1" then
      instances[#instances + 1] = { index = tonumber(index), node = node }
    end
  end
  table.sort(instances, function(a, b)
    return a.index < b.index
  end)
  return instances
end

local function jump_build(request, build)
  if not alive(request) then
    return
  end
  local ok, data = pcall(build_data, build)
  if not ok then
    notify(tostring(data), vim.log.levels.ERROR)
    return
  end
  local defines = data.defines
  local function resolve(spec, done)
    if spec.macro then
      done(defines[spec.macro] or spec.macro)
    elseif spec.parent then
      resolve(spec.parent, function(parent)
        done(parent .. "_S_" .. spec.child)
      end)
    elseif not spec.compat then
      notify("DT_DRV_COMPAT was not found in the current file.", vim.log.levels.ERROR)
    elseif spec.instance:match("^%d+$") then
      done(defines["DT_N_INST_" .. spec.instance .. "_" .. spec.compat] or "")
    else
      local instances = M.instances(defines, spec.compat)
      if #instances == 0 then
        notify("No enabled instances found for " .. spec.compat, vim.log.levels.ERROR)
      elseif #instances == 1 then
        done(instances[1].node)
      else
        vim.ui.select(instances, {
          prompt = "Select an instance for " .. spec.instance .. " (" .. spec.compat .. "):",
          format_item = function(item)
            return item.index .. ": " .. (defines[item.node .. "_PATH"] or item.node)
          end,
        }, function(item)
          if item and alive(request) then
            done(item.node)
          end
        end)
      end
    end
  end
  resolve(request.parsed.node, function(node)
    if not alive(request) then
      return
    end
    local stable, header_sig, dts_sig = pcall(function()
      return fingerprint(data.header), fingerprint(data.dts)
    end)
    if not stable or header_sig ~= data.header_sig or dts_sig ~= data.dts_sig then
      notify("Build data changed during selection; press Space z d again.", vim.log.levels.WARN)
      return
    end
    local path = (defines[node .. "_PATH"] or ""):match('^"([^"]+)"')
    local target = path and data.nodes[path]
    if not target then
      notify("Unable to resolve node: " .. request.parsed.original, vim.log.levels.ERROR)
      return
    end
    local property = request.parsed.property
    if property and not target.properties[property] then
      notify("Node has no property: " .. property, vim.log.levels.WARN)
    end
    open_target(request, data.dts, property and target.properties[property] or target.line, data.dts_sig)
  end)
end

local function token_pattern(token)
  -- C tokens normalize DTS punctuation to underscores; keep all candidates.
  return (token:gsub("([^%w_])", "\\%1"):gsub("_", "[-_,.@+?]"))
end

local function source_pattern(spec)
  if spec.child then
    return "(^|[[:space:]])" .. token_pattern(spec.child) .. "[[:space:]]*\\{"
  elseif spec.compat then
    return '"' .. token_pattern(spec.compat) .. '"'
  elseif spec.kind == "DT_NODELABEL" then
    local name = token_pattern(spec.name)
    return "(^|[[:space:]])" .. name .. "[[:space:]]*:|&" .. name .. "[[:space:]]*\\{"
  elseif spec.kind == "DT_ALIAS" or spec.kind == "DT_CHOSEN" then
    return "^[[:space:]]*" .. token_pattern(spec.name) .. "[[:space:]]*="
  elseif spec.kind == "DT_PATH" then
    if spec.name == "/" then
      return "^[[:space:]]*/[[:space:]]*\\{"
    end
    return "(^|[[:space:]])" .. token_pattern(spec.name) .. "[[:space:]]*\\{"
  end
end

local function source_roots(root)
  local roots = { root }
  local base = vim.env.ZEPHYR_BASE
  if not base or base == "" then
    local west = vim.fs.find(".west", { path = root, upward = true, type = "directory", limit = 1 })[1]
    if west then
      base = vim.fs.joinpath(vim.fs.dirname(west), "zephyr")
    end
  end
  if base and base ~= "" then
    for _, name in ipairs({ "dts", "boards" }) do
      local path = normalize(vim.fs.joinpath(base, name))
      local stat = uv.fs_stat(path)
      if stat and stat.type == "directory" and path ~= root and path:sub(1, #root + 1) ~= root .. "/" then
        roots[#roots + 1] = path
      end
    end
  end
  return roots
end

local function source_command(root, pattern)
  if not pattern then
    notify(
      "No build data; this expression cannot be resolved from source. Configure the board with --cmake-only.",
      vim.log.levels.WARN
    )
    return
  end
  if vim.fn.executable("rg") ~= 1 then
    notify("Source lookup requires ripgrep; rerun setup.", vim.log.levels.ERROR)
    return
  end
  local command = {
    "rg",
    "--no-config",
    "--json",
    "--ignore-case",
    "--hidden",
    "--no-ignore",
    "--glob",
    "!.git/**",
    "--glob",
    "*.dts",
    "--glob",
    "*.dtsi",
    "--glob",
    "*.overlay",
    "--glob",
    "!zephyr.dts",
    "--",
    pattern,
  }
  vim.list_extend(command, source_roots(root))
  return command
end

local function sort_candidates(candidates, root)
  table.sort(candidates, function(a, b)
    local a_local = a.path:sub(1, #root + 1) == root .. "/"
    local b_local = b.path:sub(1, #root + 1) == root .. "/"
    if a_local ~= b_local then
      return a_local
    end
    return a.path == b.path and a.line < b.line or a.path < b.path
  end)
end

local function source_candidates(request)
  local command = source_command(request.root, source_pattern(request.parsed.node))
  if not command then
    return
  end
  run(request, command, function(result)
    if result.code ~= 0 and result.code ~= 1 then
      notify("Source search failed: " .. (result.stderr or ""), vim.log.levels.ERROR)
      return
    end
    local candidates = {}
    for line in (result.stdout or ""):gmatch("[^\n]+") do
      local ok, item = pcall(vim.json.decode, line)
      if ok and item.type == "match" then
        local data = item.data
        local path = data.path.text or vim.base64.decode(data.path.bytes)
        local text = data.lines.text or vim.base64.decode(data.lines.bytes)
        candidates[#candidates + 1] = { path = path, line = data.line_number, text = vim.trim(text) }
      end
    end
    sort_candidates(candidates, request.root)
    if #candidates == 0 then
      notify(
        "No generated build or source candidates found. Select the app/board or set ZEPHYR_BASE.",
        vim.log.levels.WARN
      )
      return
    end
    -- Even one match is a candidate, not a resolved board/overlay/instance.
    vim.ui.select(candidates, {
      prompt = "Source candidates (board/overlay not resolved):",
      format_item = function(item)
        return (vim.fs.relpath(request.root, item.path) or item.path) .. ":" .. item.line .. ": " .. item.text
      end,
    }, function(item)
      if item then
        open_target(request, item.path, item.line)
      end
    end)
  end)
end

local function select_build(request, entry)
  if not alive(request) then
    return
  end
  if entry.selected and build_files(entry.selected) then
    jump_build(request, entry.selected)
    return
  end
  local valid = {}
  for _, build in ipairs(entry.paths) do
    if build_files(build) then
      valid[#valid + 1] = build
    end
  end
  if #valid == 0 then
    source_candidates(request)
  elseif #valid == 1 then
    entry.selected = valid[1]
    jump_build(request, valid[1])
  else
    vim.ui.select(valid, { prompt = "Select a Zephyr build:" }, function(build)
      if build and alive(request) then
        entry.selected = build
        jump_build(request, build)
      end
    end)
  end
end

local function scan(request, callback)
  local finder = vim.fn.executable("fd") == 1 and "fd" or (vim.fn.executable("fdfind") == 1 and "fdfind" or nil)
  local command = finder
      and {
        finder,
        "--hidden",
        "--no-ignore",
        "--type",
        "f",
        "--absolute-path",
        "--print0",
        "--exclude",
        ".git",
        "^zephyr[.]dts$",
        request.root,
      }
    or {
      "find",
      request.root,
      "-type",
      "d",
      "-name",
      ".git",
      "-prune",
      "-o",
      "-type",
      "f",
      "-name",
      "zephyr.dts",
      "-print0",
    }
  run(request, command, function(result)
    if result.code ~= 0 then
      notify("Build search failed: " .. (result.stderr or ""), vim.log.levels.ERROR)
      return
    end
    local paths, seen = {}, {}
    for _, dts in ipairs(vim.split(result.stdout or "", "\0", { plain = true, trimempty = true })) do
      if dts:match("/zephyr/zephyr%.dts$") then
        local build = normalize(vim.fs.dirname(vim.fs.dirname(dts)))
        if not seen[build] and build_files(build) then
          paths[#paths + 1], seen[build] = build, true
        end
      end
    end
    table.sort(paths)
    callback(paths)
  end)
end

local function discover(request)
  local entry = projects[request.root]
  if entry then
    entry.used = uv.hrtime()
    if entry.selected and build_files(entry.selected) then
      jump_build(request, entry.selected)
      return
    end
    local any = false
    for _, build in ipairs(entry.paths) do
      if build_files(build) then
        any = true
        break
      end
    end
    -- Negative results expire so a newly created build can be found naturally.
    if any or uv.now() - entry.scanned < 2000 then
      select_build(request, entry)
      return
    end
  end
  scan(request, function(paths)
    entry = remember(projects, request.root, { paths = paths, scanned = uv.now() }, 8)
    select_build(request, entry)
  end)
end

local function context(buf)
  return {
    id = generation,
    buf = buf,
    win = vim.api.nvim_get_current_win(),
    cursor = vim.api.nvim_win_get_cursor(0),
    tick = vim.api.nvim_buf_get_changedtick(buf),
    root = project_root(),
    setting = vim.g.zephyr_build_dir,
  }
end

function M.select_build()
  cancel()
  local request = context(vim.api.nvim_get_current_buf())
  if request.setting and request.setting ~= "" then
    notify("Clear vim.g.zephyr_build_dir before switching the project build.", vim.log.levels.WARN)
    return
  end
  scan(request, function(paths)
    require("zephyr-build").select(request.root, paths, function()
      return alive(request)
    end)
  end)
end

function M.jump()
  cancel()
  local buf = vim.api.nvim_get_current_buf()
  local parsed = expression_at_cursor(buf)
  if not parsed then
    notify("No supported Devicetree expression found at the cursor.", vim.log.levels.ERROR)
    return
  end
  local request = context(buf)
  request.parsed = parsed
  local configured = request.setting
  if configured and configured ~= "" then
    local build = normalize(configured:sub(1, 1) == "/" and configured or vim.fs.joinpath(request.root, configured))
    if build_files(build) then
      jump_build(request, build)
    else
      source_candidates(request)
    end
    return
  end
  local database = vim.fs.joinpath(request.root, "compile_commands.json")
  local stat = uv.fs_lstat(database)
  if stat and stat.type == "link" then
    local resolved = uv.fs_realpath(database)
    local build = resolved and vim.fs.dirname(resolved)
    if build and build_files(build) then
      jump_build(request, build)
    else
      source_candidates(request)
    end
    return
  end
  discover(request)
end

-- The inspector reads the same snapshot as Space z d, without moving the cursor.
M.mask, M.arguments, M.parse_node = mask, arguments, parse_node
M.expressions, M.property_macros = expressions, property_macros
M.loaded_buf, M.sort_candidates = loaded_buf, sort_candidates

function M.inspector_build(buf, skip_tree)
  local root = project_root(buf)
  local setting = vim.g.zephyr_build_dir
  local db = uv.fs_realpath(root .. "/compile_commands.json")
  local build = db and vim.fs.dirname(db)
  if (not build or not build_files(build)) and projects[root] and projects[root].selected then
    build = projects[root].selected
  end
  if setting and setting ~= "" then
    build = normalize(setting:sub(1, 1) == "/" and setting or vim.fs.joinpath(root, setting))
  end
  if not skip_tree and build and build_files(build) then
    local ok, data = pcall(build_data, build)
    if ok then
      return root, build, data
    end
  end
  return root, build
end

function M.candidate_command(root, spec)
  local pattern = source_pattern(spec)
  if pattern and vim.fn.executable("rg") == 1 then
    return source_command(root, pattern)
  end
end

function M.clear_snapshots()
  buffers, builds = {}, {}
end

function M.refresh()
  cancel()
  projects, buffers, builds = {}, {}, {}
  notify("Devicetree caches cleared; press Space z d to search/select again.")
end

return M
