-- SPDX-License-Identifier: Apache-2.0
local M = {}
local api = vim.api
local active
local providers = { ["github.com"] = "GitHub", ["gitlab.com"] = "GitLab" }

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "Diffview" })
end

local function fail(message)
  notify(message, vim.log.levels.ERROR)
end

-- Only use a pasted URL to identify an existing remote. Never pass it to Git.
local function parse(input)
  local text = vim.trim(input)
  local prefix, id = text:match("^([#!]?)([1-9]%d*)$")
  if id then
    return { id = id, provider = ({ ["#"] = "GitHub", ["!"] = "GitLab" })[prefix] }
  end
  local host, path = text:match("^https?://([%w._%-]+:?%d*)/([^?#]+)")
  if not host then
    return
  end
  host = host:lower()
  path = path:gsub("/+$", ""):gsub("(/pull/%d+)/files$", "%1"):gsub("(/merge_requests/%d+)/diffs$", "%1")
  local repo, pr = path:match("^(.+%/[^/]+)/pull/([1-9]%d*)$")
  local provider = "GitHub"
  if not pr then
    repo, pr = path:match("^(.+%/[^/]+)/%-/merge_requests/([1-9]%d*)$")
    provider = "GitLab"
  end
  if repo and (not providers[host] or providers[host] == provider) then
    return { id = pr, provider = provider, host = host, repo = repo }
  end
end

local function remote_url(url)
  local scheme, authority, path = url:match("^(%a+)://([^/]+)/(.+)$")
  if not scheme then
    authority, path = url:match("^([^/:]+):(.+)$")
    scheme = "ssh"
  end
  if not authority or not vim.tbl_contains({ "https", "http", "ssh", "git" }, scheme) then
    return
  end
  local host = authority:gsub("^.*@", ""):lower()
  if scheme == "ssh" then
    host = host:gsub(":%d+$", "")
  end
  return host, path:gsub("/+$", ""):gsub("%.git$", ""), scheme
end

local function select_remote(root, request, callback)
  local cmd = { "git", "config", "-z", "--get-regexp", "^remote\\..*\\.url$|^core\\.sshcommand$" }
  vim.system(
    cmd,
    { cwd = root },
    vim.schedule_wrap(function(result)
      if result.code > 1 then
        return fail("Could not read Git remotes.")
      end
      local choices, seen = {}, {}
      local custom_ssh = vim.env.GIT_SSH or vim.env.GIT_SSH_COMMAND
      for record in result.stdout:gmatch("[^%z]+") do
        local key, url = record:match("^([^\n]+)\n(.*)$")
        local name = key and key:match("^remote%.(.+)%.url$")
        if key == "core.sshcommand" then
          custom_ssh = true
        end
        if name and not seen[name] and name:match("^[%w_][%w_./%-]*$") then
          seen[name] = true
          local host, repo, scheme = remote_url(url)
          local provider = providers[host] or request.provider
          local matches = not request.host
            or (
              host == request.host
              and (repo == request.repo or (provider == "GitHub" and repo:lower() == request.repo:lower()))
            )
          if host and matches and (not request.provider or provider == request.provider) then
            table.insert(choices, { name = name, host = host, provider = provider, scheme = scheme })
          end
        end
      end
      local function choose(remote)
        if not remote then
          return
        end
        remote.custom_ssh = custom_ssh
        if remote.provider then
          return callback(remote)
        end
        vim.ui.select({ "GitHub", "GitLab" }, { prompt = "Provider for " .. remote.name }, function(provider)
          if provider then
            remote.provider = provider
            callback(remote)
          end
        end)
      end
      if #choices == 0 then
        return fail("No matching Git remote. Check the repository and request URL.")
      end
      if #choices == 1 then
        return choose(choices[1])
      end
      vim.ui.select(choices, {
        prompt = "Select PR/MR remote",
        format_item = function(remote)
          return remote.name .. "  " .. remote.host
        end,
      }, choose)
    end)
  )
end

