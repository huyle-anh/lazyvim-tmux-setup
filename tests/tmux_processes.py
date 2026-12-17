# SPDX-License-Identifier: Apache-2.0
"""Stop private test servers and wait for shells/jobs before deleting HOME."""
import os
from pathlib import Path
import signal
import subprocess
import tempfile
import time


def _writers(marker):
    expected = ('TMUX_TMPDIR=' + marker).encode()
    processes = []
    for process in Path('/proc').iterdir():
        if not process.name.isdigit():
            continue
        try:
            if expected not in (process / 'environ').read_bytes().split(b'\0'):
                continue
            state = (process / 'stat').read_text().rsplit(')', 1)[1].split()[0]
            if state != 'Z':
                processes.append(int(process.name))
        except (OSError, IndexError):
            continue
    return processes


def stop_tmux_servers(env, servers=('lazyvim',)):
    marker = env.get('TMUX_TMPDIR', '')
    if (not marker or marker == os.environ.get('TMUX_TMPDIR')
            or not Path(marker).resolve().is_relative_to(Path(tempfile.gettempdir()).resolve())):
        raise ValueError('Cleanup requires a private test socket directory')
    for server in servers:
        subprocess.run(['tmux', '-L', server, 'kill-server'], env=env,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=5)
    # kill-server acknowledges the request before pane shells finish exiting.
    # Their history/cache writes must finish before TemporaryDirectory.cleanup.
    for action in (None, signal.SIGTERM, signal.SIGKILL):
        if action is not None:
            for pid in _writers(marker):
                try:
                    os.kill(pid, action)
                except ProcessLookupError:
                    pass
        deadline = time.monotonic() + 2
        empty = False
        while time.monotonic() < deadline:
            remaining = _writers(marker)
            if not remaining:
                if empty:
                    return
                empty = True
            else:
                empty = False
            time.sleep(.02)
    raise RuntimeError(f'Test processes still running after tmux shutdown: {remaining}')
