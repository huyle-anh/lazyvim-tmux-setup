# SPDX-License-Identifier: Apache-2.0
"""Real tmux client verification in a different HOME/XDG/socket namespace."""
import os
from pathlib import Path
import pty
import select
import shlex
import shutil
import subprocess as s
import tempfile
import time
import unittest

from tmux_processes import stop_tmux_servers

REPO = Path(__file__).resolve().parents[1]


@unittest.skipUnless(os.environ.get('RUN_TMUX_TESTS') == '1' and shutil.which('tmux'),
                     'Set RUN_TMUX_TESTS=1 to run the real terminal integration test')
class TmuxTests(unittest.TestCase):
    def test_portable_terminal_and_sessions(self):
        with tempfile.TemporaryDirectory(prefix='portable-editor-') as directory:
            root = Path(directory)
            home = root / 'quoted user'
            home.mkdir()
            sockets = root / 'sockets'
            sockets.mkdir(mode=0o700)
            env = {k: v for k, v in os.environ.items() if not k.startswith(('XDG_', 'TMUX', 'NVIM'))}
            env.update(HOME=str(home), XDG_CONFIG_HOME=str(home / 'xdg config'),
                       XDG_DATA_HOME=str(home / 'xdg data'), XDG_STATE_HOME=str(home / 'xdg state'),
                       TMUX_TMPDIR=str(sockets), TERM='xterm-256color')
            env.update(NVIM='/tmp/parent-neovim', NVIM_LISTEN_ADDRESS='/tmp/parent-neovim',
                       VIM='/tmp/parent-neovim', VIMRUNTIME='/tmp/parent-neovim-runtime',
                       EDITOR='nvim --server /tmp/parent-neovim', VISUAL='nvim --remote',
                       GIT_EDITOR='nvim --remote-wait', GIT_SEQUENCE_EDITOR='nvim --remote-wait')
            s.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', '--skip-plugins'],
                  env=env, stdout=s.DEVNULL, check=True)
            fake_bin = root / 'bin'
            fake_bin.mkdir()
            clipboard = root / 'clipboard'
            xclip = fake_bin / 'xclip'
            xclip.write_text('#!/usr/bin/env python3\nimport os,sys\n'
                             'from pathlib import Path\n'
                             'Path(os.environ["COPY_TEST_OUTPUT"]).write_bytes(sys.stdin.buffer.read())\n')
            xclip.chmod(0o755)
            env.update(PATH=str(fake_bin) + os.pathsep + env.get('PATH', ''),
                       DISPLAY='clipboard-test:0', COPY_TEST_OUTPUT=str(clipboard))
            master = child = None
            output = bytearray()

            def tm(*args, check=True):
                result = s.run(['tmux', '-L', 'lazyvim', *args], env=env, capture_output=True, text=True)
                if check:
                    self.assertEqual(result.returncode, 0, result.stderr)
                return result.stdout.strip()

            def pump():
                ready, _, _ = select.select([master], [], [], .05)
                if ready:
                    try:
                        output.extend(os.read(master, 65536))
                    except OSError:
                        pass

            def until(predicate):
                end = time.monotonic() + 5
                while time.monotonic() < end:
                    if predicate():
                        return
                    pump()
                details = tm('list-clients', '-F', '#{session_name}:#{window_index} table=#{client_key_table}', check=False)
                details += '\nprefix=' + tm('show-options', '-v', '-t', 'one', 'prefix', check=False)
                details += '\nbinding=' + tm('list-keys', '-T', 'prefix', '`', check=False)
                self.fail('Timed out: ' + details + '\n' + output[-500:].decode(errors='replace'))

            def send(data):
                os.write(master, data)
                # Allow tmux to redraw before the next command/prefix.
                end = time.monotonic() + .15
                while time.monotonic() < end:
                    pump()

            try:
                child, master = pty.fork()
                if child == 0:
                    os.execve(str(home / '.local/bin/lazyvim-tmux'),
                              [str(home / '.local/bin/lazyvim-tmux')], env)
                send(b'printf "PLAIN:%s\\n" "${TMUX:-none}"\r')
                until(lambda: b'PLAIN:none' in output)
                fields = ('NVIM', 'NVIM_LISTEN_ADDRESS', 'VIM', 'VIMRUNTIME',
                          'EDITOR', 'VISUAL', 'GIT_EDITOR', 'GIT_SEQUENCE_EDITOR')
                command = "printf 'EDITOR_ENV:" + '/'.join(['%s'] * len(fields)) + "\\n' "
                command += ' '.join('"${' + name + '-unset}"' for name in fields) + '\r'
                expected = ('EDITOR_ENV:' + '/'.join(['unset'] * len(fields))).encode()
                send(command.encode())
                until(lambda: expected in output)
                send(b'tmux new -s one\r')
                until(lambda: tm('list-clients', '-F', '#{session_name}', check=False) == 'one')
                self.assertNotIn('Tmux sessions', tm('capture-pane', '-p'))
                self.assertEqual(tm('show-options', '-g', 'prefix'), 'prefix `')
                self.assertEqual(tm('show-options', '-g', 'prefix2'), 'prefix2 C-a')
                tm('new-session', '-d', '-s', 'two')
                # Tab still switches sessions, including a freshly attached client.
                send(b'`\t')
                until(lambda: tm('list-clients', '-F', '#{session_name}') == 'two')
                send(b'`\t')
                until(lambda: tm('list-clients', '-F', '#{session_name}') == 'one')
                # A session with one window must not jump to another session.
                send(b'``')
                self.assertEqual(tm('list-clients', '-F', '#{session_name}'), 'one')
                tm('new-window', '-d', '-t', 'one:2', '-n', 'build')
                tm('new-window', '-d', '-t', 'one:3', '-n', 'logs')
                for target in ('one:2', 'one:3'):
                    tm('send-keys', '-t', target, "printf 'WINDOW_READY\\n'", 'Enter')
                    until(lambda: any(line.startswith('WINDOW_READY')
                                      for line in tm('capture-pane', '-p', '-t', target).splitlines()))
                tm('select-window', '-t', 'one:2')
                send(b'``')
                until(lambda: tm('display-message', '-p', '-t', 'one', '#{window_index}') == '1')
                send(b'``')
                until(lambda: tm('display-message', '-p', '-t', 'one', '#{window_index}') == '2')
                # The pair follows window history rather than fixed indices 1/2.
                tm('select-window', '-t', 'one:3')
                send(b'``')
                until(lambda: tm('display-message', '-p', '-t', 'one', '#{window_index}') == '2')
                send(b'``')
                until(lambda: tm('display-message', '-p', '-t', 'one', '#{window_index}') == '3')
                self.assertEqual(tm('list-clients', '-F', '#{session_name}'), 'one')
                self.assertEqual(tm('display-message', '-p', '-t', 'two', '#{window_index}'), '1')
                # Updating files alone cannot change a running server's old binding.
                legacy = shlex.quote(str(home / '.local/bin/lazyvim-last-session')) + ' #{q:client_name}'
                tm('bind-key', '`', 'run-shell', legacy)
                panes_before = tm('list-panes', '-a', '-F', '#{pane_id}:#{pane_pid}')
                result = s.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', '--skip-plugins'],
                               env=env, capture_output=True, text=True, check=True)
                self.assertIn('tmux -L lazyvim source-file', result.stdout)
                self.assertIn('lazyvim-last-session', tm('list-keys', '-T', 'prefix', '`'))
                send(b'`r')
                until(lambda: 'last-window' in tm('list-keys', '-T', 'prefix', '`'))
                self.assertEqual(tm('list-panes', '-a', '-F', '#{pane_id}:#{pane_pid}'), panes_before)
                self.assertEqual(tm('display-message', '-p', '-t', 'one', '#{window_index}'), '3')
                send(b'``')
                until(lambda: tm('display-message', '-p', '-t', 'one', '#{window_index}') == '2')
                self.assertEqual(tm('list-clients', '-F', '#{session_name}'), 'one')
                tm('select-window', '-t', 'one:1')
                send(b"printf 'LITERAL:%s\\n' '")
                send(b'`\x1b')
                send(b"'\r")
                until(lambda: b'LITERAL:`' in output)
                send(b'`\t')
                until(lambda: tm('list-clients', '-F', '#{session_name}') == 'two')
                send(b'tmux attach -t one\r')
                until(lambda: tm('list-clients', '-F', '#{session_name}') == 'one')
                send(b'tmux a -ttwo\r')
                until(lambda: tm('list-clients', '-F', '#{session_name}') == 'two')
                send(b'tmux at\r')
                until(lambda: tm('list-clients', '-F', '#{session_name}') == 'one')
                self.assertNotIn(b'sessions should be nested', output)
                self.assertEqual(len(tm('list-clients').splitlines()), 1)
                for name in fields:
                    tm('set-environment', '-g', name, 'stale-parent-editor')
                    tm('set-environment', '-t', 'one', name, 'stale-parent-editor')
                send(b'`%')
                until(lambda: len(tm('list-panes').splitlines()) == 2)
                output.clear()
                send(command.encode())
                until(lambda: expected.decode() in ''.join(tm('capture-pane', '-p').split()))
                send(b'printf "EDITOR_PICK:%s\\n" "$(git -c core.editor=vim var GIT_EDITOR)"\r')
                until(lambda: b'EDITOR_PICK:vim' in output)
                right = tm('display-message', '-p', '#{pane_id}')
                send(b'`\x1b[D')
                self.assertNotEqual(tm('display-message', '-p', '#{pane_id}'), right)
                send(b'`\x1b[C')
                self.assertEqual(tm('display-message', '-p', '#{pane_id}'), right)
                self.assertIn('paste-buffer -p', tm('list-keys', '-T', 'prefix', 'p'))
                self.assertIn('lazyvim-copy-clipboard', tm('list-keys', '-T', 'copy-mode', 'MouseDragEnd1Pane'))
                # Exercise real mouse events, tmux selection and the installed helper.
                for mode in ('vi', 'emacs'):
                    tm('set-window-option', 'mode-keys', mode)
                    send(b"printf '\\033[2J\\033[HSELECT_COPY_MOUSE\\n'\r")
                    until(lambda: any(line.startswith('SELECT_COPY_MOUSE')
                                      for line in tm('capture-pane', '-p').splitlines()))
                    lines = tm('capture-pane', '-p').splitlines()
                    row = next(i for i, line in enumerate(lines)
                               if line.startswith('SELECT_COPY_MOUSE'))
                    row += int(tm('display-message', '-p', '#{pane_top}')) + 1
                    left = int(tm('display-message', '-p', '#{pane_left}')) + 1
                    clipboard.unlink(missing_ok=True)
                    send(f'\x1b[<0;{left};{row}M'.encode())
                    send(f'\x1b[<32;{left + 17};{row}M'.encode())
                    send(f'\x1b[<0;{left + 17};{row}m'.encode())
                    until(lambda: clipboard.exists())
                    self.assertIn(clipboard.read_bytes(), (b'SELECT_COPY_MOUSE', b'SELECT_COPY_MOUSE\n'))
                    self.assertEqual(tm('display-message', '-p', '#{pane_in_mode}'), '0')
                fake_claude = root / 'fake-claude'
                fake_claude.write_text("exec -a claude sh -c 'printf \"\\033[2J\\033[H"
                                       "\\033[?1000h\\033[?1006hCLAUDE_MOUSE_COPY\\n\"; read x; "
                                       "printf \"\\033[?1000l\\033[?1006l\"'\n")
                send(f'bash {shlex.quote(str(fake_claude))}\r'.encode())
                until(lambda: tm('display-message', '-p', '#{pane_current_command} #{mouse_any_flag}')
                      == 'claude 1')
                lines = tm('capture-pane', '-p').splitlines()
                row = next(i for i, line in enumerate(lines) if line.startswith('CLAUDE_MOUSE_COPY'))
                row += int(tm('display-message', '-p', '#{pane_top}')) + 1
                left = int(tm('display-message', '-p', '#{pane_left}')) + 1
                clipboard.unlink(missing_ok=True)
                send(f'\x1b[<0;{left};{row}M'.encode())
                send(f'\x1b[<32;{left + 17};{row}M'.encode())
                send(f'\x1b[<0;{left + 17};{row}m'.encode())
                until(lambda: clipboard.exists())
                self.assertIn(clipboard.read_bytes(), (b'CLAUDE_MOUSE_COPY', b'CLAUDE_MOUSE_COPY\n'))
                send(b'\r')
                until(lambda: tm('display-message', '-p', '#{pane_current_command}') == 'bash')
                send(b'`d')
                until(lambda: tm('list-clients', '-F', '#{session_name}') == '')
                send(b'exit\r')
                _, status = os.waitpid(child, 0)
                self.assertEqual(os.waitstatus_to_exitcode(status), 0)
                child = None
                self.assertEqual(set(tm('list-sessions', '-F', '#{session_name}').splitlines()), {'one', 'two'})
                os.close(master)
                master = None

                def verify_summary(arguments, expected, unexpected):
                    nonlocal child, master
                    output.clear()
                    child, master = pty.fork()
                    if child == 0:
                        os.execve(arguments[0], arguments, env)
                    send(b'printf "SUMMARY_READY\\n"\r')
                    notice = b'Tmux sessions\r\n' if expected else b'Tmux sessions: none'
                    until(lambda: b'SUMMARY_READY\r\n' in output and notice in output)
                    self.assertEqual(output.count(notice), 1)
                    for name in expected:
                        self.assertIn(b'\xe2\x94\x82 ' + name.encode() + b' ', output)
                    for name in unexpected:
                        self.assertNotIn(b'\xe2\x94\x82 ' + name.encode() + b' ', output)
                    send(b'source "$HOME/.bashrc"; printf "SUMMARY_RESOURCED\\n"\r')
                    until(lambda: b'SUMMARY_RESOURCED\r\n' in output)
                    self.assertEqual(output.count(notice), 1)
                    send(b'exit\r')
                    _, status = os.waitpid(child, 0)
                    child = None
                    self.assertEqual(os.waitstatus_to_exitcode(status), 0)
                    os.close(master)
                    master = None

                s.run(['tmux', '-L', 'default', '-f', '/dev/null', 'new-session', '-d', '-s', 'outside'],
                      env=env, check=True)
                verify_summary([str(home / '.local/bin/lazyvim-tmux')], ('one', 'two'), ('outside',))
                env.pop('BASH_FUNC_tmux%%', None)
                env.pop('LAZYVIM_TMUX_TERMINAL', None)
                verify_summary(['/bin/bash', '--noprofile', '--rcfile', str(home / '.bashrc'), '-i'],
                               ('outside',), ('one', 'two'))
                s.run(['tmux', '-L', 'default', 'kill-server'], env=env, check=True)
                verify_summary(['/bin/bash', '--noprofile', '--rcfile', str(home / '.bashrc'), '-i'],
                               (), ('one', 'two', 'outside'))
                s.run(['tmux', '-L', 'lazyvim', 'kill-server'], env=env, check=True)
                verify_summary([str(home / '.local/bin/lazyvim-tmux')], (), ('one', 'two', 'outside'))
            finally:
                stop_tmux_servers(env, ('lazyvim', 'default'))
                if master is not None:
                    os.close(master)
                if child is not None:
                    os.waitpid(child, 0)


if __name__ == '__main__':
    unittest.main()
