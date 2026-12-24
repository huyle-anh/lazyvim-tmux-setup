# SPDX-License-Identifier: Apache-2.0
"""Exercise terminal mouse selection with Neovim and an isolated clipboard."""
import os
import pty
import select
import signal
import time
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

from tmux_processes import stop_tmux_servers

REPO = Path(__file__).resolve().parents[1]


@unittest.skipUnless(os.environ.get('RUN_NVIM_TESTS') == '1' and shutil.which('nvim'),
                     'Set RUN_NVIM_TESTS=1; Neovim is required')
class TerminalClipboardTests(unittest.TestCase):
    def test_mouse_release_copies_callgraph(self):
        for case in ('callgraph', 'macro'):
            with self.subTest(case=case):
                self.run_case(False, case)

    def test_mouse_release_copies_editor_files(self):
        for case in ('code', 'markdown', 'text', 'unicode', 'multiline', 'double_click'):
            with self.subTest(case=case):
                self.run_case(False, case)

    def test_mouse_release_copies_terminal_selection(self):
        self.run_case(False)

    @unittest.skipUnless(shutil.which('tmux'), 'tmux is required')
    def test_mouse_release_inside_neovim_and_tmux(self):
        self.run_case(True)

    def run_case(self, inner, editor_case=None):
        with tempfile.TemporaryDirectory(prefix='terminal-clipboard-') as directory:
            root = Path(directory)
            home = root / 'home'
            home.mkdir()
            sockets = root / 'sockets'
            sockets.mkdir(mode=0o700)
            binary = root / 'bin'
            binary.mkdir()
            xclip = binary / 'xclip'
            xclip.write_text('#!/usr/bin/env python3\nimport os,sys\n'
                             'from pathlib import Path\n'
                             'Path(os.environ["COPY_TEST_OUTPUT"]).write_bytes(sys.stdin.buffer.read())\n')
            xclip.chmod(0o755)
            env = {k: v for k, v in os.environ.items() if not k.startswith(('XDG_', 'TMUX', 'NVIM'))}
            env.update(HOME=str(home), TMUX_TMPDIR=str(sockets),
                       CLIPBOARD_TEST_INNER='1' if inner else '0',
                       XDG_CONFIG_HOME=str(home / '.config'),
                       XDG_DATA_HOME=str(home / '.local/share'),
                       XDG_STATE_HOME=str(home / '.local/state'), APPIMAGE_EXTRACT_AND_RUN='1', CLIPBOARD_TEST_ROOT=str(REPO),
                       COPY_TEST_OUTPUT=str(root / 'clipboard'), COPY_TEST_RESULT=str(root / 'result'),
                       NVIM_NOTTYFAST='1', TERM='xterm-256color', DISPLAY='clipboard-test:0',
                       PATH=str(binary) + os.pathsep + env.get('PATH', ''))
            if editor_case:
                env['CLIPBOARD_EDITOR_CASE'] = editor_case
            helper = home / '.local/bin/lazyvim-copy-clipboard'
            helper.parent.mkdir(parents=True)
            shutil.copy2(REPO / 'bin/lazyvim-copy-clipboard', helper)
            if inner:
                subprocess.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', '--skip-plugins'],
                               env=env, stdout=subprocess.DEVNULL, check=True)
            child, master = pty.fork()
            if child == 0:
                os.execvpe('nvim', ['nvim', '-u', 'NONE', '-i', 'NONE', '-n', '-c',
                                   'luafile ' + str(REPO / 'tests' / (
                                       'editor-clipboard.lua' if editor_case else 'terminal-clipboard.lua'))], env)
            output = bytearray()
            deadline = time.monotonic() + 10
            try:
                while True:
                    readable, _, _ = select.select([master], [], [], .05)
                    if readable:
                        try:
                            output.extend(os.read(master, 65536))
                        except OSError:
                            pass
                    waited, status = os.waitpid(child, os.WNOHANG)
                    if waited:
                        child = None
                        result = (root / 'result').read_text() if (root / 'result').exists() else ''
                        self.assertEqual(os.waitstatus_to_exitcode(status), 0,
                                         result + output[-1000:].decode(errors='replace'))
                        self.assertIn('PASS:', result)
                        break
                    self.assertLess(time.monotonic(), deadline, output[-1000:].decode(errors='replace'))
            finally:
                if child is not None:
                    try:
                        os.kill(child, signal.SIGTERM)
                    except ProcessLookupError:
                        pass
                    os.waitpid(child, 0)
                os.close(master)
                if inner:
                    stop_tmux_servers(env)
