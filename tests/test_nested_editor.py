# SPDX-License-Identifier: Apache-2.0
"""Verify a real Git/Vim editor nested in a Snacks terminal and tmux."""
import fcntl
import os
from pathlib import Path
import pty
import select
import shutil
import signal
import struct
import subprocess as s
import tempfile
import termios
import time
import unittest

from tmux_processes import stop_tmux_servers

REPO = Path(__file__).resolve().parents[1]
NVIM = shutil.which('nvim')
SNACKS = Path(os.environ.get('SNACKS_TEST_DIR',
             Path(os.environ.get('XDG_DATA_HOME', Path.home() / '.local/share')) / 'nvim/lazy/snacks.nvim'))


@unittest.skipUnless(os.environ.get('RUN_NVIM_TESTS') == '1' and NVIM and SNACKS.is_dir()
                     and shutil.which('vim') and shutil.which('tmux'),
                     'Set RUN_NVIM_TESTS=1; Neovim, Vim, tmux and a Snacks checkout are required')
class NestedEditorTests(unittest.TestCase):
    def test_git_vim_save_stays_inside_terminal(self):
        with tempfile.TemporaryDirectory(prefix='nested-editor-') as directory:
            root = Path(directory)
            home = root / 'home'
            home.mkdir()
            sockets = root / 'sockets'
            sockets.mkdir(mode=0o700)
            env = {k: v for k, v in os.environ.items() if not k.startswith(('XDG_', 'TMUX', 'NVIM', 'GIT_'))}
            env.update(HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'),
                       XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(home / '.local/state'),
                       TMUX_TMPDIR=str(sockets), TERM='xterm-256color', APPIMAGE_EXTRACT_AND_RUN='1',
                       NVIM_NOTTYFAST='1',
                       GIT_CONFIG_NOSYSTEM='1', GIT_CONFIG_GLOBAL='/dev/null',
                       SNACKS_TEST_DIR=str(SNACKS), EDITOR_TEST_ROOT=str(REPO),
                       EDITOR_TEST_REPO=str(root / 'git-work'), EDITOR_TEST_READY=str(root / 'ready'),
                       EDITOR_TEST_RESULT=str(root / 'result'), NVIM_LOG_FILE=str(root / 'nvim.log'))
            env['PATH'] = str(home / '.local/bin') + os.pathsep + env.get('PATH', '')
            s.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', '--skip-plugins'],
                  env=env, stdout=s.DEVNULL, check=True)
            repository = root / 'git-work'
            s.run(['git', 'init', '-q', str(repository)], env=env, check=True)
            for key, value in [('user.name', 'Editor Test'), ('user.email', 'editor@example.invalid'),
                               ('core.editor', 'vim -Nu NONE -n'), ('commit.gpgsign', 'false')]:
                s.run(['git', '-C', str(repository), 'config', key, value], env=env, check=True)
            # Simulate editor endpoints retained by an older server/session.
            env.update(NVIM='/tmp/parent-neovim', VIMRUNTIME='/tmp/parent-neovim-runtime',
                       GIT_EDITOR='nvim --server /tmp/parent-neovim --remote-wait')
            tmux = ['tmux', '-L', 'lazyvim']
            child = master = None
            output = bytearray()
            try:
                s.run(tmux + ['-f', str(home / '.config/tmux/lazyvim.conf'),
                              'new-session', '-d', '-s', 'editor'], env=env, check=True)
                child, master = pty.fork()
                if child == 0:
                    # Leave the outer Neovim's own runtime intact. Its terminal launcher clears child overrides.
                    child_env = dict(env)
                    child_env.pop('VIMRUNTIME', None)
                    os.execve(NVIM, [NVIM, '-u', 'NONE', '-i', 'NONE', '-n', '-c',
                                    'luafile ' + str(REPO / 'tests/nested-editor.lua')], child_env)
                fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', 36, 120, 0, 0))
                sent = False
                deadline = time.monotonic() + 15
                while True:
                    readable, _, _ = select.select([master], [], [], .05)
                    if readable:
                        try:
                            output.extend(os.read(master, 65536))
                        except OSError:
                            pass
                    if not sent and (root / 'ready').exists():
                        os.write(master, b'iIndependent terminal editor\x1b\x1b:wq\r')
                        sent = True
                    waited, status = os.waitpid(child, os.WNOHANG)
                    if waited:
                        child = None
                        self.assertEqual(os.waitstatus_to_exitcode(status), 0, output[-1600:].decode(errors='replace'))
                        break
                    self.assertLess(time.monotonic(), deadline, output[-1600:].decode(errors='replace'))
                self.assertTrue(sent)
                self.assertIn('PASS:', (root / 'result').read_text())
                subject = s.check_output(['git', '-C', str(repository), 'log', '-1', '--format=%s'], env=env, text=True)
                self.assertEqual(subject.strip(), 'Independent terminal editor')
            finally:
                if os.environ.get('EDITOR_TEST_DEBUG_LOG'):
                    Path(os.environ['EDITOR_TEST_DEBUG_LOG']).write_bytes(output)
                if child:
                    try:
                        os.kill(child, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    os.waitpid(child, 0)
                if master is not None:
                    os.close(master)
                stop_tmux_servers(env)


if __name__ == '__main__':
    unittest.main()
