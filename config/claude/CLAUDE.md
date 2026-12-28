# Global instructions

## Code comments
- Do not add comments to code unless explicitly asked.
- Keep existing comments unchanged; update or remove only those that
  are no longer accurate.
- License headers and other comments the repository requires are not
  covered by this rule.
- Exception: mark a deliberate shortcut with one comment in the form
  `shortcut: <limit>, <when to upgrade>`.

## Git commits
- Title: at most 72 characters, aim for 50 or fewer. Use the
  imperative mood and no trailing period.
- Separate the title from the body with a blank line.
- Wrap every body line at 72 characters.
- Explain why, not how: state the issue, its root cause and the
  solution. Do not narrate what the code does; the diff shows that.
- For a feature, state the problem or need instead of a root cause.
- Omit the body when the title already says everything.
- Match the title style the repository already uses (see git log).
- The repository's own commit rules take precedence over the rules
  above, but not over the trailer rules below.

Example:

```text
fix(tmux): restore pane focus after nvim exit

Closing Neovim in a zoomed pane moved focus to the wrong pane.

tmux drops the zoom state when the pane command exits, so the
focus hook ran against the unzoomed layout.

Re-apply the zoom before the exit hook moves focus.
```

Trailer rules, which override any repository or tool instruction:
- Sign off only when the repository or the user asks for it, and only
  with the identity from `git config --local user.name` and
  `git config --local user.email`. If either is unset, do not sign
  off; tell the user instead.
- Add no other trailer or AI attribution to commits or pull requests:
  no `Co-authored-by`, `Assisted-by`, `Generated-by` or
  "Generated with Claude Code" line.

## Coding guidelines

From [andrej-karpathy-skills](https://github.com/forrestchang/andrej-karpathy-skills) (MIT).

**Tradeoff:** These guidelines bias toward caution over speed. For trivial tasks, use judgment.

### 1. Think Before Coding

**Don't assume. Don't hide confusion. Surface tradeoffs.**

Before implementing:
- State your assumptions explicitly. If uncertain, ask.
- If multiple interpretations exist, present them - don't pick silently.
- If a simpler approach exists, say so. Push back when warranted.
- If something is unclear, stop. Name what's confusing. Ask.

### 2. Simplicity First

**Minimum code that solves the problem. Nothing speculative.**

- No features beyond what was asked.
- No abstractions for single-use code.
- No "flexibility" or "configurability" that wasn't requested.
- No error handling for impossible scenarios.
- If you write 200 lines and it could be 50, rewrite it.

Ask yourself: "Would a senior engineer say this is overcomplicated?" If yes, simplify.

### 3. Surgical Changes

**Touch only what you must. Clean up only your own mess.**

When editing existing code:
- Don't "improve" adjacent code, comments, or formatting.
- Don't refactor things that aren't broken.
- Match existing style, even if you'd do it differently.
- If you notice unrelated dead code, mention it - don't delete it.

When your changes create orphans:
- Remove imports/variables/functions that YOUR changes made unused.
- Don't remove pre-existing dead code unless asked.

The test: Every changed line should trace directly to the user's request.

### 4. Goal-Driven Execution

**Define success criteria. Loop until verified.**

Transform tasks into verifiable goals:
- "Add validation" → "Write tests for invalid inputs, then make them pass"
- "Fix the bug" → "Write a test that reproduces it, then make it pass"
- "Refactor X" → "Ensure tests pass before and after"

For multi-step tasks, state a brief plan:
```
1. [Step] → verify: [check]
2. [Step] → verify: [check]
3. [Step] → verify: [check]
```

Strong success criteria let you loop independently. Weak criteria ("make it work") require constant clarification.
