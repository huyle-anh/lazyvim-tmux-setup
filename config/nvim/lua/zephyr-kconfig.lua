-- SPDX-License-Identifier: Apache-2.0
-- Read Zephyr's saved build data without running project Kconfig scripts.
local M = {}
local uv = vim.uv
local cache

local function stamp(path)
  local stat = uv.fs_stat(path)
  if stat and stat.type == "file" and stat.size <= 4194304 then
    return { stat.ino, stat.size, stat.mtime, stat.ctime }
  end
end

local function read(path)
  if stamp(path) then
    local ok, lines = pcall(vim.fn.readfile, path)
    if ok then
      return lines
    end
  end
  return {}
end

-- Runs in a libuv worker. Only index files listed by this build.
local function index_sources(manifest)
  local index = {}
  local files = io.open(manifest, "r")
  if not files then
    return
  end
  for path in files:lines() do
    local stat = vim.uv.fs_stat(path)
    if stat and stat.type == "file" and stat.size <= 4194304 then
      local file = io.open(path, "r")
      if file then
        local row = 0
        for line in file:lines() do
          row = row + 1
          local name = line:match("^%s*config%s+([%w_]+)%s*$")
            or line:match("^%s*menuconfig%s+([%w_]+)%s*$")
            or line:match("^%s*configdefault%s+([%w_]+)%s*$")
          if name then
            index[name] = index[name] or {}
            table.insert(index[name], { path, row })
          end
        end
        file:close()
      end
    end
  end
  files:close()
  return vim.mpack.encode(index)
end

local function build(buf)
  local db = vim.fs.find("compile_commands.json", {
    path = vim.fs.dirname(vim.api.nvim_buf_get_name(buf)),
    upward = true,
  })[1]
  local resolved = db and uv.fs_realpath(db)
  if not resolved then
    return
  end
  local dir = vim.fs.dirname(resolved) .. "/zephyr/"
  local config, trace, manifest = dir .. ".config", dir .. ".config-trace.json", dir .. "kconfig/sources.txt"
  local key = { dir, stamp(config), stamp(trace), stamp(manifest) }
  if not key[2] then
    return
  end
  if cache and vim.deep_equal(cache.key, key) then
    return cache
  end
  local data = { key = key, config = config, options = {}, trace = {}, manifest = manifest }
  for _, line in ipairs(read(config)) do
    local name, value = line:match("^(CONFIG_[%w_]+)=(.*)$")
    if name then
      data.options[name] = value
    else
      local disabled = line:match("^# (CONFIG_[%w_]+) is not set$")
      if disabled then
        data.options[disabled] = "Not set (n)"
      end
    end
  end
  if key[3] then
    local ok, rows = pcall(vim.json.decode, table.concat(read(trace), "\n"))
    if ok and type(rows) == "table" then
      for _, row in ipairs(rows) do
        if type(row) == "table" and type(row[1]) == "string" then
          data.trace[row[1]] = row
        end
      end
    end
  end
  cache = data
  return data
end

local function definitions(data, symbol, callback)
  if not data.key[4] then
    return callback({})
  end
  if data.index then
    return callback(data.index[symbol] or {})
  end
  if not data.waiting then
    data.waiting = {}
    data.worker = uv.new_work(
      index_sources,
      vim.schedule_wrap(function(bytes)
        data.index = bytes and vim.mpack.decode(bytes) or {}
        local waiting = data.waiting
        data.waiting, data.worker = nil, nil
        for _, fn in ipairs(waiting) do
          fn()
        end
      end)
    )
    data.worker:queue(data.manifest)
  end
  table.insert(data.waiting, function()
    callback(data.index[symbol] or {})
  end)
end

