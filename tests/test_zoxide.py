# SPDX-License-Identifier: Apache-2.0
"""Exercise navigation with real zoxide, fzf and Starship in an isolated HOME."""
import fcntl
import os
from pathlib import Path
import pty
import select
import shutil
import struct
import subprocess
import tempfile
import termios
import time
import unittest

REPO = Path(__file__).resolve().parents[1]
ZOXIDE = os.environ.get('ZOXIDE_TEST_BINARY') or shutil.which('zoxide')


@unittest.skipUnless(os.environ.get('RUN_ZOXIDE_TESTS') == '1' and ZOXIDE
                     and shutil.which('fzf') and shutil.which('starship'),
                     'Set RUN_ZOXIDE_TESTS=1; zoxide, fzf and Starship are required')
class ZoxideTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='zoxide-setup-')
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.home = self.root / 'different user'
        self.home.mkdir()
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(('XDG_', 'STARSHIP_', 'TMUX', 'NVIM', '_ZO_',
                                         'FZF_', 'BASH_FUNC_', 'PROMPT_COMMAND'))}
        self.env.update(HOME=str(self.home), XDG_CONFIG_HOME=str(self.home / 'config with spaces'),
                        XDG_DATA_HOME=str(self.home / 'data with spaces'),
                        XDG_STATE_HOME=str(self.home / 'state'), XDG_CACHE_HOME=str(self.home / 'cache'),
                        TERM='xterm-256color')
        subprocess.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', '--skip-plugins'],
                       env=self.env, check=True, capture_output=True)
        for name, binary in (('zoxide', ZOXIDE), ('fzf', shutil.which('fzf')),
                             ('starship', shutil.which('starship'))):
            shutil.copy2(binary, self.home / '.local/bin' / name)
        self.env['PATH'] = str(self.home / '.local/bin') + os.pathsep + self.env.get('PATH', '')
        self.target = self.root / "zoxide-target's sources: 測試"
        self.target.mkdir()
        self.env['NAV_TARGET'] = str(self.target)

    def shell(self, code, *, interactive=True, env=None):
        return subprocess.run(['bash', '--noprofile', '--norc', '-ic' if interactive else '-c', code],
                              env=env or self.env, cwd=self.home, capture_output=True, text=True,
                              check=True, timeout=15)

    def test_activation_and_repeated_source_in_each_terminal(self):
        for socket in ('', '/tmp/zoxide-test/default,123,0', '/tmp/zoxide-test/lazyvim,123,0'):
            with self.subTest(tmux=socket):
                env = dict(self.env, TMUX=socket)
                result = self.shell('''
                    source "$HOME/.bashrc"
                    declare -F z zi >/dev/null || exit 1
                    test "$(type -t cd)" = builtin || exit 2
                    test "$STARSHIP_SHELL" = bash || exit 3
                    saved_prompt=$(declare -p PROMPT_COMMAND)
                    source "$HOME/.bashrc"
                    source "$HOME/.bashrc"
                    test "$(declare -p PROMPT_COMMAND)" = "$saved_prompt" || exit 4
                    printf '%s\n' "${PROMPT_COMMAND[@]}"
                ''', env=env)
                self.assertEqual(result.stdout.count('__zoxide_hook'), 1)
                self.assertEqual(result.stdout.count('starship_precmd'), 1)

    def test_noninteractive_shell_has_no_navigation_or_prompt_hooks(self):
        self.shell('''
            source "$HOME/.bashrc"
            ! declare -F z zi __zoxide_hook || exit 1
            test -z "${PROMPT_COMMAND-}" || exit 2
        ''', interactive=False)
        self.assertFalse((self.home / 'data with spaces/zoxide').exists())

    def test_directory_learning_and_jump_preserve_prompt_status(self):
        self.shell('''
            source "$HOME/.bashrc"
            cd "$NAV_TARGET" || exit 1
            for hook in "${PROMPT_COMMAND[@]}"; do eval "$hook"; done
            cd "$HOME" || exit 2
            for hook in "${PROMPT_COMMAND[@]}"; do eval "$hook"; done
            z zoxide-target || exit 3
            test "$PWD" = "$NAV_TARGET" || exit 4
            (exit 42)
            __zoxide_hook
            test "$?" = 42 || exit 5
        ''')
        self.assertTrue(any((self.home / 'data with spaces/zoxide').iterdir()))

    def test_interactive_z_completion(self):
        data = Path(os.environ.get('XDG_DATA_HOME', Path.home() / '.local/share'))
        ble = Path(os.environ.get('BLESH_TEST_DIR', data / 'lazyvim-tmux-setup/ble'))
        if not (ble / 'ble.sh').is_file():
            self.skipTest('Install ble.sh with setup.sh or set BLESH_TEST_DIR')
        dest = Path(self.env['XDG_DATA_HOME']) / 'lazyvim-tmux-setup/ble'
        shutil.copytree(ble, dest)
        project = self.root / 'project'
        (project / 'drivers/uart').mkdir(parents=True)
        (project / 'boards').mkdir()
        subprocess.run(['zoxide', 'add', '--', str(self.target)], env=self.env, check=True)
        child, terminal = pty.fork()
        if child == 0:
            fcntl.ioctl(1, termios.TIOCSWINSZ, struct.pack('HHHH', 32, 160, 0, 0))
            os.chdir(project)
            os.execve('/bin/bash', ['bash', '--noprofile', '--rcfile', str(self.home / '.bashrc'),
                                    '-i'], dict(self.env, LAZYVIM_Z_COMPLETION='1'))

        def send(keys, expected):
            os.write(terminal, keys)
            output = bytearray()
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                if select.select([terminal], [], [], 0.05)[0]:
                    chunk = os.read(terminal, 65536)
                    # Answer the terminal status and cursor queries from ble.sh and fzf.
                    os.write(terminal, b'\x1b[0n' * chunk.count(b'\x1b[5n')
                             + b'\x1b[3;7R' * chunk.count(b'\x1b[6n'))
                    output.extend(chunk)
                    if expected in output:
                        return output
            self.fail(f'{keys!r} expected {expected!r} in {output[-500:]!r}')

        try:
            prompt = '❯'.encode()
            send(b'', prompt)
            try:
                send(b'z bo', b'242mards/')
            except AssertionError:
                # Print ble.sh state from the same shell to locate CI-only failures.
                print(send(
                    b"\x15( _ble_edit_str='z bo' _ble_edit_ind=4;"
                    b' ble/complete/auto-complete/enter() { echo "SUGGEST=$3"; };'
                    b' ble/complete/auto-complete/source:lazyvim-z; echo "SOURCE=$?" );'
                    b' t=$EPOCHREALTIME; ble/util/msleep 100; echo "MSLEEP=$? $t $EPOCHREALTIME";'
                    b' ble/decode/has-input; echo "HAS_INPUT=$?";'
                    b' declare -p _ble_complete_auto_source bleopt_complete_auto_complete'
                    b' bleopt_complete_auto_delay bleopt_idle_interval _ble_util_idle_task'
                    b' _ble_util_msleep_tmp _ble_util_msleep_builtin_available'
                    b' _ble_util_clock_type LANG LC_ALL 2>&1; ls -d bo*/; echo DIAG_END\r',
                    b'DIAG_END\r\n').decode(errors='replace'), flush=True)
                raise
            send(b'\r', b'no match found')
            local = send(b'z\t', b'boards/  drivers/')
            self.assertNotIn(b'Zoxide history>', local)
            send(b'\t', b'zoxide-target')
            send(b'\x1b', prompt)
            send(b'\x15cd dr\t', b'drivers/')
            send(b'\x15z dr\t\t', b'uart/')
            send(b'\x15z dr', b'242mivers/')
            send(b'\x1b[C\r', prompt)
            send(b'pwd\r', os.fsencode(project / 'drivers') + b'\r\n')
            send(b'z zo\t\t', b'zoxide-target')
            send(b'\r', prompt)
            send(b'pwd\r', os.fsencode(self.target) + b'\r\n')
        finally:
            os.killpg(child, 9)
            os.waitpid(child, 0)
            os.close(terminal)

    def test_real_fzf_selection_and_cancellation(self):
        other = self.root / 'another-project'
        other.mkdir()
        subprocess.run([str(self.home / '.local/bin/zoxide'), 'add', '--', str(other), str(self.target)],
                       env=self.env, check=True, capture_output=True)
        for cancel in (False, True):
            with self.subTest(cancel=cancel):
                result_file = self.root / 'navigation-result'
                result_file.unlink(missing_ok=True)
                env = dict(self.env, TMUX='/tmp/zoxide-test/default,123,0',
                           NAV_RESULT=str(result_file), NAV_CANCEL='1' if cancel else '0')
                child, terminal = pty.fork()
                if child == 0:
                    fcntl.ioctl(1, termios.TIOCSWINSZ, struct.pack('HHHH', 32, 160, 0, 0))
                    os.chdir(self.home)
                    code = '''
                        source "$HOME/.bashrc"
                        __zoxide_hook
                        zi
                        status=$?
                        if [[ "$NAV_CANCEL" == 1 ]]; then
                            test "$status" -ne 0 || exit 1
                        else
                            test "$status" -eq 0 || exit 2
                        fi
                        printf '%s' "$PWD" > "$NAV_RESULT"
                    '''
                    os.execve('/bin/bash', ['bash', '--noprofile', '--norc', '-ic', code], env)
                output = bytearray()
                finished = False
                sent = False
                try:
                    deadline = time.monotonic() + 10
                    while time.monotonic() < deadline:
                        if select.select([terminal], [], [], 0.05)[0]:
                            try:
                                output.extend(os.read(terminal, 65536))
                            except OSError:
                                pass
                        if not sent and b'another-project' in output:
                            os.write(terminal, b'\x1b' if cancel else b'zoxide-target\r')
                            sent = True
                        pid, status = os.waitpid(child, os.WNOHANG)
                        if pid:
                            finished = True
                            self.assertEqual(os.waitstatus_to_exitcode(status), 0,
                                             output.decode(errors='replace'))
                            break
                    self.assertTrue(finished, output.decode(errors='replace'))
                    self.assertEqual(result_file.read_text(), str(self.home if cancel else self.target))
                finally:
                    if not finished:
                        os.killpg(child, 9)
                        os.waitpid(child, 0)
                    os.close(terminal)
