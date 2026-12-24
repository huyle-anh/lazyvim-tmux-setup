# SPDX-License-Identifier: Apache-2.0
"""Send real Space t t input through a Snacks terminal and tmux to Neovim."""
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import shutil
import signal
import struct
import subprocess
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
                     and shutil.which('tmux'),
                     'Set RUN_NVIM_TESTS=1; Neovim, tmux and Snacks are required')
class NestedTerminalTests(unittest.TestCase):
    def test_space_tt_reaches_nested_editor_and_callgraph(self):
        with tempfile.TemporaryDirectory(prefix='nested-terminal-') as directory:
            root = Path(directory)
            home = root / 'home'
            home.mkdir()
            sockets = root / 'sockets'
            sockets.mkdir(mode=0o700)
            env = {k: v for k, v in os.environ.items() if not k.startswith(('XDG_', 'TMUX', 'NVIM'))}
            env.update(HOME=str(home), XDG_CONFIG_HOME=str(home / '.config'),
                       XDG_DATA_HOME=str(home / '.local/share'), XDG_STATE_HOME=str(home / '.local/state'),
                       TMUX_TMPDIR=str(sockets), TERM='xterm-256color', APPIMAGE_EXTRACT_AND_RUN='1',
                       SNACKS_TEST_DIR=str(SNACKS), NVIM_NOTTYFAST='1',
                       NESTED_TERMINAL_TEST_ROOT=str(REPO), NESTED_TERMINAL_STATE=str(root),
                       NESTED_TERMINAL_ROLE='outer', NVIM_LOG_FILE=str(root / 'nvim.log'))
            env['PATH'] = str(home / '.local/bin') + os.pathsep + env.get('PATH', '')
            subprocess.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', '--skip-plugins'],
                           env=env, stdout=subprocess.DEVNULL, check=True)
            child = master = None
            output = bytearray()

            def state(role):
                try:
                    return json.loads((root / (role + '.json')).read_text())
                except FileNotFoundError:
                    return {}

            def until(predicate):
                deadline = time.monotonic() + 8
                while time.monotonic() < deadline:
                    readable, _, _ = select.select([master], [], [], .02)
                    if readable:
                        try:
                            output.extend(os.read(master, 65536))
                            del output[:-2000]
                        except OSError:
                            pass
                    if predicate():
                        return
                self.fail(f'Nested terminal timed out: outer={state("outer")}, '
                          f'inner={state("inner")}\n{output.decode(errors="replace")}')

            tmux = ['tmux', '-L', 'lazyvim']

            def hide_inner():
                # Send terminal Normal mode directly to the inner editor.
                subprocess.run(tmux + ['send-keys', '-t', 'nested', 'C-\\', 'C-n'], env=env, check=True)
                until(lambda: state('inner').get('mode') == 'nt')
                os.write(master, b' tt')
                until(lambda: not state('inner').get('terminal') and state('inner').get('mode') == 'n')

            try:
                subprocess.run(tmux + ['-f', str(home / '.config/tmux/lazyvim.conf'),
                                'new-session', '-d', '-s', 'nested'], env=env, check=True)
                child, master = pty.fork()
                if child == 0:
                    os.execve(NVIM, [NVIM, '-u', 'NONE', '-i', 'NONE', '-n', '-c',
                                    'luafile ' + str(REPO / 'tests/nested-terminal.lua')], env)
                fcntl.ioctl(master, termios.TIOCSWINSZ, struct.pack('HHHH', 46, 160, 0, 0))
                until(lambda: state('inner').get('mode') == 'n' and state('outer').get('mode') == 't')
                outer_channel = state('outer')['channel']
                os.write(master, b' tt')
                until(lambda: state('inner').get('terminal') and state('inner').get('mode') == 't')
                self.assertTrue(state('outer')['terminal'], 'Outer mapping hid the nested editor')
                hide_inner()
                os.write(master, b' cg')
                until(lambda: state('inner').get('graph'))
                before = state('inner')
                os.write(master, b' tt')
                until(lambda: state('inner').get('docked') and state('inner').get('mode') == 't')
                after = state('inner')
                self.assertEqual(after['channel'], before['channel'])
                self.assertEqual(after['editor_size'], before['editor_size'])
                self.assertTrue(state('outer')['terminal'])
                self.assertEqual(state('outer')['channel'], outer_channel)
                # Ctrl+/ still controls the outer terminal and keeps both jobs alive.
                os.write(master, b'\x1f')
                until(lambda: not state('outer').get('terminal') and state('outer').get('mode') == 'n')
                os.write(master, b'\x1f')
                until(lambda: state('outer').get('terminal') and state('outer').get('mode') == 't')
                self.assertEqual(state('inner')['channel'], after['channel'])
                hide_inner()
                os.write(master, b':qa!\r')
                until(lambda: subprocess.check_output(tmux + ['display-message', '-p', '-t', 'nested',
                      '#{pane_current_command}'], env=env, text=True).strip() == 'bash')
                # Bash must retain the outer hide/show behavior after Neovim exits.
                os.write(master, b'\x1f')
                until(lambda: not state('outer').get('terminal') and state('outer').get('mode') == 'n')
                os.write(master, b'\x1f')
                until(lambda: state('outer').get('terminal') and state('outer').get('mode') == 't')
                self.assertEqual(state('outer')['channel'], outer_channel)
            finally:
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
