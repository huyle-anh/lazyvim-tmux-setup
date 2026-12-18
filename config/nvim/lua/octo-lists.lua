-- Paged Octo lists: keep the picker responsive without hiding older results.
local M = {}
local State = {}
State.__index = State

local search_query = [[
query($prompt: String!, $endCursor: String) {
  search(query: $prompt, type: ISSUE, first: 100, after: $endCursor) {
    issueCount
    pageInfo { hasNextPage endCursor }
    nodes {
      ... on Issue {
        __typename number title url state stateReason
        repository { nameWithOwner }
      }
      ... on PullRequest {
        __typename number title url state isDraft headRefName
        repository { nameWithOwner }
      }
    }
  }
}
]]

function State:render()
  local picker = self.picker
  if not picker or picker.closed then
    return
  end
  local label = self.label .. (self.search ~= "" and " · GitHub" or "")
  local progress = #self.items .. "/" .. (self.total or "?")
  local status
  if self.pending then
    status = #self.items == 0 and "Loading…" or "Loading more…"
  elseif self.failure then
    status = "Load failed · Ctrl+l to retry"
  elseif self.has_next then
    status = "More available · Ctrl+l"
  elseif #self.items < (self.total or 0) then
    status = self.search ~= "" and "Narrow your search" or "No more pages · reopen to refresh"
  else
    status = "All items loaded"
  end
  local pattern = picker.input and picker.input.filter.pattern or ""
  if not self.pending and not self.failure and pattern ~= "" and picker.list:count() == 0 then
    local hint = self.has_next and "Ctrl+l / Ctrl+g" or "No more pages · Ctrl+g"
    if self.search ~= "" and #self.items < (self.total or 0) and not self.has_next then
      hint = "Refine: Ctrl+g"
    end
    picker.title = label .. " · No matches in " .. progress .. " · " .. hint
  else
    picker.title = label .. " · Loaded " .. progress .. " · " .. status
  end
  picker:update_titles()
end

function State:request()
  local queries = require("octo.gh.queries")
  local cfg = require("octo.config").values
  local args = { opts = {}, jq = "." }
  if self.search ~= "" then
    args.query = search_query
    args.F = {
      prompt = "repo:" .. self.repo .. " is:" .. self.kind .. " " .. self.search,
      endCursor = self.cursor,
    }
  else
    -- Reuse Octo's host-compatible query and fields (including stacked PRs).
    args.query = (self.kind == "pr" and queries.pull_requests or queries.issues):gsub(
      "(%s+)nodes%s*{",
      "%1totalCount%1nodes {",
      1
    )
    local owner, name = require("octo.utils").split_repo(self.repo)
    if self.kind == "pr" then
      args.F = {
        owner = owner,
        name = name,
        endCursor = self.cursor,
        states = self.filters.states,
        labels = self.filters.labels,
        base_ref_name = self.filters.baseRefName,
        head_ref_name = self.filters.headRefName,
        order_by = cfg.pull_requests.order_by,
      }
    else
      args.F = {
        owner = owner,
        name = name,
        endCursor = self.cursor,
        filter_by = self.filters,
        order_by = cfg.issues.order_by,
      }
    end
  end
  return args
end