-- Run Git itself in a PTY. Neovim never asks for or stores a password.
local function terminal(root, cmd, done)
  local buf = api.nvim_create_buf(false, true)
  local width = math.max(1, math.min(80, vim.o.columns - 4))
  local height = math.max(1, math.min(12, vim.o.lines - 4))
  local win = api.nvim_open_win(buf, true, {
    relative = "editor",
    border = "rounded",
    style = "minimal",
    title = " Git authentication ",
    width = width,
    height = height,
    row = math.floor((vim.o.lines - height) / 2) - 1,
    col = math.floor((vim.o.columns - width) / 2) - 1,
  })
  vim.bo[buf].bufhidden = "wipe"
  local function finish(code)
    local cancelled = not api.nvim_win_is_valid(win) or api.nvim_win_get_buf(win) ~= buf
    if not cancelled then
      if api.nvim_get_current_win() == win then
        vim.cmd.stopinsert()
      end
      api.nvim_win_close(win, true)
    end
    done(code, cancelled)
  end
  local ok, job = pcall(vim.fn.jobstart, cmd, {
    cwd = root,
    term = true,
    env = { GIT_TERMINAL_PROMPT = "1", GIT_ASKPASS = "", SSH_ASKPASS_REQUIRE = "never" },
    on_exit = vim.schedule_wrap(function(_, code)
      finish(code)
    end),
  })
  if not ok or job <= 0 then
    return finish(1)
  end
  vim.cmd.startinsert()
end

local modes = { "Working tree", "HEAD", "Merge base" }

local function bind_refresh(view, refresh)
  if view.request_refresh then
    return
  end
  view.request_refresh = refresh
  vim.keymap.set("n", "R", refresh, { buffer = view.panel.bufid, desc = "Refresh PR/MR" })
  -- Working-tree buffers are shared with the editor. Restore only our own
  -- mapping and avoid reattaching Diffview's other navigation keys.
  local saved = {}
  local function restore()
    for buf, mapping in pairs(saved) do
      if api.nvim_buf_is_loaded(buf) then
        api.nvim_buf_call(buf, function()
          if vim.fn.maparg("R", "n", false, true).callback == refresh then
            vim.keymap.del("n", "R", { buffer = buf })
            if mapping.buffer == 1 then
              vim.fn.mapset("n", false, mapping)
            end
          end
        end)
      end
    end
    saved = {}
  end
  local function attach()
    restore()
    for _, file in ipairs(view.cur_layout:files()) do
      local buf = file.bufnr
      if buf and api.nvim_buf_is_loaded(buf) and not saved[buf] then
        saved[buf] = api.nvim_buf_call(buf, function()
          return vim.fn.maparg("R", "n", false, true)
        end)
        vim.keymap.set("n", "R", refresh, { buffer = buf, desc = "Refresh PR/MR" })
      end
    end
  end
  for _, event in ipairs({ "file_open_pre", "tab_leave", "view_closed" }) do
    view.emitter:on(event, restore)
  end
  view.emitter:on("files_updated", function()
    if not view.panel.cur_file then
      restore()
    end
  end)
  view.emitter:on("file_open_post", attach)
  if view.panel.cur_file then
    attach()
  end
end

local function refresh_view(view, mode, label)
  -- Git resolves the symbolic request ref only when parsing the revisions.
  -- Keep the same comparison scope and let Diffview reconcile file entries.
  local left, right = view.adapter:parse_revs(view.rev_arg, {})
  if not (left and right) then
    return fail("Fetched " .. label .. " but could not resolve the comparison.")
  end
  local working = mode == modes[1]
  local previous = (working and view.left or view.right).commit
  local latest = (working and left or right).commit
  view.left, view.right = left, right
  view:update_files(function(err)
    if err then
      return fail("Fetched " .. label .. " but could not update the view. Retry with R.")
    end
    if previous == latest then
      return notify(label .. " is already up to date.")
    end
    notify(("%s updated: %s → %s"):format(label, previous:sub(1, 7), latest:sub(1, 7)))
  end)
end

