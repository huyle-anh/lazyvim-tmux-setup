# Verification

`python3 -m unittest discover -s tests -v` checks backup/restore, idempotence,
relocation to a different user with XDG paths containing spaces, rollback after
plugin-restore failure and rejection of corrupt downloads.

The setup is also validated in a temporary HOME using the pinned Linux x86_64
Neovim/Node binaries and plugin restore. Existing user configuration is not
modified by that verification. ARM64 assets are pinned but not executed on the
x86_64 verification host. Apt package installation is not run on the working
machine; those packages are already installed there.

Completed validation on Linux x86_64:

- 4 installer unit tests and the optional real tmux/PTY integration test passed.
- Pinned Neovim, Node and Tree-sitter CLI downloaded and verified by SHA-256.
- All 44 plugins checked out at the expected lockfile commits.
- Mason tool and Tree-sitter parser setup completed without startup configuration errors.
- Actual Neovim TUI smoke: Ctrl+/, fresh Bash with an existing session, explicit
  attach, hide/show preserving the same terminal channel, detach and shell exit.
- No Windows IME support module was included.

Tests use temporary HOME, XDG and socket namespaces. They do not replace the
working user's configuration or detach their tmux clients.

Editor isolation regression coverage:

- Parent Neovim/editor variables are absent in the initial terminal shell.
- New panes discard stale editor variables held in server/session environments.
- Git can choose its configured Vim editor without inherited remote-editor overrides.
- `RUN_NVIM_TESTS=1` runs Git and Vim inside tmux and a real Snacks/Neovim TUI.
  It sends repeated Esc followed by `:wq`, verifies a synthetic test commit,
  and checks that the outer Neovim remains in terminal-input mode. The test
  requires Vim, tmux, Neovim and a Snacks checkout; `SNACKS_TEST_DIR` can override
  the default checkout path under the current user's Neovim data directory.

Prefix integration checks include double-backtick session switching, the Tab
alternative, and prefix + Esc sending a literal backtick to the shell.

F6 fullscreen checks use real Neovim windows and tmux: resize/restore, resizing
the editor while fullscreen, Ctrl+/ hide/show retention, unchanged terminal
channel/session, independent terminal geometry and bottom-split restoration.
