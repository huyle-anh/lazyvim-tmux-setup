# SPDX-License-Identifier: Apache-2.0
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import shlex
import signal
import subprocess
import tarfile
import tempfile
import time
import unittest
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('setup', REPO / 'scripts/setup.py')
setup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(setup)


class SetupTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='editor-setup-test-')
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.home = self.root / 'different user'
        self.home.mkdir()
        self.env = os.environ.copy()
        for key in tuple(self.env):
            if key.startswith(('XDG_', 'TMUX', 'NVIM')):
                self.env.pop(key)
        self.env.update(HOME=str(self.home), XDG_CONFIG_HOME=str(self.home / 'custom config'),
                        XDG_DATA_HOME=str(self.home / 'custom data'), XDG_STATE_HOME=str(self.home / 'custom state'))

    def install(self, *args, check=True):
        return subprocess.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', *args],
                              env=self.env, text=True, capture_output=True, check=check)

    def manifests(self):
        return sorted((self.home / 'custom state/lazyvim-tmux-setup/backups').glob('*/manifest.json'))

    def test_backup_idempotence_and_restore(self):
        nvim = self.home / 'custom config/nvim'
        nvim.mkdir(parents=True)
        (nvim / 'old.lua').write_text('old editor\n')
        bashrc = self.home / '.bashrc'
        bashrc.write_text('# personal aliases\nalias keepme=true\n')
        prompt = self.home / 'custom config/starship.toml'
        prompt.write_text('old prompt\n')
        full_prompt = self.home / 'custom config/starship-full.toml'
        full_prompt.write_text('old full prompt\n')
        prompt_selector = self.home / 'custom config/prompt-git.bash'
        prompt_selector.write_text('# old prompt selector\n')
        (self.home / '.tmux.conf').write_text('old tmux\n')
        claude = self.home / '.claude/CLAUDE.md'
        claude.parent.mkdir()
        claude.write_text('old claude rules\n')
        self.install('--skip-plugins')
        self.assertEqual(claude.read_bytes(), (REPO / 'config/claude/CLAUDE.md').read_bytes())
        self.assertEqual(len(self.manifests()), 1)
        self.assertFalse((nvim / 'old.lua').exists())
        self.assertTrue((nvim / 'lua/config/autocmds.lua').exists())
        self.assertNotIn('code_input_title', (nvim / 'lua/config/autocmds.lua').read_text())
        self.assertIn('alias keepme=true', bashrc.read_text())
        self.assertEqual(bashrc.read_text().count(setup.BEGIN), 1)
        self.assertEqual(prompt.read_bytes(), (REPO / 'config/starship.toml').read_bytes())
        completion = self.home / 'custom config/zoxide-completion.bash'
        self.assertEqual(completion.read_bytes(), (REPO / 'config/zoxide-completion.bash').read_bytes())
        for module in ('git_status', 'git_metrics'):
            self.assertIn(f'[{module}]\ndisabled = false', full_prompt.read_text())
        self.assertTrue((self.home / '.tmux.conf').is_symlink())
        self.assertIn(str(self.home), (self.home / 'custom config/tmux/lazyvim.conf').read_text())
        self.assertNotIn('/home/', (self.home / 'custom config/tmux/lazyvim.conf').read_text())
        self.install('--skip-plugins')
        self.assertEqual(len(self.manifests()), 1, 'Identical rerun must not create backups')
        subprocess.run([str(REPO / 'setup.sh'), '--restore', str(self.manifests()[0])],
                       env=self.env, capture_output=True, check=True)
        self.assertEqual((nvim / 'old.lua').read_text(), 'old editor\n')
        self.assertEqual(bashrc.read_text(), '# personal aliases\nalias keepme=true\n')
        self.assertFalse(completion.exists())
        self.assertEqual(prompt.read_text(), 'old prompt\n')
        self.assertEqual(full_prompt.read_text(), 'old full prompt\n')
        self.assertEqual(prompt_selector.read_text(), '# old prompt selector\n')
        self.assertEqual((self.home / '.tmux.conf').read_text(), 'old tmux\n')
        self.assertEqual(claude.read_text(), 'old claude rules\n')
        self.assertFalse((self.home / '.local/bin/lazyvim-tmux').exists())

    def test_failed_plugin_restore_rolls_back_configuration(self):
        nvim = self.home / 'custom config/nvim'
        nvim.mkdir(parents=True)
        (nvim / 'precious.lua').write_text('preserve this')
        fake = self.root / 'bin'
        fake.mkdir()
        executable = fake / 'nvim'
        executable.write_text('#!/bin/sh\nexit 47\n')
        executable.chmod(0o755)
        self.env['PATH'] = str(fake) + os.pathsep + self.env['PATH']
        result = self.install(check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('restoring replaced configuration', result.stderr)
        self.assertEqual((nvim / 'precious.lua').read_text(), 'preserve this')
        self.assertFalse((nvim / 'init.lua').exists())
        self.assertFalse((self.home / '.tmux.conf').exists())

    def test_termination_rolls_back_configuration(self):
        nvim = self.home / 'custom config/nvim'
        nvim.mkdir(parents=True)
        (nvim / 'precious.lua').write_text('preserve this')
        started = self.root / 'nvim-started'
        fake = self.root / 'bin'
        fake.mkdir()
        executable = fake / 'nvim'
        executable.write_text(f'#!/bin/sh\ntouch {shlex.quote(str(started))}\nexec sleep 30\n')
        executable.chmod(0o755)
        self.env['PATH'] = str(fake) + os.pathsep + self.env['PATH']
        for signum in (signal.SIGTERM, signal.SIGHUP):
            with self.subTest(signal=signum.name):
                started.unlink(missing_ok=True)
                process = subprocess.Popen([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools'],
                                           env=self.env, text=True, stdout=subprocess.PIPE,
                                           stderr=subprocess.PIPE)
                for _ in range(600):
                    if started.exists() or process.poll() is not None:
                        break
                    time.sleep(0.05)
                self.assertTrue(started.exists(), process.communicate()[1] if process.poll() is not None else '')
                process.send_signal(signum)
                _, stderr = process.communicate(timeout=30)
                self.assertNotEqual(process.returncode, 0)
                self.assertIn('restoring replaced configuration', stderr)
                self.assertEqual((nvim / 'precious.lua').read_text(), 'preserve this')
                self.assertFalse((nvim / 'init.lua').exists())
                self.assertFalse((self.home / '.tmux.conf').exists())

    def test_symlinked_bashrc_keeps_its_link(self):
        dotfiles = self.home / 'dotfiles'
        dotfiles.mkdir()
        (dotfiles / 'bashrc').write_text('# mine\n')
        bashrc = self.home / '.bashrc'
        bashrc.symlink_to(dotfiles / 'bashrc')
        self.install('--skip-plugins')
        self.assertTrue(bashrc.is_symlink())
        self.assertIn(setup.BEGIN, (dotfiles / 'bashrc').read_text())
        self.install('--restore', str(self.manifests()[-1]))
        self.assertTrue(bashrc.is_symlink())
        self.assertEqual((dotfiles / 'bashrc').read_text(), '# mine\n')

    def test_nested_shells_do_not_repeat_local_bin_in_path(self):
        self.install('--skip-plugins')
        local_bin = str(self.home / '.local/bin')
        result = subprocess.run(['bash', '-c', 'source ~/.bashrc; source ~/.bashrc; printf %s "$PATH"'],
                                env=dict(self.env, PATH='/venv/bin:' + local_bin + ':/usr/bin:/bin'),
                                text=True, capture_output=True, check=True)
        entries = result.stdout.split(':')
        self.assertEqual(entries.count(local_bin), 1, result.stdout)
        self.assertEqual(entries[0], '/venv/bin', result.stdout)

    def test_zero_exit_with_plugin_config_error_is_not_success(self):
        fake = self.root / 'bin'
        fake.mkdir()
        executable = fake / 'nvim'
        executable.write_text('#!/bin/sh\nprintf "Failed to run config for a plugin\\n"\nexit 0\n')
        executable.chmod(0o755)
        self.env['PATH'] = str(fake) + os.pathsep + self.env['PATH']
        result = self.install(check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('Plugin setup failed', result.stderr)
        self.assertFalse((self.home / 'custom config/nvim/init.lua').exists())

    def test_missing_dependency_report_rolls_back_configuration(self):
        fake = self.root / 'bin'
        fake.mkdir()
        executable = fake / 'nvim'
        executable.write_text('#!/bin/sh\nexit 0\n')
        executable.chmod(0o755)
        self.env['PATH'] = str(fake) + os.pathsep + self.env['PATH']
        result = self.install(check=False)
        self.assertNotEqual(result.returncode, 0)
        self.assertIn('dependency report is missing or invalid', result.stderr)
        self.assertFalse((self.home / 'custom config/nvim').exists())

    def test_plugin_timeout_rolls_back_and_preserves_log(self):
        bashrc = self.home / '.bashrc'
        bashrc.write_text('# original shell\n')
        with patch.dict(os.environ, self.env, clear=True), \
                patch('shutil.which', return_value='/fake/nvim'), \
                patch('subprocess.run', side_effect=subprocess.TimeoutExpired('nvim', 1800, output=b'partial log')):
            installer = setup.Installer()
            with self.assertRaisesRegex(RuntimeError, 'Plugin setup timed out'):
                installer.install(skip_tools=True)
            self.assertEqual((installer.state / 'last-plugin-restore.log').read_text(), 'partial log')
        self.assertEqual(bashrc.read_text(), '# original shell\n')
        self.assertFalse((self.home / 'custom config/nvim').exists())

    def test_unsupported_python_fails_before_installing(self):
        with patch.object(setup.sys, 'version_info', (3, 10)), \
                patch.object(setup.sys, 'argv', ['setup.py', '--check-args']):
            with self.assertRaisesRegex(RuntimeError, 'Python 3.12'):
                setup.main()
        for arguments in (['--skip-tools'], ['--doctor'], ['--restore', '/fake/manifest.json']):
            with self.subTest(arguments=arguments), patch.object(setup.sys, 'version_info', (3, 10)), \
                    patch.object(setup.sys, 'argv', ['setup.py', '--check-args', *arguments]):
                self.assertEqual(setup.main(), 0)

    def test_default_setup_requests_cmake_ninja_and_vim(self):
        fake = self.root / 'bin'
        fake.mkdir()
        log = self.root / 'apt.log'
        for name, content in {
            'python3': '#!/bin/sh\nexit 0\n',
            'sudo': '#!/bin/sh\nexec "$@"\n',
            'apt-get': '#!/bin/sh\nprintf "%s\\n" "$*" >> "$APT_TEST_LOG"\n',
        }.items():
            executable = fake / name
            executable.write_text(content)
            executable.chmod(0o755)
        env = dict(self.env, PATH=str(fake) + os.pathsep + self.env['PATH'], APT_TEST_LOG=str(log))
        subprocess.run([str(REPO / 'setup.sh')], env=env, check=True, capture_output=True)
        packages = log.read_text().splitlines()[-1].split()
        for package in ('cmake', 'ninja-build', 'vim', 'python3-venv', 'build-essential',
                        'ripgrep', 'fd-find', 'bat'):
            self.assertIn(package, packages)
        lock = json.loads((REPO / 'tools.lock.json').read_text())
        self.assertEqual(lock['fzf']['binaries'], ['fzf'])
        self.assertEqual(set(lock['fzf']['assets']), {'x86_64', 'aarch64'})
        self.assertEqual(lock['zoxide']['binaries'], ['zoxide'])
        self.assertEqual(set(lock['zoxide']['assets']), {'x86_64', 'aarch64'})
        self.assertEqual(lock['gh']['binaries'], ['gh'])
        self.assertEqual(set(lock['gh']['assets']), {'x86_64', 'aarch64'})

    def test_restore_and_doctor_forms_never_install_packages(self):
        fake = self.root / 'bin'
        fake.mkdir()
        log = self.root / 'apt.log'
        for name, content in {
            'sudo': '#!/bin/sh\nexec "$@"\n',
            'apt-get': '#!/bin/sh\nprintf "%s\\n" "$*" >> "$APT_TEST_LOG"\n',
        }.items():
            executable = fake / name
            executable.write_text(content)
            executable.chmod(0o755)
        env = dict(self.env, PATH=str(fake) + os.pathsep + self.env['PATH'], APT_TEST_LOG=str(log))
        for arguments in (['--restore=/missing/manifest.json'], ['--doc'], ['--no-sys']):
            with self.subTest(arguments=arguments):
                log.unlink(missing_ok=True)
                subprocess.run([str(REPO / 'setup.sh'), *arguments], env=env, capture_output=True)
                self.assertFalse(log.exists(), log.read_text() if log.exists() else '')

    def test_bad_download_digest_never_installs_asset(self):
        source = self.root / 'asset'
        source.write_bytes(b'not the expected binary')
        target = self.root / 'cache/asset'
        with self.assertRaisesRegex(RuntimeError, 'Checksum mismatch'):
            setup.fetch(source.as_uri(), target, '0' * 64)
        self.assertFalse(target.exists())
        self.assertFalse(target.with_suffix('.part').exists())
        setup.fetch(source.as_uri(), target, hashlib.sha256(source.read_bytes()).hexdigest())
        self.assertEqual(target.read_bytes(), source.read_bytes())

    def test_flat_tool_archive_and_link_are_restorable(self):
        binary = self.root / 'starship'
        binary.write_text('#!/bin/sh\nexit 0\n')
        binary.chmod(0o755)
        archive = self.root / 'starship.tar.gz'
        with tarfile.open(archive, 'w:gz') as output:
            output.add(binary, arcname='starship')
        fixture = self.root / 'fixture'
        fixture.mkdir()
        lock = {'starship': {'version': 'test', 'binaries': ['starship'], 'assets': {
            'x86_64': {'url': archive.as_uri(), 'sha256': hashlib.sha256(archive.read_bytes()).hexdigest(),
                       'directory': '.', 'bin_directory': '.'}}}}
        shell = self.root / 'ble.tar.xz'
        with tarfile.open(shell, 'w:xz') as output:
            for name in ('ble.sh', 'lib/core-complete.sh'):
                output.add(binary, arcname='ble-test/' + name)
        lock['blesh'] = {'version': 'test', 'url': shell.as_uri(),
                         'sha256': hashlib.sha256(shell.read_bytes()).hexdigest()}
        (fixture / 'tools.lock.json').write_text(json.dumps(lock))
        self.env['XDG_CACHE_HOME'] = str(self.root / 'cache')
        with patch.dict(os.environ, self.env, clear=True), patch.object(setup, 'REPO', fixture), \
                patch.object(setup.platform, 'machine', return_value='x86_64'):
            installer = setup.Installer()
            stage = self.root / 'stage'
            stage.mkdir()
            installer.tools(stage)
            installer.save()
            installed = self.home / '.local/bin/starship'
            self.assertTrue(installed.is_symlink())
            self.assertEqual(installed.read_bytes(), binary.read_bytes())
            self.assertTrue(os.access(installed, os.X_OK))
            self.assertTrue((installer.blesh / 'ble.sh').is_file())
            (installer.blesh / 'cache.d').mkdir()
            second = self.root / 'second-stage'
            second.mkdir()
            unchanged = setup.Installer()
            unchanged.tools(second)
            self.assertEqual(unchanged.changes, [])
            setup.restore(self.manifests()[0])
            self.assertFalse(installed.exists())
            self.assertFalse(installer.blesh.exists())


if __name__ == '__main__':
    unittest.main()
