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
| `Space g P` / `Space g I` | Search pull requests / issues in Octo |

If the picker shows `No matches in 100/3102`, try **Ctrl+g** before
paging through every result. Use qualifiers such as `author:LOGIN`,
`label:bug` or `is:open`. Submit an empty query to return to the original
list. Cancel to keep the current results. GitHub search caps results at
1,000. Narrow the query or page through the regular list.

## Review a pull request

Select a PR with `Space g p` or run `:Octo pr edit 123`. Press `Space r`
and pause to see the actions available in the current pane. In the original
Octo bindings, `\` means the backslash key.

| Where | Action | Shortcut | Original |
|---|---|---|---|
| PR page | Start or resume a review | `Space r s` | `\ v e` |
| PR, diff or thread | Add comment | `Space r c` | `\ c a` |
| Diff or thread | Suggest changes | `Space r a` | `\ s a` |
| PR or thread | Reply | `Space r r` | `\ c r` |
| PR or thread | Resolve / reopen | `Space r t` / `Space r T` | `\ r t` / `\ r T` |
| Diff or file list | Toggle viewed | `Space r v` | `\ Space` |
| Diff or file list | Open submission window | `Space r S` | `\ v s` |
| Diff or file list | Toggle / focus files | `Space h` / `Space e` | `\ b` / `\ e` |
| Diff, file list or thread | Close review tab | `Space g q` | `Ctrl+c` |

Use `]q` / `[q` for changed files, `]u` / `[u` for unviewed files and
`]t` / `[t` for threads in the diff. In the Octo file list, `R` redraws
existing entries. Only `Space g m` comparisons fetch a new revision with `R`.

Select a line or range in the diff, add a comment or suggestion and save
with `:w`. To publish pending comments, press `Space r S` in the diff or
file list. Write an optional summary, press `Esc`, then `Ctrl+a` to approve,
`Ctrl+r` to request changes or `Ctrl+m` to comment.

You can also run `:Octo review` and `:Octo review submit`. The original
`\ v s` starts a new review on the PR page and opens submission in a diff.
Use `:Octo search` for general GitHub search. `Space g S` opens Git stashes.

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
| `Space g m` | Compare a GitHub PR or GitLab MR without checkout |
| `Space g v` | Open working tree and staged changes |
| `Space g V` / `Space g H` | Show file / repository history |
| `Space g q` | Close the current Diffview tab |
| `Space h` / `Space e` | Toggle / focus the file panel in Diffview and file history |
| `Space g d` / `Space g D` | Open the Snacks diff picker / Gitsigns diff for this file |
| `Tab` / `Shift+Tab` or `]q` / `[q` | Move between changed files |
| `]c` / `[c` | Move between diff hunks |
| `g?` | Show Diffview help |

Diffview uses blank rows to align the two sides. Muted backgrounds mark
added lines in green, removed lines in red and changed lines in blue.
A brighter blue marks the changed text within a line. Syntax colors remain
visible.

### Resolve rebase conflicts

When Git pauses a rebase, press **Space g v** and select a conflicted
file. Conflicts use the four-way layout shown below.

```text
+-----------------+-----------------+-----------------+
| OURS            | BASE            | THEIRS          |
+-------------+---+-----------------+-----------------+
| FILES       | MERGED                                |
+-------------+---------------------------------------+
```

During a rebase, **OURS** includes the new base and commits already
replayed. **BASE** shows the original version used to compare both
sides. **THEIRS** shows the commit being replayed. Edit **MERGED** at
the bottom right. Press **Space h** to hide the 25-column file panel
and use the full bottom row. Press it again to restore the panel.
Ordinary diffs keep their full-height file panel.

Use `]x` and `[x` to move between conflicts. In **MERGED**, press
**Space c o** for ours or **Space c t** for theirs at the cursor. Edit
by hand when both sides contribute to the result. Save with `:w` and
close Diffview with **Space g q**.

Saving leaves staging and rebase commands to you. In the terminal,
run `git status` and stage each resolved file with `git add -- <path>`.
Review `git diff --cached` and run `git rebase --continue` once all
conflicts are resolved. Repeat if Git pauses on another commit.

### Compare a PR or MR without checkout

Press **Space g m** in the repository. Enter a number, `#123` for GitHub,
`!456` for GitLab, or paste the request URL. A URL must match the host
and project path of a configured remote. For an SSH alias, use the
number instead. Pick a remote if several match. For an unknown host,
a bare number also prompts for the provider.

| Compare against | Left | Right |
|---|---|---|
| Working tree | Request head | Local files, including staged and unstaged edits |
| HEAD | Current local commit | Request head |
| Merge base | Common ancestor of HEAD and request head | Request head |

Save edits with `:w` before comparing local files. For a review against
the target branch, use **Merge base** with HEAD on the up-to-date target
branch. The comparison uses local HEAD even if the request targets a
different branch.

Git fetches into `refs/lazyvim/pr/<remote>/<id>` or
`refs/lazyvim/mr/<remote>/<id>`. It leaves the checkout, index and
`FETCH_HEAD` unchanged. Git uses its usual credential helper or SSH agent.
If Git requests credentials, a terminal opens for one interactive retry.
Custom SSH commands use the terminal directly. Enter credentials only
at Git or SSH prompts. Press `Ctrl+C` to interrupt the terminal fetch.

#### Refresh an open comparison

Press **R** in Normal mode in FILES or either code pane to fetch the
same request again. Diffview reuses the tab and comparison mode, and
keeps the current file selected if it still appears in the diff.
A notification shows the old and new commit IDs or confirms that the
request is up to date. If fetching fails, the previous diff stays open.

Refresh is manual. In a `Space g m` comparison, `R` replaces the usual
Replace-mode shortcut in code panes. Other Diffview tabs keep their
usual mappings.

### Check out a PR with Octo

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
