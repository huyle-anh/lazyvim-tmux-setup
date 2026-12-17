# SPDX-License-Identifier: Apache-2.0
"""Reproduce a pane shell writing history after kill-server returns."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import time
import unittest

from tmux_processes import stop_tmux_servers


@unittest.skipUnless(shutil.which('tmux') and Path('/proc').is_dir(), 'Linux and tmux are required')
class TmuxProcessTests(unittest.TestCase):
    def test_cleanup_waits_for_late_history_write(self):
        with tempfile.TemporaryDirectory(prefix='tmux-late-write-') as directory:
            root = Path(directory)
            home = root / 'home'
            home.mkdir()
            sockets = root / 'sockets'
            sockets.mkdir(mode=0o700)
            env = dict(os.environ, HOME=str(home), TMUX_TMPDIR=str(sockets))
            env.pop('TMUX', None)
            script = root / 'writer.sh'
            script.write_text('trap \'sleep 0.2; printf "history\\n" > "$HOME/.bash_history"; exit 0\' HUP TERM\n'
                              ': > "$HOME/ready"\nwhile :; do sleep 1; done\n')
            try:
                subprocess.run(['tmux', '-L', 'lazyvim', '-f', '/dev/null', 'new-session', '-d',
                                '-s', 'writer', '/bin/bash', '--noprofile', '--norc', str(script)],
                               env=env, check=True)
                deadline = time.monotonic() + 3
                while not (home / 'ready').exists() and time.monotonic() < deadline:
                    time.sleep(.02)
                self.assertTrue((home / 'ready').exists(), 'Test pane shell did not start')
                stop_tmux_servers(env)
                self.assertEqual((home / '.bash_history').read_text(), 'history\n')
            finally:
                stop_tmux_servers(env)
