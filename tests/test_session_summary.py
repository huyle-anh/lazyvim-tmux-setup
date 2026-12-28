# SPDX-License-Identifier: Apache-2.0
"""Check one-time startup summaries without accessing the user's tmux servers."""
import errno
import os
from pathlib import Path
import pty
import subprocess
import tempfile
import unittest

CONFIG = Path(__file__).resolve().parents[1] / 'config'
SCRIPT = CONFIG / 'tmux-session-summary.bash'


class SessionSummaryTests(unittest.TestCase):
    def run_shell(self, *, inside=False, interactive=True, tty=True, lazyvim=False, servers=('default', 'lazyvim')):
        with tempfile.TemporaryDirectory(prefix='session-summary-') as directory:
            log = Path(directory) / 'calls'
            env = dict(os.environ, SUMMARY_SCRIPT=str(SCRIPT), SUMMARY_CALLS=str(log))
            env.pop('TMUX', None)
            env.pop('BASH_FUNC_tmux%%', None)
            env.pop('LAZYVIM_TMUX_TERMINAL', None)
            env['SUMMARY_AVAILABLE_SERVERS'] = ' '.join(servers)
            env['SUMMARY_ROUTER'] = str(CONFIG / 'lazyvim-shell.bash')
            if inside:
                env['TMUX'] = '/tmp/test-socket,123,0'
            binary = Path(directory) / 'tmux'
            binary.write_text('#!/bin/bash\nserver=default\n'
                              'if [[ "$1" == -L ]]; then server=$2; fi\n'
                              'printf "%s\\n" "$server" >> "$SUMMARY_CALLS"\n'
                              '[[ " $SUMMARY_AVAILABLE_SERVERS " == *" $server "* ]] || exit 1\n'
                              'printf "%s-work\\t2\\tdetached\\n" "$server"\n')
            binary.chmod(0o755)
            env['PATH'] = directory + os.pathsep + str(CONFIG.parent / 'bin') + os.pathsep + env.get('PATH', '')
            code = 'source "$SUMMARY_ROUTER"; ' if lazyvim else ''
            code += 'source "$SUMMARY_SCRIPT"; source "$SUMMARY_SCRIPT"'
            args = ['bash', '--noprofile', '--norc', '-ic' if interactive else '-c', code]
            master = slave = None
            try:
                if tty:
                    master, slave = pty.openpty()
                result = subprocess.run(args, env=env, stdin=subprocess.DEVNULL,
                                        stdout=slave if tty else subprocess.PIPE,
                                        stderr=subprocess.PIPE, timeout=5)
                self.assertEqual(result.returncode, 0, result.stderr)
                if tty:
                    os.close(slave)
                    slave = None
                    output = bytearray()
                    while True:
                        try:
                            chunk = os.read(master, 65536)
                        except OSError as error:
                            if error.errno != errno.EIO:
                                raise
                            break
                        if not chunk:
                            break
                        output.extend(chunk)
                else:
                    output = result.stdout
                calls = log.read_text().splitlines() if log.exists() else []
                return output.decode(), calls
            finally:
                if slave is not None:
                    os.close(slave)
                if master is not None:
                    os.close(master)

    def test_router_stays_out_of_child_scripts(self):
        env = {k: v for k, v in os.environ.items() if not k.startswith('BASH_FUNC_')}
        result = subprocess.run(['bash', '-c', 'source "$1"; declare -F tmux; bash -c "declare -F tmux || echo none"',
                                 '_', str(CONFIG / 'lazyvim-shell.bash')],
                                env=env, capture_output=True, text=True, check=True)
        self.assertEqual(result.stdout.split(), ['tmux', 'none'])

    def test_summary_printed_once_for_each_terminal_context(self):
        for lazyvim, server, other in ((False, 'default', 'lazyvim'), (True, 'lazyvim', 'default')):
            with self.subTest(lazyvim=lazyvim):
                output, calls = self.run_shell(lazyvim=lazyvim)
                self.assertEqual(output.count('Tmux sessions'), 1)
                self.assertIn(server + '-work', output)
                self.assertIn('│ Windows │ Status   │', output)
                self.assertIn('│       2 │ detached │', output)
                self.assertFalse(output.startswith('\r\n'))
                self.assertNotIn('\r\n\r\n', output)
                self.assertNotIn(other + '-work', output)
                self.assertEqual(calls, [server])

    def test_inside_tmux_never_queries_or_prints(self):
        self.assertEqual(self.run_shell(inside=True), ('', []))

    def test_noninteractive_shell_never_queries_or_prints(self):
        self.assertEqual(self.run_shell(interactive=False), ('', []))

    def test_redirected_output_never_queries_or_prints(self):
        self.assertEqual(self.run_shell(tty=False), ('', []))

    def test_no_sessions_is_reported_once_for_each_terminal_context(self):
        for lazyvim, server in ((False, 'default'), (True, 'lazyvim')):
            with self.subTest(lazyvim=lazyvim):
                output, calls = self.run_shell(lazyvim=lazyvim, servers=())
                self.assertEqual(output, 'Tmux sessions: none\r\n')
                self.assertEqual(calls, [server])

    def test_other_server_is_not_used_as_a_fallback(self):
        for lazyvim, server, other in ((False, 'default', 'lazyvim'), (True, 'lazyvim', 'default')):
            with self.subTest(lazyvim=lazyvim):
                output, calls = self.run_shell(lazyvim=lazyvim, servers=(other,))
                self.assertEqual(output, 'Tmux sessions: none\r\n')
                self.assertNotIn('-work', output)
                self.assertEqual(calls, [server])

    def test_table_resizes_names_and_aligns_unicode_and_status(self):
        renderer = CONFIG.parent / 'bin/lazyvim-tmux-session-table'
        result = subprocess.run([str(renderer)],
                                input='測試\t1\tdetached\nabcd\t12\tattached\nlong-session-name\t2\tdetached\n',
                                text=True, capture_output=True, check=True)
        self.assertEqual(result.stderr, '')
        lines = result.stdout.splitlines()
        self.assertEqual(len(lines), 8)
        self.assertEqual(lines[0], 'Tmux sessions')
        self.assertIn('│ 測試' + ' ' * 14 + '│       1 │ detached │', lines)
        self.assertIn('│ abcd' + ' ' * 14 + '│      12 │ attached │', lines)
        self.assertIn('│ long-session-name │       2 │ detached │', lines)
        self.assertTrue(lines[-1].startswith('└'))
