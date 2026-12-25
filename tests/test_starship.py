# SPDX-License-Identifier: Apache-2.0
"""Verify the prompt and Bash activation with a real Starship executable."""
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
STARSHIP = os.environ.get('STARSHIP_TEST_BINARY') or shutil.which('starship')


@unittest.skipUnless(os.environ.get('RUN_STARSHIP_TESTS') == '1' and STARSHIP,
                     'Set RUN_STARSHIP_TESTS=1 and optionally STARSHIP_TEST_BINARY')
class StarshipTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='starship-setup-')
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.home = self.root / 'different user'
        self.home.mkdir()
        self.env = {k: v for k, v in os.environ.items()
                    if not k.startswith(('XDG_', 'STARSHIP_', 'TMUX', 'NVIM', 'GIT_',
                                         'LAZYVIM_PROMPT_GIT'))}
        self.env.update(HOME=str(self.home), XDG_CONFIG_HOME=str(self.home / 'config with spaces'),
                        XDG_DATA_HOME=str(self.home / 'data'), XDG_STATE_HOME=str(self.home / 'state'),
                        XDG_CACHE_HOME=str(self.home / 'cache'), TERM='xterm-256color',
                        GIT_CONFIG_GLOBAL='/dev/null', GIT_CONFIG_NOSYSTEM='1')
        subprocess.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', '--skip-plugins'],
                       env=self.env, check=True, stdout=subprocess.DEVNULL)
        shutil.copy2(STARSHIP, self.home / '.local/bin/starship')
        self.env['PATH'] = str(self.home / '.local/bin') + os.pathsep + self.env.get('PATH', '')
        self.env['STARSHIP_CONFIG'] = str(self.home / 'config with spaces/starship.toml')
        self.env['STARSHIP_CACHE'] = str(self.home / 'cache/starship')

    def run_command(self, *args, **kwargs):
        return subprocess.run(args, env=self.env, text=True, capture_output=True, check=True, **kwargs)

    def test_real_prompt_git_exit_status_and_duration(self):
        work = self.root / 'project'
        self.run_command('git', 'init', '-q', '-b', 'main', str(work))
        (work / 'tracked.txt').write_text('keep\nold\n')
        self.run_command('git', '-C', str(work), 'add', 'tracked.txt')
        self.run_command('git', '-C', str(work), '-c', 'user.name=Prompt Test',
                         '-c', 'user.email=prompt@example.invalid', '-c', 'commit.gpgsign=false',
                         '-c', 'core.hooksPath=/dev/null', 'commit', '--allow-empty', '-qm', 'Prompt fixture')
        commit = self.run_command('git', '-C', str(work), 'rev-parse', 'HEAD').stdout.strip()[:7]
        (work / 'tracked.txt').write_text('keep\nnew\nextra\n')
        (work / 'new-file').write_text('untracked\n')
        fast = self.run_command('starship', 'prompt', '--status', '0', '--cmd-duration', '3000', cwd=work)
        self.assertEqual(fast.stderr, '')
        plain_fast = re.sub(r'\x1b\[[0-9;]*m', '', fast.stdout)
        for expected in ('main', '(' + commit + ')', ''):
            self.assertIn(expected, plain_fast)
        for omitted in ('took ', '3s', '?', '+2', '-1'):
            self.assertNotIn(omitted, plain_fast)
        timings = self.run_command('starship', 'timings', cwd=work)
        for module in ('git_status', 'git_metrics'):
            self.assertNotIn(module, timings.stdout + timings.stderr)
        merge_head = work / '.git/MERGE_HEAD'
        merge_head.write_text(self.run_command('git', '-C', str(work), 'rev-parse', 'HEAD').stdout)
        merging = self.run_command('starship', 'prompt', cwd=work)
        self.assertIn('MERGING', merging.stdout)
        merge_head.unlink()
        # Full mode retains the status and diff metrics of the original prompt.
        self.env['STARSHIP_CONFIG'] = str(self.home / 'config with spaces/starship-full.toml')
        success = self.run_command('starship', 'prompt', '--status', '0', '--cmd-duration', '3000', cwd=work)
        self.assertEqual(success.stderr, '')
        plain = re.sub(r'\x1b\[[0-9;]*m', '', success.stdout)
        self.assertIn('main', plain)
        self.assertIn('(' + commit + ')', plain)
        self.assertIn('?', plain)
        self.assertIn('', plain)
        self.assertNotIn('took ', plain)
        self.assertNotIn('3s', plain)
        self.assertIn('+2', plain)
        self.assertIn('-1', plain)
        self.assertEqual(plain.splitlines()[-1].strip(), '❯')
        self.assertIn('\x1b[1;32m❯', success.stdout)
        failure = self.run_command('starship', 'prompt', '--status', '1', cwd=work)
        self.assertEqual(failure.stderr, '')
        self.assertIn('\x1b[1;31m❯', failure.stdout)
        self.assertNotIn('3s', failure.stdout)
        self.run_command('git', '-C', str(work), 'add', 'tracked.txt')
        staged = self.run_command('starship', 'prompt', cwd=work)
        self.assertEqual(staged.stderr, '')
        self.assertIn('\x1b[1;32m+2', staged.stdout)
        self.assertIn('\x1b[1;31m-1', staged.stdout)
        self.run_command('git', '-C', str(work), 'checkout', '--detach', '-q')
        detached = self.run_command('starship', 'prompt', cwd=work)
        self.assertEqual(detached.stderr, '')
        self.assertIn(commit, detached.stdout)

    def test_bash_activation_and_repeated_source(self):
        command = '''
        test "$STARSHIP_SHELL" = bash || exit 1
        test "$STARSHIP_CONFIG" = "$XDG_CONFIG_HOME/starship.toml" || exit 2
        saved_prompt=$PROMPT_COMMAND
        source "$HOME/.bashrc"
        test "$PROMPT_COMMAND" = "$saved_prompt" || exit 3
        true
        eval "$PROMPT_COMMAND"
        printf 'PROMPT:%s\\n' "$PS1"
        '''
        result = self.run_command('bash', '--noprofile', '--rcfile', str(self.home / '.bashrc'), '-ic', command)
        self.assertIn('PROMPT:', result.stdout)
        self.assertIn('❯', result.stdout)
        # The noninteractive path must not install prompt hooks.
        result = self.run_command('bash', '--noprofile', '--norc', '-c',
                                  'source "$HOME/.bashrc"; test -z "${PROMPT_COMMAND-}"')
        self.assertEqual(result.returncode, 0)

    def test_prompt_modes_switch_and_persist_without_changing_hooks(self):
        result = self.run_command('bash', '--noprofile', '--rcfile', str(self.home / '.bashrc'), '-ic', '''
            test "$(prompt-git)" = fast || exit 1
            test "$STARSHIP_CONFIG" = "$XDG_CONFIG_HOME/starship.toml" || exit 2
            saved_prompt=$(declare -p PROMPT_COMMAND)
            prompt-git full || exit 3
            test "$STARSHIP_CONFIG" = "$XDG_CONFIG_HOME/starship-full.toml" || exit 4
            source "$HOME/.bashrc"
            test "$(prompt-git)" = full || exit 5
            test "$(declare -p PROMPT_COMMAND)" = "$saved_prompt" || exit 6
            bash --noprofile --rcfile "$HOME/.bashrc" -ic '
                test "$(prompt-git)" = full &&
                test "$STARSHIP_CONFIG" = "$XDG_CONFIG_HOME/starship-full.toml"
            ' || exit 7
            prompt-git fast || exit 8
            test "$STARSHIP_CONFIG" = "$XDG_CONFIG_HOME/starship.toml" || exit 9
            test "$(declare -p PROMPT_COMMAND)" = "$saved_prompt" || exit 10
            printf 'MODES_OK\n'
        ''')
        self.assertIn('MODES_OK', result.stdout)

    def test_invalid_prompt_mode_or_missing_config_keeps_selection(self):
        self.run_command('bash', '--noprofile', '--rcfile', str(self.home / '.bashrc'), '-ic', '''
            prompt-git invalid 2>/dev/null
            test "$?" = 2 || exit 1
            prompt-git full extra 2>/dev/null
            test "$?" = 2 || exit 2
            test "$(prompt-git)" = fast || exit 3
            mv "$XDG_CONFIG_HOME/starship-full.toml" "$XDG_CONFIG_HOME/saved-full.toml"
            prompt-git full 2>/dev/null
            test "$?" = 1 || exit 4
            test "$(prompt-git)" = fast || exit 5
            test "$STARSHIP_CONFIG" = "$XDG_CONFIG_HOME/starship.toml" || exit 6
        ''')

    def test_identity_tracks_tmux_and_hides_tools_locally_and_over_ssh(self):
        work = self.root / 'python-project'
        work.mkdir()
        for name, contents in {
            'main.py': 'print("hello")\n',
            'CMakeLists.txt': 'cmake_minimum_required(VERSION 3.20)\n',
            'main.c': 'int main(void) { return 0; }\n',
            'package.json': '{"name":"prompt-test","version":"1.0.0"}\n',
            'Cargo.toml': '[package]\nname = "prompt-test"\nversion = "1.0.0"\n',
            'main.lua': 'print("hello")\n',
        }.items():
            (work / name).write_text(contents)
        self.env['VIRTUAL_ENV'] = str(self.root / 'python-test-env')
        for ssh in (False, True):
            for inner in (False, True):
                with self.subTest(ssh=ssh, tmux=inner):
                    self.env.pop('SSH_CONNECTION', None)
                    self.env.pop('SSH_CLIENT', None)
                    self.env.pop('TMUX', None)
                    if ssh:
                        self.env['SSH_CONNECTION'] = '127.0.0.1 12345 127.0.0.1 22'
                    if inner:
                        self.env['TMUX'] = '/tmp/prompt-test-socket,123,0'
                    result = self.run_command('starship', 'prompt', cwd=work)
                    self.assertEqual(result.stderr, '')
                    plain = re.sub(r'\x1b\[[0-9;]*m', '', result.stdout)
                    if inner:
                        self.assertTrue(plain.lstrip().startswith(' HuyLe | '), plain)
                        self.assertNotIn(os.uname().nodename, plain)
                    else:
                        self.assertNotIn(' HuyLe |', plain)
                        hostname = os.uname().nodename.split('.', 1)[0]
                        self.assertIn('@' + hostname + ' |', plain)
                    self.assertNotIn('', plain)
                    self.assertNotIn('via ', plain)
                    for icon in ('', '', '', '', '󱘗', ''):
                        self.assertNotIn(icon, plain)
                    self.assertNotIn('python-test-env', plain)