local function fetch(root, remote, id, mode, view)
  if active then
    return notify("A PR/MR fetch is already running.")
  end
  local github = remote.provider == "GitHub"
  local kind = github and "pr" or "mr"
  local src = ("refs/%s/%s/head"):format(github and "pull" or "merge-requests", id)
  local ref = ("refs/lazyvim/%s/%s/%s"):format(kind, remote.name, id)
  local label = ("%s %s%s from %s"):format(kind:upper(), github and "#" or "!", id, remote.name)
  local cmd = {
    "git",
    "fetch",
    "--quiet",
    "--no-tags",
    "--no-prune",
    "--no-recurse-submodules",
    "--no-write-fetch-head",
    "--refmap=",
    "--",
    remote.name,
    "+" .. src .. ":" .. ref,
  }
  local tab = api.nvim_get_current_tabpage()
  local function finish(code, cancelled)
    active = nil
    if cancelled then
      return notify("Fetch cancelled.")
    end
    if code ~= 0 then
      return fail("Could not fetch " .. label .. ". Check access and authentication.")
    end
    local rev = ({ [modes[1]] = ref, [modes[2]] = "HEAD.." .. ref, [modes[3]] = "HEAD..." .. ref })[mode]
    if not view and tab ~= api.nvim_get_current_tabpage() then
      return notify("Fetched " .. label .. ". Open in the original repository with :DiffviewOpen " .. rev)
    end
    local lib = require("diffview.lib")
    if view then
      if lib.get_current_view() ~= view or view.rev_arg ~= rev then
        return notify("Fetched " .. label .. ". Return to the original comparison and press R to refresh.")
      end
      return refresh_view(view, mode, label)
    end
    require("diffview").open({ "-C" .. root, rev })
    local opened = lib.get_current_view()
    if opened and opened.rev_arg == rev then
      bind_refresh(opened, function()
        if lib.get_current_view() == opened and opened.rev_arg == rev then
          fetch(root, remote, id, mode, opened)
        end
      end)
    end
  end
  active = true
  notify("Fetching " .. label .. "...")
  local env = {
    LC_ALL = "C",
    GIT_TERMINAL_PROMPT = "0",
    GIT_ASKPASS = "/bin/false",
    SSH_ASKPASS_REQUIRE = "never",
    GCM_INTERACTIVE = "never",
  }
  if remote.scheme == "ssh" then
    -- A user-supplied SSH command may not accept OpenSSH options.
    if remote.custom_ssh then
      return terminal(root, cmd, finish)
    end
    env.GIT_SSH_COMMAND = "ssh -o BatchMode=yes"
  end
  vim.system(
    cmd,
    { cwd = root, env = env, timeout = 120000 },
    vim.schedule_wrap(function(result)
      if result.code == 0 then
        return finish(0)
      end
      local error_text = (result.stderr or ""):lower()
      if
        error_text:find("authentication failed", 1, true)
        or error_text:find("terminal prompts disabled", 1, true)
        or error_text:find("permission denied (", 1, true)
        or error_text:find("could not read username", 1, true)
        or error_text:find("could not read password", 1, true)
      then
        return terminal(root, cmd, finish)
      end
      active = nil
      -- Git's raw error may include credentials from an HTTPS remote.
      if error_text:find("couldn't find remote ref", 1, true) then
        return fail("Request not found. Check the ID and remote for " .. label .. ".")
      elseif error_text:find("403", 1, true) or error_text:find("repository not found", 1, true) then
        return fail("Repository unavailable. Check permissions for " .. remote.name .. ".")
      elseif error_text:find("host key verification failed", 1, true) then
        return fail("SSH host verification failed. Verify the host in your terminal.")
      elseif
        error_text:find("could not resolve", 1, true)
        or error_text:find("connect", 1, true)
        or result.code == 124
      then
        return fail("Network error or timeout while fetching " .. label .. ".")
      end
      fail("Unable to fetch " .. label .. ". Check the remote and your Git configuration.")
    end)
  )
end

function M.open()
  local path = vim.bo.buftype == "" and api.nvim_buf_get_name(0) or ""
  local root = vim.fs.root(path ~= "" and path or vim.fn.getcwd(), ".git")
  if not root then
    return fail("Open a Git repository first.")
  end
  vim.ui.input({ prompt = "PR/MR ID or URL: " }, function(input)
    if not input then
      return
    end
    local request = parse(input)
    if not request then
      return fail("Enter a positive ID, #PR, !MR or a GitHub/GitLab request URL.")
    end
    select_remote(root, request, function(remote)
      local marker = remote.provider == "GitHub" and " #" or " !"
      vim.ui.select(
        modes,
        { prompt = "Compare " .. remote.name .. " " .. remote.provider .. marker .. request.id .. " against" },
        function(mode)
          if mode then
            fetch(root, remote, request.id, mode)
          end
        end
      )
    end)
  end)
end

return M