-- Show declared clauses and enclosing file-local guards. The build trace
-- supplies the actual origin, even when several architectures set defaults.
local types = { int = true, hex = true, bool = true, string = true, tristate = true }
local function declaration(lines, row)
  local conditions, fields, help = {}, {}, {}
  local i, indent = 0, nil
  while i < #lines do
    i = i + 1
    local line = lines[i]
    local depth = #line:match("^%s*"):gsub("\t", "        ")
    if indent and line:match("%S") and depth <= indent then
      indent = nil
    end
    if indent then
      if i == row then
        return
      end
      if i > row and line:match("%S") then
        help[#help + 1] = vim.trim(line)
      end
    else
      while line:sub(-1) == "\\" and i < #lines do
        i = i + 1
        line = line:sub(1, -2) .. vim.trim(lines[i])
      end
      local key, value = line:match("^%s*([%w_]+)%s*(.*)")
      if key == "help" then
        indent = depth
      elseif i < row then
        if key == "if" then
          table.insert(conditions, value)
        elseif key == "endif" then
          table.remove(conditions)
        end
      elseif i > row and key then
        if key == "default" or key == "range" then
          fields[#fields + 1] = key .. "  " .. value
        elseif key == "depends" then
          conditions[#conditions + 1] = value:gsub("^on%s+", "")
        elseif types[key] then
          fields[#fields + 1] = "type  " .. key .. (value ~= "" and "  " .. value or "")
        elseif
          not vim.tbl_contains({ "select", "imply", "prompt", "option", "visible", "def_bool", "def_tristate" }, key)
        then
          break
        end
      end
    end
  end
  for _, expr in ipairs(conditions) do
    fields[#fields + 1] = "depends on  " .. expr
  end
  if #help > 0 then
    vim.list_extend(fields, { "", "HELP", table.concat(help, " ") })
  end
  local summary = (help[1] or ""):lower()
  return fields, summary:match("^total bytes ") or summary:match("^size in bytes ")
end

local function with_units(text)
  local number = tonumber(text)
  if number and number >= 1024 and number % 1024 == 0 then
    return text .. " (" .. number / 1024 .. " KiB)"
  end
  return text
end

local function origin(trace, name, value)
  if not trace then
    return
  end
  local kind, loc = trace[5], trace[6]
  local expected = value == "Not set (n)" and "n" or value
  if type(loc) ~= "table" or type(kind) ~= "string" or type(loc[1]) ~= "string" or type(loc[2]) ~= "number" then
    return
  end
  local line = read(loc[1])[loc[2]]
  if not line then
    return
  end
  if kind == "assign" then
    if
      vim.trim(line) ~= name .. "=" .. value
      and not (expected == "n" and vim.trim(line) == "# " .. name .. " is not set")
    then
      return
    end
  elseif
    trace[4] ~= expected
    or not vim.tbl_contains({ "default", "select", "imply" }, kind)
    or not line:match("^%s*" .. kind .. "%s")
  then
    return
  end
  return loc
end

function M.clear()
  cache = nil
end

function M.inspect(model, info)
  info.config_lines, info.config_links = nil, nil
  local data = build(model.buf)
  if not data then
    return
  end
  local name, generation = info.name, model.generation
  local symbol, value = name:sub(8), data.options[name]
  local trace = data.trace[name]
  local lines, links = {}, {}
  local at = vim.fn.index(info.lines, "VALUE")
  local literal = at >= 0 and info.lines[at + 2] or nil
  if literal and not (info.fallback and value) then
    vim.list_extend(lines, { "VALUE", literal })
  end
  local function section(title, text)
    if #lines > 0 then
      table.insert(lines, "")
    end
    vim.list_extend(lines, { title, text })
  end
  local function link(title, file, row)
    local uri = vim.uri_from_fname(file)
    if not model:watch(uri) then
      return
    end
    local pos = { line = row - 1, character = 0 }
    local root = vim.fs.dirname(vim.fs.dirname(data.config))
    local path = vim.fs.relpath(vim.fs.dirname(root), file) or file
    section(title, path .. ":" .. row)
    links[#lines] = { uri = uri, range = { start = pos, ["end"] = pos } }
  end
  if not model:watch(vim.uri_from_fname(data.config)) then
    return
  end
  if data.key[3] then
    model:watch(vim.uri_from_fname(data.config .. "-trace.json"))
  end
  if data.key[4] then
    model:watch(vim.uri_from_fname(data.manifest))
  end
  local loc = value and origin(trace, name, value)
  if value then
    if literal ~= value then
      section("KCONFIG", value)
    end
    if loc then
      link("ORIGIN (" .. trace[5] .. ")", loc[1], loc[2])
    end
  end
  section("BUILD", data.config)
  info.config_lines, info.config_links = lines, links
  local function append_macro()
    if info.fallback then
      return
    end
    local first = vim.fn.index(info.lines, "DEFINITION")
    if first < 0 then
      first = 0
    end
    lines[#lines + 1] = ""
    vim.list_extend(lines, info.lines, first + 1)
  end
  definitions(data, symbol, function(found)
    if model.generation ~= generation or model.info ~= info or not model:valid() or build(model.buf) ~= data then
      return
    end
    local ordered = {}
    for _, item in ipairs(found) do
      if loc and loc[1] == item[1] and item[2] <= loc[2] then
        table.insert(ordered, 1, item)
      else
        table.insert(ordered, item)
      end
    end
    for i, item in ipairs(ordered) do
      if i > 8 then
        lines[#lines + 1] = "More declarations omitted"
        break
      end
      local file, row = item[1], item[2]
      local source = read(file)
      local line = source[row] or ""
      local key, token = line:match("^%s*(%w+)%s+([%w_]+)%s*$")
      if token == symbol and vim.tbl_contains({ "config", "menuconfig", "configdefault" }, key) then
        local fields, bytes = declaration(source, row)
        if fields then
          link(key == "configdefault" and "KCONFIG DEFAULT" or "KCONFIG DEFINITION", file, row)
          if bytes and #found == 1 then
            if lines[2] == value then
              lines[2] = with_units(value)
            end
            for j, field in ipairs(fields) do
              fields[j] = field:gsub("^default  (%d+)$", function(n)
                return "default  " .. with_units(n)
              end)
            end
          end
          vim.list_extend(lines, fields)
        end
      end
    end
    append_macro()
    model:changed("kconfig")
  end)
end

return M
