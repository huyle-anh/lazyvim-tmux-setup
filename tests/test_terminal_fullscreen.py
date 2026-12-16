# SPDX-License-Identifier: Apache-2.0
"""Exercise fullscreen against real Neovim windows, shells and tmux."""
import os
from pathlib import Path
import shutil
import subprocess as s
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
NVIM = shutil.which('nvim')
SNACKS = Path(os.environ.get('SNACKS_TEST_DIR',
             Path(os.environ.get('XDG_DATA_HOME', Path.home() / '.local/share')) / 'nvim/lazy/snacks.nvim'))


@unittest.skipUnless(os.environ.get('RUN_NVIM_TESTS') == '1' and NVIM and SNACKS.is_dir()
                     and shutil.which('tmux'),
                     'Set RUN_NVIM_TESTS=1; Neovim, tmux and a Snacks checkout are required')
class TerminalFullscreenTests(unittest.TestCase):
    def test_fullscreen_keeps_shell_session_and_geometry(self):
        with tempfile.TemporaryDirectory(prefix='terminal-fullscreen-') as directory:
            root = Path(directory)
            home = root / 'home'
            home.mkdir()
            sockets = root / 'sockets'
            sockets.mkdir(mode=0o700)
            env = {k: v for k, v in os.environ.items() if not k.startswith(('XDG_', 'TMUX', 'NVIM'))}
            env.update(HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'),
                       XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(home / '.local/state'),
                       TMUX_TMPDIR=str(sockets), TERM='xterm-256color', APPIMAGE_EXTRACT_AND_RUN='1',
                       SNACKS_TEST_DIR=str(SNACKS), FULLSCREEN_TEST_ROOT=str(REPO),
                       NVIM_LOG_FILE=str(root / 'nvim.log'))
            env['PATH'] = str(home / '.local/bin') + os.pathsep + env.get('PATH', '')
            s.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', '--skip-plugins'],
                  env=env, stdout=s.DEVNULL, check=True)
            tmux = ['tmux', '-L', 'lazyvim']
            try:
                s.run(tmux + ['-f', str(home / '.config/tmux/lazyvim.conf'),
                              'new-session', '-d', '-s', 'fullscreen'], env=env, check=True)
                result = s.run([NVIM, '--headless', '-u', 'NONE', '-i', 'NONE', '-l',
                                str(REPO / 'tests/terminal-fullscreen.lua')], env=env,
                               capture_output=True, text=True, timeout=15)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn('PASS:', result.stdout + result.stderr)
                self.assertEqual(s.check_output(tmux + ['list-sessions', '-F', '#{session_name}'],
                                               env=env, text=True).strip(), 'fullscreen')
            finally:
                s.run(tmux + ['kill-server'], env=env, stdout=s.DEVNULL, stderr=s.DEVNULL)


if __name__ == '__main__':
    unittest.main()
