[← README](../README.md)

# GitHub reviews and local diffs

Use [Octo](https://github.com/pwntester/octo.nvim#-pr-reviews) to publish
issues, comments and reviews. Use [Diffview+](https://github.com/dlyongemallo/diffview-plus.nvim)
to inspect changes and history in your local checkout.

## Sign in

Run these commands on the machine where Neovim runs. Full setup installs
GitHub CLI. With `--skip-tools`, supply a recent `gh` yourself.

```bash
gh auth login
gh auth status
```

Setup leaves credentials on the machine where you sign in. GitHub Projects
v2 is disabled by default. PR review does not need project-management scopes.

## Find a pull request or issue

Open Neovim inside the repository.

| Keys | Action |
|---|---|
| `Space g p` / `Space g i` | List open PRs / issues |
| Type in the picker | Filter the items already loaded |
| `Ctrl+l` | Append the next 100 items, preserving the filter |
| `Ctrl+g` | Search GitHub, including unloaded, closed and merged items |
| `Space g P` | Open Octo's own search |

If the picker shows `No matches in 100/3102`, try **Ctrl+g** before
paging through every result. Use qualifiers such as `author:LOGIN`,
`label:bug` or `is:open`. Submit an empty query to return to the original
list. Cancel to keep the current results. GitHub search caps results at
1,000. Narrow the query or page through the regular list.

## Review a pull request

1. Select a PR with **Space g p** or open it directly with
   `:Octo pr edit 123` or `:Octo https://github.com/owner/repo/pull/123`.
2. Run `:Octo review` to see changed files and a two-sided diff.
3. Use `]q` and `[q` to move between files. In the diff, press `\ c a`
   to comment on a line or selected range, or `\ s a` to suggest a change.
   Save each comment with `:w`.
4. Run `:Octo review submit`. Use `Ctrl+A` to approve, `Ctrl+R` to request
   changes or `Ctrl+M` to submit a comment.

## Create an issue

Run `:Octo issue create` or `:Octo issue create OWNER/REPO`. Choose a
template if offered, enter a title and decide whether to use the current
buffer as the body.

**Octo creates the issue during this flow.** Edit the title or body in
the issue buffer and use `:w` to update it on GitHub. An empty issue list
is fine. The repository must enable Issues and your account needs access.

For API or template errors, run `:checkhealth octo` in Neovim and check
the account and repository from Bash.

```bash
gh auth status
gh repo view OWNER/REPO
```

GitHub can return `NOT_FOUND` for a private repository when the active
account lacks access.

## Local diffs and history

| Keys | Action |
|---|---|
| `Space g v` | Open working tree and staged changes |
| `Space g V` / `Space g H` | Show file / repository history |
| `Space g q` | Close the current Diffview tab |
| `Space g d` / `Space g D` | Open the Snacks diff picker / Gitsigns diff for this file |
| `Tab` / `Shift+Tab` or `]q` / `[q` | Move between changed files |
| `]c` / `[c` | Move between diff hunks |
| `g?` | Show Diffview help |

### Inspect a PR locally

Open the PR in Octo and run `:Octo pr checkout`. Fetch the PR's actual
target branch from its GitHub remote. For a PR targeting `main` on `origin`,
run this in Bash.

```bash
git fetch origin main
```

Then compare the checked-out PR with the merge base in Neovim.

```vim
:DiffviewOpen origin/main...HEAD
```

If `origin` points to GitLab, use the GitHub remote in both commands,
for example `upstream`. Add `--imply-local` to use editable working-tree
files on the right with LSP navigation. This includes uncommitted edits.
Diffview saves edits to disk. Return to Octo to publish review comments.