function State:load()
  if self.closed or self.pending or not self.has_next then
    return
  end
  self.pending, self.failure = true, nil
  self:render()
  local generation = self.generation
  local args = self:request()
  args.opts.cb = function(output, err)
    if self.closed or generation ~= self.generation then
      return
    end
    self.pending = false
    local ok, response = pcall(vim.json.decode, output or "")
    local connection
    if ok and type(response) == "table" and type(response.data) == "table" then
      if self.search ~= "" then
        connection = response.data.search
      elseif type(response.data.repository) == "table" then
        connection = response.data.repository[self.kind == "pr" and "pullRequests" or "issues"]
      end
    end
    if err and err ~= "" then
      self.failure = err
    elseif type(connection) ~= "table" or type(connection.nodes) ~= "table" or type(connection.pageInfo) ~= "table" then
      self.failure = "Invalid GitHub response"
    elseif
      type(connection.totalCount or connection.issueCount) ~= "number"
      or type(connection.pageInfo.hasNextPage) ~= "boolean"
    then
      self.failure = "GitHub did not return an item count or page status"
    elseif
      connection.pageInfo.hasNextPage
      and (
        type(connection.pageInfo.endCursor) ~= "string"
        or connection.pageInfo.endCursor == ""
        or connection.pageInfo.endCursor == self.cursor
      )
    then
      self.failure = "GitHub did not return a valid next-page cursor"
    end
    if self.failure then
      vim.notify(self.failure, vim.log.levels.ERROR, { title = "Octo" })
      self:render()
      return
    end
    local utils = require("octo.utils")
    for _, item in ipairs(connection.nodes) do
      if
        type(item) == "table"
        and item.number
        and type(item.title) == "string"
        and type(item.repository) == "table"
        and type(item.repository.nameWithOwner) == "string"
      then
        local repo = item.repository.nameWithOwner
        local key = repo .. "#" .. item.number
        if not self.seen[key] then
          self.seen[key] = true
          item.kind = self.kind == "pr" and "pull_request" or "issue"
          item.file = self.kind == "pr" and utils.get_pull_request_uri(item.number, repo)
            or utils.get_issue_uri(item.number, repo)
          item.text = "#" .. item.number .. " " .. item.title
          self.items[#self.items + 1] = item
        end
      end
    end
    self.total = connection.totalCount or connection.issueCount or #self.items
    self.cursor = connection.pageInfo.endCursor
    self.has_next = connection.pageInfo.hasNextPage == true and not (self.search ~= "" and #self.items >= 1000)
    self.picker.opts.items = self.items
    self.picker:find({
      refresh = true,
      on_done = function()
        -- Unpause the list before reading its matched-item count for the hint.
        if not self.picker.closed then
          self.picker:update()
        end
        self:render()
      end,
    })
    self:render()
  end
  local ok, err = pcall(require("octo.gh").api.graphql, args)
  if not ok and not self.closed and generation == self.generation then
    self.pending, self.failure = false, tostring(err)
    vim.notify(self.failure, vim.log.levels.ERROR, { title = "Octo" })
    self:render()
  end
end

function State:search_github()
  local pattern = self.picker.input:get()
  vim.ui.input({
    prompt = "Search GitHub (all states; leave empty to return): ",
    default = pattern ~= "" and pattern or self.search,
  }, function(value)
    if value == nil or self.closed then
      return
    end
    self.generation = self.generation + 1
    self.search = vim.trim(value)
    self.items, self.seen, self.cursor, self.total = {}, {}, nil, nil
    self.pending, self.failure, self.has_next = false, nil, true
    self.picker.opts.items = self.items
    self.picker.input:set("", "")
    self.picker:find({ refresh = true })
    self:load()
  end)
end

local function actions_for(state)
  local utils, gh = require("octo.utils"), require("octo.gh")
  local cfg = require("octo.config").values.picker_config
  local actions, keys = {}, {}
  local function bind(name, fn, mapping)
    actions[name] = actions[name] or fn
    if mapping and not keys[mapping.lhs] then
      keys[mapping.lhs] = { name, mode = { "n", "i" }, desc = mapping.desc }
    end
  end
  for _, action in ipairs(cfg.snacks.actions[state.kind == "pr" and "pull_requests" or "issues"] or {}) do
    if action.name and action.fn then
      actions[action.name] = action.fn
      if action.lhs then
        keys[action.lhs] = { action.name, mode = action.mode or { "n", "i" }, desc = action.desc }
      end
    end
  end
  bind("confirm", function(picker, item)
    if not item then
      return
    end
    picker:close()
    local open = state.kind == "pr" and utils.get_pull_request or utils.get_issue
    open(item.number, item.repository.nameWithOwner)
  end)
  bind("open_in_browser", function(_, item)
    if item then
      require("octo.navigation").open_in_browser(item.kind, item.repository.nameWithOwner, item.number)
    end
  end, cfg.mappings.open_in_browser)
  bind("copy_url", function(_, item)
    if item then
      utils.copy_url(item.url)
    end
  end, cfg.mappings.copy_url)
  if state.kind == "pr" then
    bind("check_out_pr", function(_, item)
      if item then
        utils.checkout_pr(item.number)
      end
    end, cfg.mappings.checkout_pr)
    bind("merge_pr", function(_, item)
      if item then
        utils.merge_pr(item.number)
      end
    end, cfg.mappings.merge_pr)
    bind("copy_sha", function(_, item)
      if not item then
        return
      end
      gh.api.get({
        "/repos/{repo}/pulls/{number}",
        format = { repo = item.repository.nameWithOwner, number = item.number },
        opts = {
          cb = gh.create_callback({
            success = function(output)
              utils.copy_sha(vim.json.decode(output).head.sha)
            end,
          }),
        },
      })
    end, cfg.mappings.copy_sha)
  end
  actions.load_more = function()
    state:load()
  end
  actions.search_github = function()
    state:search_github()
  end
  keys["<C-l>"] = { "load_more", mode = { "n", "i" }, desc = "Load more" }
  keys["<C-g>"] = { "search_github", mode = { "n", "i" }, desc = "Search GitHub" }
  return actions, keys
end

function M.open(kind, options)
  local filters = vim.deepcopy(options or {})
  local repo = filters.repo
  filters.repo = nil
  repo = repo or require("octo.utils").get_remote_name()
  if not repo or repo == "" then
    vim.notify("GitHub remote not found", vim.log.levels.ERROR, { title = "Octo" })
    return
  end
  local label = filters.preview_title or (kind == "pr" and "PR" or "Issue")
  filters.preview_title = nil
  filters.states = filters.states or { "OPEN" }
  local state = setmetatable({
    kind = kind,
    repo = repo,
    filters = filters,
    label = label,
    items = {},
    seen = {},
    search = "",
    has_next = true,
    generation = 0,
  }, State)
  local actions, keys = actions_for(state)
  state.picker = require("snacks.picker").pick({
    title = label .. " · Loading…",
    items = state.items,
    show_empty = true,
    actions = actions,
    win = {
      input = { keys = keys, footer_keys = { "<C-l>", "<C-g>" } },
      list = { keys = keys },
    },
    format = function(item)
      local utils = require("octo.utils")
      local icon = utils.get_icon({ kind = item.kind, obj = item })
      local result = { icon, { " #" .. item.number .. " ", "Comment" }, { item.title } }
      local stack = utils.get_stack_indicator(item)
      if stack then
        result[#result + 1] = { "  " .. stack, "Comment" }
      end
      return result
    end,
    preview = function(ctx)
      local item = ctx.item
      ctx.preview:reset()
      ctx.preview:set_lines(item and {
        "#" .. item.number .. " " .. item.title,
        "",
        item.repository.nameWithOwner .. " · " .. item.state,
        item.headRefName or "",
        "",
        item.url,
        "",
        "Enter: open in Octo",
        "Ctrl+l: load 100 more items",
        "Ctrl+g: search GitHub (all states)",
      } or { "Ctrl+l: load more", "Ctrl+g: search GitHub" })
    end,
    on_change = function(picker)
      state.picker = picker
      state:render()
    end,
    on_show = function(picker)
      state.picker = picker
      if state.closed then
        state.closed, state.pending = false, false
      end
      if #state.items == 0 and state.has_next then
        state:load()
      else
        state:render()
      end
    end,
    on_close = function()
      state.closed = true
      state.generation = state.generation + 1
    end,
  })
  state:load()
  return state.picker
end

function M.setup()
  local picker = require("octo.picker")
  picker.prs = function(opts)
    return M.open("pr", opts)
  end
  picker.issues = function(opts)
    return M.open("issue", opts)
  end
end

return M
