# SPDX-License-Identifier: Apache-2.0
import io
import os
from pathlib import Path
import runpy
import subprocess
import unittest
from unittest.mock import patch

HELPER = Path(__file__).resolve().parents[1] / 'bin/lazyvim-copy-clipboard'


class ClipboardTests(unittest.TestCase):
    def setUp(self):
        self.helper = runpy.run_path(str(HELPER))
        self.calls = []
        self.stdin = io.TextIOWrapper(io.BytesIO('selected text tiếng Việt'.encode()))
        self.addCleanup(self.stdin.close)

    def run_helper(self, working, check=False, timeout=False):
        def run(args, **kwargs):
            if args[0] == 'tmux':
                display = 'localhost:10.0' if args[1:3] == ['-L', 'default'] else 'localhost:11.0'
                return subprocess.CompletedProcess(args, 0, 'DISPLAY=' + display + '\n')
            self.calls.append((kwargs['env']['DISPLAY'], kwargs['input']))
            if timeout and len(self.calls) == 1:
                raise subprocess.TimeoutExpired(args, 5)
            if kwargs['env']['DISPLAY'] == working:
                return subprocess.CompletedProcess(args, 0)
            kwargs['stderr'].write(b"Can't open display")
            return subprocess.CompletedProcess(args, 1)

        with patch.dict(os.environ, {'DISPLAY': 'localhost:11.0'}), \
                patch('subprocess.run', side_effect=run), \
                patch('sys.stdin', self.stdin), \
                patch('sys.argv', ['helper', '--check'] if check else ['helper']):
            self.helper['main']()

    def test_stale_display_retries_same_selection_on_default_server(self):
        self.run_helper('localhost:10.0')
        self.assertEqual(self.calls, [
            ('localhost:11.0', 'selected text tiếng Việt'.encode()),
            ('localhost:10.0', 'selected text tiếng Việt'.encode()),
        ])

    def test_working_inherited_display_needs_no_fallback(self):
        self.run_helper('localhost:11.0')
        self.assertEqual(len(self.calls), 1)

    def test_timeout_falls_back(self):
        self.run_helper('localhost:10.0', timeout=True)
        self.assertEqual(len(self.calls), 2)

    def test_check_is_read_only(self):
        self.run_helper('localhost:10.0', check=True)
        self.assertTrue(all(data is None for _, data in self.calls))

    def test_all_displays_fail_with_actionable_error(self):
        with self.assertRaisesRegex(SystemExit, 'Reconnect with ssh -Y'):
            self.run_helper(None)
        self.assertEqual(len(self.calls), 2)

    def test_missing_display_and_tmux_is_actionable(self):
        with patch.dict(os.environ, {}, clear=True), \
                patch('subprocess.run', side_effect=FileNotFoundError), \
                patch('sys.argv', ['helper', '--check']):
            with self.assertRaisesRegex(SystemExit, 'No X11 DISPLAY available'):
                self.helper['main']()

    def test_tmux_failure_is_visible_without_hiding_stderr(self):
        with patch.dict(os.environ, {'TMUX': '/tmp/test-socket,1,0'}), \
                patch('subprocess.run') as run:
            with self.assertRaisesRegex(SystemExit, 'specific X11 error'):
                self.helper['fail']('specific X11 error')
        command = run.call_args.args[0]
        self.assertEqual(command[:4], ['tmux', 'display-message', '-d', '5000'])
        self.assertIn('Clipboard copy failed', command[-1])

    def test_failed_notification_does_not_hide_original_error(self):
        with patch.dict(os.environ, {'TMUX': '/tmp/test-socket,1,0'}), \
                patch('subprocess.run', side_effect=FileNotFoundError):
            with self.assertRaisesRegex(SystemExit, 'specific X11 error'):
                self.helper['fail']('specific X11 error')
