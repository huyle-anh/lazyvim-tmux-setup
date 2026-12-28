-- SPDX-License-Identifier: Apache-2.0
-- Zephyr-specific views for the existing call graph window.
local M = {}
local dt = require("zephyr-devicetree")
local uv = vim.uv
local unavailable = "Unavailable"

local function read(path)
  local stat = path and uv.fs_stat(path)
  if stat and stat.type == "file" and stat.size < 4194304 then
    local buf = dt.loaded_buf(path)
    if buf and vim.bo[buf].modified then
      return vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    end
    local ok, lines = pcall(vim.fn.readfile, path)
    if ok then
      return lines
    end
  end
  return {}
end

local function location(file, row)
  if not file or not row then
    return
  end
  local pos = { line = row - 1, character = 0 }
  return { uri = vim.uri_from_fname(file), range = { start = pos, ["end"] = pos } }
end

local function add(rows, text, target, children)
  local row = { text = text, location = target, children = children }
  rows[#rows + 1] = row
  return row
end

local function field(rows, key, value, target)
  add(rows, ("%-12s%s"):format(key, value or unavailable), target)
end

local function group(rows, title, items)
  add(rows, "")
  add(rows, title)
  if #items == 0 then
    add(rows, "└─ " .. unavailable)
  end
  for i, item in ipairs(items) do
    add(rows, (i == #items and "└─ " or "├─ ") .. item.text, item.location)
  end
end

local function file_item(rows, file, row)
  add(rows, vim.fs.basename(file) .. ":" .. row, location(file, row))
end

local function normalize_token(s)
  return s:lower():gsub("[^%w_]", "_")
end

local function parse(text, compat, first, name)
  local body = text:match("^%s*(%b())", first + #name)
  if not body then
    return
  end
  local args = dt.arguments(body:sub(2, -2))
  local entry = { name = name, args = args }
  local expr = name .. body
  if name == "SYS_INIT" or name == "SYS_INIT_NAMED" then
    entry.init = true
    entry.system = true
    return entry
  elseif name == "DEVICE_DT_INST_DEFINE" or name == "DEVICE_DT_DEFINE" then
    entry.init = true
    expr = name == "DEVICE_DT_INST_DEFINE" and "DT_DRV_INST(" .. args[1] .. ")" or args[1]
  elseif
    name == "DEVICE_DT_GET"
    or name == "DEVICE_DT_GET_OR_NULL"
    or name == "DEVICE_DT_INST_GET"
    or dt.property_macros[name]
    or name:match("^DT_REG_ADDR")
    or name:match("^DT_IRQN")
    or name:match("^DT_INST_REG_ADDR")
    or name:match("^DT_INST_IRQN")
  then
    expr = name:find("INST_", 1, true) and "DT_DRV_INST(" .. args[1] .. ")" or args[1]
    entry.property = dt.property_macros[name] and args[2]
      or name:find("REG_ADDR") and "reg"
      or name:find("IRQN") and "interrupts"
      or nil
  end
  if expr:match("^[%a_][%w_]*$") then
    local prefix = "\n" .. text:sub(1, first - 1)
    local alias
    for value in prefix:gmatch("\n%s*#%s*define%s+" .. expr .. "[ \t]+(DT_[%w_]+%s*%b())") do
      if alias and alias ~= value then
        return
      end
      alias = value
    end
    expr = alias or expr
  end
  entry.node = dt.parse_node(expr, compat)
  if entry.init or entry.node then
    return entry
  end
end

-- Only a foreach expansion identifies which symbolic instance IDs are active.
local function foreach_instance(raw, text, pos, spec)
  if not spec or not spec.instance or spec.instance:match("^%d+$") then
    return false
  end
  local start = pos
  repeat
    start = start - 1
  until start == 0 or (raw:sub(start, start) == "\n" and raw:sub(start - 1, start - 1) ~= "\\")
  local wrapper = text:match("^%s*#%s*define%s+([%w_]+)%(%s*" .. spec.instance .. "%s*%)", start + 1)
  return wrapper and text:match("%f[%w_]DT_INST_FOREACH_STATUS_OKAY%s*%(%s*" .. wrapper .. "%s*%)")
end

local function resolve(spec, defs, foreach)
  if not spec then
    return
  end
  if spec.macro then
    return defs[spec.macro] or spec.macro
  end
  if spec.parent then
    local parent = resolve(spec.parent, defs, foreach)
    return parent and parent .. "_S_" .. spec.child
  end
  if spec.compat then
    if spec.instance:match("^%d+$") then
      return defs["DT_N_INST_" .. spec.instance .. "_" .. spec.compat], spec.instance
    end
    if not foreach then
      return
    end
    local instances = dt.instances(defs, spec.compat)
    if #instances == 1 then
      return instances[1].node, tostring(instances[1].index)
    end
    return nil, nil, instances
  end
end

local function build_paths(root, build)
  local paths = { base = root, app = root }
  if not build then
    return paths
  end
  for _, line in ipairs(read(build .. "/CMakeCache.txt")) do
    paths.base = line:match("^ZEPHYR_BASE:[^=]+=(.+)") or paths.base
    paths.app = line:match("^APPLICATION_SOURCE_DIR:[^=]+=(.+)") or paths.app
    paths.dir = line:match("^APPLICATION_CONFIG_DIR:[^=]+=(.+)") or paths.dir
  end
  return paths
end

-- Generated comments use workspace-relative paths. Relative overlays can
-- also be reported relative to the build rather than the application.
local function source_file(ctx, name)
  if name:sub(1, 1) == "/" then
    return uv.fs_realpath(name)
  end
  local paths = ctx.paths
  for _, base in ipairs({ vim.fs.dirname(paths.base), paths.base, ctx.root, ctx.build }) do
    local file = uv.fs_realpath(base .. "/" .. name)
    if file then
      return file
    end
  end
  if name:match("%.overlay$") then
    local relative = name:match("/zephyr/(.+%.overlay)$") or name
    local deps = read(ctx.data.dts .. ".d")
    for _, line in ipairs(deps) do
      if vim.trim(line:gsub("\\%s*$", "")) == relative then
        return uv.fs_realpath((paths.dir or paths.app) .. "/" .. relative)
      end
    end
  end
end

local function binding(ctx, id)
  local path = ctx.data.bindings[id]
  if not path then
    return
  end
  path = path:gsub("^%$ZEPHYR_BASE/", function()
    return ctx.paths.base .. "/"
  end)
  if path:sub(1, 1) == "/" then
    return uv.fs_realpath(path)
  end
  local suffix = path:match("(/dts/bindings/.*)$") or "/" .. path
  local found
  for _, file in ipairs(read(ctx.build .. "/zephyr/dts_bindings_used.txt")) do
    if vim.endswith(file, suffix) then
      if found and found ~= file then
        return
      end
      found = file
    end
  end
  return found and uv.fs_realpath(found)
end

local function sources(ctx, target, label)
  local items, seen, raw = {}, {}, ctx.data.raw
  local function add_source(name, num)
    local file = name and source_file(ctx, name)
    if not file or seen[file] then
      return
    end
    local lines = read(file)
    local row = tonumber(num)
    if not lines[row] then
      return
    end
    -- Prefer the start of a verified override block over its first property.
    for i = row, 1, -1 do
      if lines[i]:match("^%s*&" .. vim.pesc(label) .. "%s*{") then
        row = i
        break
      end
      if lines[i]:find("[{}]") then
        break
      end
    end
    seen[file] = true
    file_item(items, file, row)
  end
  add_source((raw[target.line - 1] or ""):match("defined in (.-):(%d+) %*/"))
  for _, prop in ipairs(target.ordered) do
    add_source(prop.comment:match("/%* in (.-):(%d+) %*/"))
  end
  return items
end

local function numeric(def)
  return def and tonumber(def:match("^(0[xX]%x+)") or def:match("^(%d+)"))
end

local function node_rows(ctx, id, property)
  local data = ctx.data
  local defs = data.defines
  local function get(suffix)
    return defs[id .. "_" .. suffix]
  end
  local path = (get("PATH") or ""):match('^"([^"]+)"')
  local target = data.nodes[path]
  if not target then
    return
  end
  local dest = location(data.dts, target.line)
  local function prop(name)
    return location(data.dts, target.properties[name])
  end
  local label = (get("FOREACH_NODELABEL") or ""):match("fn%(([%w_]+)%)")
    or data.raw[target.line]:match("^%s*([%w_]+):")
    or vim.fs.basename(path)
  local status = (get("P_status") or ""):match('"([^"]+)"')
    or (get("STATUS_okay") == "1" and "okay")
    or (get("STATUS_disabled") == "1" and "disabled")
  local compatible = {}
  for name in (get("P_compatible") or ""):gmatch('"([^"]+)"') do
    compatible[#compatible + 1] = name
  end
  local addresses, irqs = {}, {}
  for i = 0, 63 do
    local value = get("REG_IDX_" .. i .. "_VAL_ADDRESS")
    if not value then
      break
    end
    local hex = value:match("0[xX](%x+)")
    local n = numeric(value)
    addresses[#addresses + 1] = hex and "0x" .. hex:upper() or n and n < 2 ^ 53 and ("0x%X"):format(n) or unavailable
  end
  for i = 0, 63 do
    local irq = numeric(get("IRQ_IDX_" .. i .. "_VAL_irq"))
    if not irq then
      break
    end
    irqs[#irqs + 1] = irq
  end
  local rows, properties = {}, {}
  field(rows, "Node", label, dest)
  field(rows, "Status", status, prop("status"))
  field(rows, "Compatible", #compatible > 0 and table.concat(compatible, ", ") or nil, prop("compatible"))
  field(rows, "Address", #addresses > 0 and table.concat(addresses, ", ") or nil, prop("reg"))
  field(rows, "IRQ", #irqs > 0 and table.concat(irqs, ", ") or nil, prop("interrupts"))
  field(rows, "Path", path, dest)
  for _, p in ipairs(target.ordered) do
    local key = normalize_token(p.name)
    local val = p.value
    if key == "interrupts" and #irqs > 0 then
      val = table.concat(irqs, ", ")
    elseif val:match("^<%s*0x%x+%s*>$") and key ~= "reg" then
      val = tostring(tonumber(val:match("0x%x+")))
    end
    local item = ("%-16s%s"):format(p.name, val)
    add(properties, "  " .. item, prop(key))
    if key == property then
      add(rows, "> " .. item, prop(key))
    end
  end
  group(rows, "SOURCE", sources(ctx, target, label))
  local bindings = {}
  local file = binding(ctx, id)
  if file then
    add(bindings, vim.fs.basename(file), location(file, 1))
  end
  group(rows, "BINDING", bindings)
  return {
    rows = rows,
    props = properties,
    compat = compatible,
    status = status,
    label = label,
    id = id,
    dest = prop(property) or dest,
  }
end

local function priority(ctx, token)
  if not token or not ctx.build or not token:match("^CONFIG_[%w_]+$") then
    return token
  end
  local path = ctx.build .. "/zephyr/.config"
  for i, line in ipairs(read(path)) do
    local val = line:match("^" .. token .. "=(.+)$")
    if val then
      return val, location(path, i)
    end
  end
  return token
end

local function init_rows(ctx, entry, file, source, index)
  local rows, args = {}, entry.args
  local function expand(value)
    if not value then
      return
    end
    if index and entry.node and entry.node.instance and entry.node.instance:match("^[%a_][%w_]*$") then
      value = value:gsub("%s*##%s*" .. entry.node.instance .. "%f[^%w_]", index)
    end
    return vim.trim(value:gsub("%s+", " "))
  end
  local function name_target(name)
    if not name or not name:match("^[%a_][%w_]*$") then
      return
    end
    local found
    for pos in source:gmatch("()%f[%w_]" .. name .. "%s*%b()%s*{") do
      if found then
        return
      end
      found = location(file, select(2, source:sub(1, pos):gsub("\n", "")) + 1)
    end
    return found
  end
  local offset = entry.name == "SYS_INIT_NAMED" and 1 or 0
  local fn = expand(args[entry.system and 1 + offset or 2])
  field(rows, "Function", fn, name_target(fn))
  field(rows, "Level", expand(args[entry.system and 2 + offset or 6]))
  local token = expand(args[entry.system and 3 + offset or 7])
  local value, link = priority(ctx, token)
  field(rows, "Priority", value, link)
  if not entry.system then
    if entry.node and entry.node.instance then
      field(rows, "Instance", index or entry.node.instance)
    end
    field(rows, "Data", expand(args[4]))
    field(rows, "Config", expand(args[5]))
    field(rows, "Driver API", expand(args[8]))
  end
  if link then
    add(rows, "KCONFIG", nil, { { text = "  " .. token .. "=" .. value, location = link } })
  end
  return rows
end

-- Index compiled translation units off the main thread, once per database.
local function driver_index(db)
  local function load(path, limit)
    local stat = vim.uv.fs_stat(path)
    if not stat or stat.type ~= "file" or stat.size > limit then
      return
    end
    local handle = io.open(path, "r")
    if not handle then
      return
    end
    local content = handle:read("*a")
    handle:close()
    return content
  end
  local ok, commands = pcall(vim.json.decode, load(db, 67108864) or "")
  local result, seen = {}, {}
  if ok and type(commands) == "table" then
    for _, cmd in ipairs(commands) do
      local path = type(cmd) == "table" and cmd.file
      if type(path) == "string" and path:match("%.[cC][%w]*$") then
        if path:sub(1, 1) ~= "/" and type(cmd.directory) == "string" then
          path = cmd.directory .. "/" .. path
        end
        path = vim.uv.fs_realpath(path)
        if path and not seen[path] then
          seen[path] = true
          local content = load(path, 4194304)
          if content and content:find("DT_DRV_COMPAT", 1, true) then
            for compat in ("\n" .. content):gmatch("\n[ \t]*#[ \t]*define[ \t]+DT_DRV_COMPAT[ \t]+([%w_]+)") do
              result[compat] = result[compat] or {}
              table.insert(result[compat], path)
            end
          end
        end
      end
    end
  end
  return vim.mpack.encode(result)
end

local function drivers(ctx, callback)
  local db = ctx.build .. "/compile_commands.json"
  local stat = uv.fs_stat(db)
  if not stat then
    return callback({})
  end
  local key = { stat.ino, stat.size, stat.mtime, stat.ctime }
  local cache = ctx.data.drivers
  if not cache or not vim.deep_equal(cache.key, key) then
    cache = { key = key, waiting = {} }
    ctx.data.drivers = cache
    cache.worker = uv.new_work(
      driver_index,
      vim.schedule_wrap(function(bytes)
        cache.index = bytes and vim.mpack.decode(bytes) or {}
        local waiting = cache.waiting
        cache.worker, cache.waiting = nil, nil
        for _, fn in ipairs(waiting) do
          fn(cache.index)
        end
      end)
    )
    cache.worker:queue(db)
  end
  if cache.index then
    return callback(cache.index)
  end
  table.insert(cache.waiting, callback)
end

local function matches(ctx, node, index)
  local items, seen = {}, {}
  local definitions = ctx.data.defines
  for _, name in ipairs(node.compat) do
    local compat = normalize_token(name)
    for _, file in ipairs(index[compat] or {}) do
      if not seen[file] then
        local raw = table.concat(read(file), "\n")
        local source = dt.mask(raw):gsub("\\\n", " \n")
        local compatible = ("\n" .. source):match("\n%s*#%s*define%s+DT_DRV_COMPAT%s+([%w_]+)")
        if compatible == compat then
          seen[file] = true
          for pos, macro in source:gmatch("()(%f[%w_]DEVICE_DT_[%w_]+)%s*%(") do
            if macro == "DEVICE_DT_INST_DEFINE" or macro == "DEVICE_DT_DEFINE" then
              local entry = parse(source, compat, pos, macro)
              if entry and entry.node then
                local foreach = foreach_instance(raw, source, pos, entry.node)
                local id, n, instances = resolve(entry.node, definitions, foreach)
                for _, inst in ipairs(instances or {}) do
                  if inst.node == node.id then
                    id, n = node.id, tostring(inst.index)
                  end
                end
                if id == node.id then
                  local row = select(2, source:sub(1, pos):gsub("\n", "")) + 1
                  file_item(items, file, row)
                  items[#items].init = init_rows(ctx, entry, file, source, n)
                end
              end
            end
          end
          if #items == 0 or items[#items].location.uri ~= vim.uri_from_fname(file) then
            local pos = source:find("#%s*define%s+DT_DRV_COMPAT%s+" .. compat .. "%f[^%w_]")
            if pos then
              file_item(items, file, select(2, source:sub(1, pos):gsub("\n", "")) + 1)
              items[#items].candidate = true
            end
          end
        end
      end
    end
  end
  return items
end

local function watch(model, rows)
  for _, row in ipairs(rows) do
    if row.location then
      model:watch(row.location.uri)
    end
    if row.children then
      watch(model, row.children)
    end
  end
end

local function show_node(node, drivers, loading, init)
  local rows = vim.list_slice(node.rows, 1)
  if loading then
    group(rows, "DRIVER", { { text = "Loading..." } })
  else
    local candidates = #drivers > 1 or drivers[1] and drivers[1].candidate
    group(rows, candidates and "DRIVER CANDIDATES" or "DRIVER", drivers)
  end
  add(rows, "")
  if #node.props > 0 then
    add(rows, "PROPERTIES", nil, node.props)
  end
  if not init and #drivers == 1 and drivers[1].init then
    add(rows, "INITIALIZATION", nil, drivers[1].init)
  end
  return rows
end

local function candidates(model, ctx, info, entry, update)
  local command = dt.candidate_command(ctx.root, entry.node)
  if not command then
    return
  end
  model.inspector_job = vim.system(
    command,
    { timeout = 6000 },
    vim.schedule_wrap(function(result)
      if model.info ~= info or not model:valid() then
        return
      end
      model.inspector_job = nil
      local hits, items = {}, {}
      for line in (result.stdout or ""):gmatch("[^\n]+") do
        local ok, hit = pcall(vim.json.decode, line)
        if ok and hit.type == "match" and hit.data.path.text then
          hits[#hits + 1] = { path = hit.data.path.text, line = hit.data.line_number }
        end
      end
      dt.sort_candidates(hits, ctx.root)
      for i = 1, math.min(#hits, 20) do
        file_item(items, hits[i].path, hits[i].line)
      end
      local rows = { { text = "No generated build. Board and overlays unresolved." } }
      if result.code > 1 then
        add(rows, "Source search failed or timed out.")
      end
      group(rows, "SOURCE CANDIDATES", items)
      if #items == 20 then
        add(rows, "Showing up to 20 matches. Use Space z d for all.")
      end
      update(rows)
    end)
  )
end

function M.inspect(model, params, first, name)
  local source = dt.expressions(model.buf)
  local offset = vim.api.nvim_buf_get_offset(model.buf, params.position.line) + first + 1
  if source.text:sub(offset, offset + #name - 1) ~= name then
    return false
  end
  local entry = parse(source.text, source.compat, offset, name)
  if not entry then
    return false
  end
  local root, build, data = dt.inspector_build(model.buf, entry.system)
  local ctx = { root = root, build = build, data = data, paths = data and build_paths(root, build) }
  local id, instance, multiple
  if data and entry.node then
    model:watch(vim.uri_from_fname(data.dts))
    model:watch(vim.uri_from_fname(data.header))
    id, instance, multiple =
      resolve(entry.node, data.defines, foreach_instance(source.raw, source.text, offset, entry.node))
  end
  local node = id and node_rows(ctx, id, entry.property)
  local file = vim.api.nvim_buf_get_name(model.buf)
  local origin = location(file, params.position.line + 1)
  local dest = not entry.init and node and node.dest or origin
  local info = {
    name = name,
    kind = "macro",
    lines = {},
    location = dest,
    locations = { dest },
    location_kind = "source",
    title = entry.init and "DRIVER INITIALIZATION" or "DEVICETREE",
  }
  local rows = {}
  if entry.init then
    rows = init_rows(ctx, entry, file, source.text, instance)
    if node then
      field(rows, "Device", node.label, node.dest)
      local driver = {}
      file_item(driver, file, params.position.line + 1)
      add(rows, "DEVICETREE", nil, show_node(node, driver, false, true))
    end
  elseif node then
    rows = show_node(node, {}, node.status == "okay")
  end
  if not node and not entry.system then
    if multiple and #multiple > 0 then
      add(rows, "ENABLED INSTANCES")
      for _, inst in ipairs(multiple) do
        local match = node_rows(ctx, inst.node)
        if match then
          add(rows, inst.index .. "  " .. match.label, match.dest, show_node(match, {}, false, true))
        end
      end
    else
      add(rows, "Node        Unavailable")
      add(rows, data and "Unresolved in the selected build." or "No generated build. Use Space z b.")
    end
  end
  info.rows = rows
  watch(model, rows)
  local generation = model.generation
  model:display_info(nil, info)
  local function update(next_rows)
    if model.generation ~= generation or model.info ~= info or not model:valid() then
      return
    end
    for _, old in ipairs(info.rows) do
      if old.expanded then
        for _, row in ipairs(next_rows) do
          if row.text == old.text and row.children then
            row.expanded = true
          end
        end
      end
    end
    watch(model, next_rows)
    info.rows = next_rows
    model:changed("inspector")
  end
  if model.closed or model.info ~= info then
    return true
  end
  if node and not entry.init and node.status == "okay" then
    if uv.fs_stat(build .. "/compile_commands.json") then
      model:watch(vim.uri_from_fname(build .. "/compile_commands.json"))
    end
    drivers(ctx, function(index)
      if model.generation == generation and model.info == info and model:valid() then
        update(show_node(node, matches(ctx, node, index)))
      end
    end)
  elseif not data and entry.node and not entry.init then
    candidates(model, ctx, info, entry, update)
  end
  return true
end

return M
