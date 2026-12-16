return {
  {
    "nvim-lua/plenary.nvim",
    keys = {
      {
        "<leader>dz",
        function()
          local uv = vim.uv or vim.loop
          local function notify(message, level)
            vim.notify(message, level or vim.log.levels.INFO, { title = "Zephyr Devicetree", timeout = 10000 })
          end

          -- Keep byte offsets and newlines while hiding comments and quoted braces.
          local function mask(text)
            local out, state, i = {}, nil, 1
            while i <= #text do
              local c, pair = text:sub(i, i), text:sub(i, i + 1)
              if state == "block" and pair == "*/" then
                out[#out + 1], state, i = "  ", nil, i + 2
              elseif state == "line" and c == "\n" then
                out[#out + 1], state, i = c, nil, i + 1
              elseif state == '"' or state == "'" then
                if c == "\\" then
                  out[#out + 1] = text:sub(i, i + 1):gsub("[^\n]", " ")
                  i = i + 2
                else
                  out[#out + 1] = c == "\n" and c or " "
                  if c == state then state = nil end
                  i = i + 1
                end
              elseif state then
                out[#out + 1], i = c == "\n" and c or " ", i + 1
              elseif pair == "/*" or pair == "//" then
                out[#out + 1], state, i = "  ", pair == "/*" and "block" or "line", i + 2
              elseif c == '"' or c == "'" then
                out[#out + 1], state, i = " ", c, i + 1
              else
                out[#out + 1], i = c, i + 1
              end
            end
            return table.concat(out)
          end

          local function arguments(text)
            local result, depth, start = {}, 0, 1
            for i = 1, #text do
              local c = text:sub(i, i)
              if c == "(" then depth = depth + 1 end
              if c == ")" then depth = depth - 1 end
              if c == "," and depth == 0 then
                result[#result + 1], start = vim.trim(text:sub(start, i - 1)), i + 1
              end
            end
            result[#result + 1] = vim.trim(text:sub(start))
            return result
          end

          local driver_compat
          local function parse_node(text)
            text = vim.trim(text)
            if text:match("^DT_N[_%w]*$") then return { macro = text } end
            local name, args = text:match("^(DT_[%w_]+)%s*(%b())$")
            if not name then return nil end
            args = vim.trim(args:sub(2, -2))
            local prefixes = {
              DT_CHOSEN = "DT_CHOSEN_",
              DT_NODELABEL = "DT_N_NODELABEL_",
              DT_ALIAS = "DT_N_ALIAS_",
            }
            if prefixes[name] and args:match("^[%w_]+$") then
              return { macro = prefixes[name] .. args }
            end
            if name == "DT_PATH" then
              local node = "DT_N"
              if args == "" then return { macro = node } end
              for _, part in ipairs(arguments(args)) do
                if not part:match("^[%w_]+$") then return nil end
                node = node .. "_S_" .. part
              end
              return { macro = node }
            end
            local parts = arguments(args)
            if name == "DT_DRV_INST" or name == "DT_INST" then
              local compat = name == "DT_INST" and parts[2] or driver_compat
              if not parts[1]:match("^[%w_]+$") then return nil end
              return { instance = parts[1], compat = compat }
            end
            if name == "DT_CHILD" or name == "DT_INST_CHILD" then
              local parent = name == "DT_CHILD" and parts[1] or ("DT_DRV_INST(" .. parts[1] .. ")")
              parent = parse_node(parent)
              if parent and parts[2] and parts[2]:match("^[%w_]+$") then
                return { parent = parent, child = parts[2] }
              end
            end
          end

          local function expression_at_cursor()
            local lines = vim.api.nvim_buf_get_lines(0, 0, -1, false)
            local text = mask(table.concat(lines, "\n")):gsub("\\\n", " \n")
            driver_compat = ("\n" .. text):match("\n%s*#%s*define%s+DT_DRV_COMPAT%s+([%w_]+)")
            local cursor = vim.api.nvim_win_get_cursor(0)
            local offset = vim.api.nvim_buf_get_offset(0, cursor[1] - 1) + cursor[2] + 1
            local line_start = vim.api.nvim_buf_get_offset(0, cursor[1] - 1) + 1
            local line_end = line_start + #lines[cursor[1]]
            local best, best_score
            local property_macros = {
              DT_PROP = true, DT_PROP_OR = true, DT_PROP_LEN = true,
              DT_PROP_LEN_OR = true, DT_PROP_BY_IDX = true,
              DT_INST_PROP = true, DT_INST_PROP_OR = true, DT_INST_PROP_LEN = true,
              DT_INST_PROP_LEN_OR = true, DT_INST_PROP_BY_IDX = true,
            }
            for start, name, after in text:gmatch("()(%f[%w_]DT_[%w_]+)%s*()") do
              local body = text:sub(after):match("^%b()")
              local finish = body and after + #body - 1 or start + #name - 1
              local original = text:sub(start, finish)
              local node, property

              if body and property_macros[name] then
                local args = arguments(body:sub(2, -2))
                local expression = name:match("^DT_INST_") and ("DT_DRV_INST(" .. args[1] .. ")") or args[1]
                node, property = parse_node(expression), args[2]
                if not property or not property:match("^[%w_]+$") then node = nil end
              else
                node = parse_node(original)
              end
              if node then
                local contains = start <= offset and offset <= finish
                local same_line = start <= line_end and finish >= line_start
                if contains or same_line then
                  -- Prefer the enclosing expression, so CHILD and PROP keep their context.
                  local score = contains and (property and 0 or 1) or 2
                  local distance = contains and 0 or math.min(math.abs(start - offset), math.abs(finish - offset))
                  score = score * (#text + 1) + distance
                  if not best_score or score < best_score then
                    best = { node = node, property = property, original = vim.trim(original) }
                    best_score = score
                  end
                end
              end
            end
            return best
          end

          local function project_root()
            local file = vim.api.nvim_buf_get_name(0)
            local marker = vim.fs.find({ ".git", "west.yml", ".west", "compile_commands.json" }, {
              path = file ~= "" and vim.fs.dirname(file) or vim.fn.getcwd(), upward = true, limit = 1,
            })[1]
            return marker and vim.fs.dirname(marker) or vim.fn.getcwd()
          end

          local function build_files(build)
            local dts = vim.fs.joinpath(build, "zephyr", "zephyr.dts")
            local header = vim.fs.joinpath(build, "zephyr", "include", "generated", "zephyr", "devicetree_generated.h")
            if vim.fn.filereadable(dts) == 1 and vim.fn.filereadable(header) == 1 then
              return dts, header
            end
          end

          local function find_node(lines, path)
            local stack = {}
            for index, line in ipairs(vim.split(mask(table.concat(lines, "\n")), "\n", { plain = true })) do
              local declaration = line:match("^%s*(.-)%s*{%s*$")
              if declaration then
                local name = vim.trim(declaration:gsub("[%w_]+%s*:%s*", ""))
                if name ~= "/" then stack[#stack + 1] = name end
                if "/" .. table.concat(stack, "/") == path then return index end
              elseif line:match("^%s*};") then
                stack[#stack] = nil
              end
            end
          end

          local function property_line(lines, start, property)
            local depth = 0
            for index = start, #lines do
              local line = lines[index]
              local name = line:match("^%s*([%w_,#%.+?%-]+)%s*[=;]")
              if depth == 1 and name and name:gsub("[^%w_]", "_") == property then
                return index
              end
              depth = depth + select(2, line:gsub("{", "")) - select(2, line:gsub("}", ""))
              if depth == 0 then break end
            end
          end

          local parsed = expression_at_cursor()
          if not parsed then
            notify("No supported Devicetree expression found at the cursor.", vim.log.levels.ERROR)
            return
          end
          local root = project_root()
          local source_buffer = vim.api.nvim_get_current_buf()
          local function jump(build)
            if not build or not vim.api.nvim_buf_is_valid(source_buffer) then return end
            local dts, header = build_files(build)
            if not dts then
              notify("Build is missing generated Devicetree files: " .. build, vim.log.levels.ERROR)
              return
            end
            local defines = {}
            for _, line in ipairs(vim.fn.readfile(header)) do
              local name, value = line:match("^#define%s+([%w_]+)%s+(.+)$")
              if name then defines[name] = value end
            end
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
                local instances = {}
                for name, node in pairs(defines) do
                  local index, compat = name:match("^DT_N_INST_(%d+)_(.+)$")
                  if index and compat == spec.compat and defines[node .. "_STATUS_okay"] == "1" then
                    instances[#instances + 1] = { index = tonumber(index), node = node }
                  end
                end
                table.sort(instances, function(a, b) return a.index < b.index end)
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
                  }, function(item) if item then done(item.node) end end)
                end
              end
            end
            resolve(parsed.node, function(node)
              local path = (defines[node .. "_PATH"] or ""):match('^"([^"]+)"')
              if not path then
                notify("Unable to resolve node: " .. parsed.original, vim.log.levels.ERROR)
                return
              end
              local lines = vim.fn.readfile(dts)
              local target = find_node(lines, path)
              if not target then
                notify("Node not found: " .. path .. " in " .. dts, vim.log.levels.ERROR)
                return
              end
              if parsed.property then
                local clean = vim.split(mask(table.concat(lines, "\n")), "\n", { plain = true })
                local prop = property_line(clean, target, parsed.property)
                if prop then target = prop
                else notify("Node has no property: " .. parsed.property, vim.log.levels.WARN) end
              end
              vim.cmd.edit(vim.fn.fnameescape(dts))
              vim.api.nvim_win_set_cursor(0, { target, 0 })
              vim.cmd("normal! zz")
              notify(build .. "\n" .. parsed.original .. " -> " .. path)
            end)
          end

          local configured = vim.g.zephyr_build_dir
          if configured and configured ~= "" then
            jump(configured:sub(1, 1) == "/" and configured or vim.fs.joinpath(root, configured))
            return
          end
          local database = vim.fs.joinpath(root, "compile_commands.json")
          local stat = uv.fs_lstat(database)
          if stat and stat.type == "link" then
            local resolved = uv.fs_realpath(database)
            if not resolved then
              notify("Broken compile_commands.json symlink: " .. database, vim.log.levels.ERROR)
              return
            end
            jump(vim.fs.dirname(resolved))
            return
          end
          local builds = {}
          for _, dts in ipairs(vim.fs.find("zephyr.dts", { path = root, type = "file", limit = math.huge })) do
            if dts:match("/zephyr/zephyr%.dts$") then
              local build = vim.fs.dirname(vim.fs.dirname(dts))
              if build_files(build) then builds[#builds + 1] = build end
            end
          end
          table.sort(builds)
          if #builds == 0 then
            notify("No build with generated Devicetree files found in " .. root, vim.log.levels.ERROR)
          elseif #builds == 1 then
            jump(builds[1])
          else
            vim.ui.select(builds, { prompt = "Select a Zephyr build:" }, jump)
          end
        end,
        desc = "Jump to Zephyr Devicetree node/property",
      },
    },
  },
}
