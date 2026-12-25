-- Register aliases alongside the original actions so Octo manages their
-- buffer lifetime and preserves Visual mode for comments and suggestions.
local function add_review_keys()
  local actions = require("octo.mappings")
  local mappings = require("octo.config").values.mappings
  local function alias(kind, key, action, desc)
    local original = mappings[kind][action]
    local name = "lazyvim_" .. action
    actions[name] = actions[action]
    mappings[kind][name] = { lhs = "<leader>" .. key, desc = desc, mode = original.mode }
  end

  alias("pull_request", "rs", "review", "Start or resume review")
  for _, kind in ipairs({ "pull_request", "review_thread" }) do
    alias(kind, "rc", "add_comment", "Add comment")
    alias(kind, "rr", "add_reply", "Reply to comment")
    alias(kind, "rt", "resolve_thread", "Resolve thread")
    alias(kind, "rT", "unresolve_thread", "Reopen thread")
  end
  alias("review_thread", "ra", "add_suggestion", "Suggest changes")
  alias("review_diff", "rc", "add_review_comment", "Add review comment")
  alias("review_diff", "ra", "add_review_suggestion", "Suggest changes")
  for _, kind in ipairs({ "review_diff", "file_panel" }) do
    alias(kind, "rv", "toggle_viewed", "Toggle file viewed")
    alias(kind, "rS", "submit_review", "Open review submission")
    alias(kind, "h", "toggle_files", "Toggle file panel")
    alias(kind, "e", "focus_files", "Focus file panel")
  end
  for _, kind in ipairs({ "review_diff", "file_panel", "review_thread" }) do
    alias(kind, "gq", "close_review_tab", "Close review tab")
  end
end

return {
  {
    "pwntester/octo.nvim",
    lazy = true,
    -- Reserve gS for Snacks Git Stash, even after loading Octo.
    keys = { { "<leader>gS", false } },
    dependencies = { "nvim-lua/plenary.nvim", "nvim-mini/mini.icons" },
    opts = {
      picker = "snacks",
      -- PR reviews do not need GitHub Projects permissions.
      default_to_projects_v2 = false,
      file_panel = {
        icons = function(name)
          return require("mini.icons").get("file", name)
        end,
      },
    },
    config = function(_, opts)
      require("octo").setup(opts)
      add_review_keys()
      local gh = require("octo.gh")
      -- Read the active login locally instead of blocking the first PR query
      -- on a second `gh auth status` network check. The API still checks auth.
      local get_user_name = gh.get_user_name
      gh.get_user_name = function(hostname)
        local cfg = require("octo.config").values
        local env = type(cfg.gh_env) == "table" and cfg.gh_env or {}
        local use_local_login = type(cfg.gh_env) ~= "function"
        for _, name in ipairs({ "GH_TOKEN", "GITHUB_TOKEN", "GH_ENTERPRISE_TOKEN", "GITHUB_ENTERPRISE_TOKEN" }) do
          if vim.env[name] or env[name] then
            use_local_login = false
          end
        end
        hostname = hostname or require("octo.utils").get_remote_host()
        if use_local_login and hostname and hostname ~= "" then
          local ok, result = pcall(function()
            return vim
              .system({ cfg.gh_cmd, "config", "get", "user", "--host", hostname }, {
                text = true,
                env = env,
              })
              :wait(500)
          end)
          if ok and result.code == 0 then
            local login = vim.trim(result.stdout or "")
            if login:match("^[%w_.-]+$") then
              return login
            end
          end
        end
        return get_user_name(hostname)
      end
      -- The pinned Octo assumes repository.issueTemplates is always an array.
      -- Reject failed reads before Octo mistakes an API error for template data.
      -- Normalize successful reads while preserving its picker/cache.
      local templates_query = require("octo.gh.queries").repository_templates
      local graphql = gh.api.graphql
      gh.api.graphql = function(args)
        if not args or args.query ~= templates_query or args.jq ~= ".data.repository" then
          return graphql(args)
        end
        local fields = args.fields or args.F or {}
        local repo = (fields.owner or "?") .. "/" .. (fields.name or "?")
        local function fail(reason)
          local message = "Cannot read GitHub repository " .. repo .. ". " .. reason
          vim.notify(message, vim.log.levels.ERROR, { title = "Octo" })
          error(message, 0)
        end
        local output, err = graphql(args)
        if err and err ~= "" then
          fail(err .. " Check the GitHub remote and the active account with `gh auth status`.")
        end
        local ok, repository = pcall(vim.json.decode, output or "")
        if not ok or type(repository) ~= "table" then
          fail("Invalid repository response. Check repository access with `gh repo view " .. repo .. "`.")
        end
        if repository.issueTemplates == nil or repository.issueTemplates == vim.NIL then
          repository.issueTemplates = {}
          output = vim.json.encode(repository)
        end
        return output, err
      end
      require("octo-lists").setup()
    end,
  },
}
