# SPDX-License-Identifier: Apache-2.0
import fcntl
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
import zipfile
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
            if key.startswith(('XDG_', 'TMUX', 'NVIM')) or key in ('CODEX_HOME', 'CLAUDE_CONFIG_DIR'):
                self.env.pop(key)
        self.env.update(HOME=str(self.home), XDG_CONFIG_HOME=str(self.home / 'custom config'),
                        XDG_DATA_HOME=str(self.home / 'custom data'), XDG_STATE_HOME=str(self.home / 'custom state'))

    def install(self, *args, check=True):
        return subprocess.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', *args],
                              env=self.env, text=True, capture_output=True, check=check)

    def manifests(self):
        return sorted((self.home / 'custom state/lazyvim-tmux-setup/backups').glob('*/manifest.json'))

    def test_slack_is_opt_in_and_restorable(self):
        app = self.home / '.local/bin/lazyvim-slack'
        launcher = app.with_name('slack-connect')
        config = self.home / 'custom config/lazyvim-slack/config.toml'
        tokens = config.with_name('.env')
        with patch.dict(os.environ, self.env, clear=True), patch.object(setup, 'fetch') as fetch:
            installer = setup.Installer()
            installer.install(skip_tools=True, skip_plugins=True)
            fetch.assert_not_called()
            self.assertFalse(app.exists())
            self.assertFalse(launcher.exists())
            self.assertFalse(config.parent.exists())

            def fake_wheel(url, path, checksum):
                path.parent.mkdir(parents=True, exist_ok=True)
                with zipfile.ZipFile(path, 'w') as archive:
                    archive.writestr(zipfile.ZipInfo('slack_sdk/__init__.py'), '')

            fetch.side_effect = fake_wheel
            setup.Installer().install(skip_tools=True, skip_plugins=True, slack=True)
            self.assertTrue(os.access(app, os.X_OK))
            self.assertTrue(os.access(launcher, os.X_OK))
            subprocess.run([str(launcher), '--help'], cwd=self.root, check=True, capture_output=True)
            self.assertIn('workspace_id = ""', config.read_text())
            self.assertIn('member_ids = []', config.read_text())
            self.assertNotIn('[projects.local]', config.read_text())
            self.assertIn('[codex]', config.read_text())
            self.assertIn('[claude]', config.read_text())
            self.assertFalse(tokens.exists())
            self.assertEqual(config.stat().st_mode & 0o777, 0o600)
            config.write_text('[codex]\napp_token = "xapp-test"')
            setup.Installer().install(skip_tools=True, skip_plugins=True, slack=True)
            self.assertEqual(len(self.manifests()), 2)
            with zipfile.ZipFile(app) as archive:
                self.assertEqual(archive.read('__main__.py'), (REPO / 'scripts/slack_agent.py').read_bytes())
                self.assertEqual(archive.read('slack_cli.py'), (REPO / 'scripts/slack_cli.py').read_bytes())
            self.install('--skip-plugins')
            self.assertTrue(app.exists())
            setup.restore(self.manifests()[-1])
            self.assertFalse(app.exists())
            self.assertFalse(launcher.exists())
            self.assertEqual(config.read_text(), '[codex]\napp_token = "xapp-test"')
            self.assertFalse(tokens.exists())

    def test_slack_remove_refuses_running_bridge_then_deletes_it(self):
        app = self.home / '.local/bin/lazyvim-slack'
        launcher = app.with_name('slack-connect')
        config = self.home / 'custom config/lazyvim-slack'
        state = self.home / 'custom state/lazyvim-slack'
        with patch.dict(os.environ, self.env, clear=True), patch.object(setup, 'fetch') as fetch:
            def fake_wheel(url, path, checksum):
                path.parent.mkdir(parents=True, exist_ok=True)
                with zipfile.ZipFile(path, 'w') as archive:
                    archive.writestr(zipfile.ZipInfo('slack_sdk/__init__.py'), '')
            fetch.side_effect = fake_wheel
            setup.Installer().install(skip_tools=True, skip_plugins=True, slack=True)
            wheel = fetch.call_args.args[1]
        manifest = self.manifests()[0]
        cache_other = wheel.with_name('other.tar.gz')
        cache_other.touch()
        state.mkdir(parents=True)
        with (state / 'bridge.lock').open('w') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            result = self.install('--slack-remove', check=False)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn('running', result.stderr)
            self.assertTrue(app.exists() and config.exists())
        self.install('--slack-remove')
        for path in (config, state, app, launcher, wheel):
            self.assertFalse(path.exists(), path)
        self.assertTrue(cache_other.exists())
        self.assertTrue((self.home / 'custom config/nvim/init.lua').exists())
        self.install('--restore', str(manifest))
        self.assertFalse((self.home / 'custom config/nvim/init.lua').exists())

    def test_slack_remove_rejects_conflicts_and_does_not_follow_links(self):
        config = self.home / 'custom config/lazyvim-slack'
        config.parent.mkdir()
        outside = self.root / 'personal'
        outside.mkdir()
        (outside / '.env').touch()
        config.symlink_to(outside)
        launcher = self.home / '.local/bin/slack-connect'
        launcher.parent.mkdir(parents=True)
        launcher.write_text('unrelated program')
        for other in ('--doctor', '--slack', '--restore=/missing'):
            self.assertNotEqual(self.install('--slack-remove', other, check=False).returncode, 0)
            self.assertTrue(config.is_symlink())
        self.install('--slack-remove')
        self.assertFalse(config.is_symlink())
        self.assertTrue((outside / '.env').exists())
        self.assertEqual(launcher.read_text(), 'unrelated program')
        self.assertFalse(self.manifests())

    def test_slack_remove_deletes_backups_and_bridge_sessions(self):
        bin_dir = self.home / '.local/bin'
        backups = self.home / 'custom state/lazyvim-tmux-setup/backups'
        run, mixed = backups / '1', backups / '2'
        saved = mixed / 'before-restore-1'
        saved.mkdir(parents=True)
        run.mkdir()
        app = run / '000-lazyvim-slack'
        with zipfile.ZipFile(app, 'w') as archive:
            archive.writestr('__main__.py', '')
            archive.writestr('slack_sdk/__init__.py', '')
        (run / '001-config.toml').write_text('[slack]\n')
        (run / 'manifest.json').write_text(json.dumps({'home': str(self.home), 'changes': [
            {'target': str(bin_dir / 'lazyvim-slack'), 'backup': str(app)},
            {'target': str(self.home / 'custom config/lazyvim-slack/config.toml'), 'backup': str(run / '001-config.toml')},
            {'target': str(bin_dir / 'slack-connect'), 'backup': None}]}))
        (mixed / '000-init.lua').write_text('old editor')
        (mixed / '001-slack-connect').write_text('x')
        (mixed / 'manifest.json').write_text(json.dumps({'home': str(self.home), 'changes': [
            {'target': str(self.home / 'custom config/nvim/init.lua'), 'backup': str(mixed / '000-init.lua')},
            {'target': str(bin_dir / 'slack-connect'), 'backup': str(mixed / '001-slack-connect')}]}))
        (saved / '000-lazyvim-slack').write_bytes(app.read_bytes())
        (saved / '001-config.toml').write_text('[slack]\nworkspace_id = "T1"\n')
        (saved / '002-starship.toml').write_text('format = "$all"\n')

        state = self.home / 'custom state/lazyvim-slack'
        state.mkdir(parents=True)
        bridge, other = '11111111-1111-4111-8111-111111111111', '22222222-2222-4222-8222-222222222222'
        (state / 'claude-sessions').write_text(f'{bridge}\n../escape\n{bridge}\n')
        project = self.home / '.claude/projects/-workspace'
        (project / bridge).mkdir(parents=True)
        for path in (project / f'{bridge}.jsonl', project / f'{other}.jsonl'):
            path.write_text('{}')
        (self.home / '.claude/session-env' / bridge).mkdir(parents=True)

        rollouts = self.home / '.codex/sessions/2026/12/31'
        rollouts.mkdir(parents=True)
        for name, origin in (('bridge', 'slack_bridge'), ('terminal', 'codex-tui')):
            (rollouts / f'rollout-{name}.jsonl').write_text(json.dumps(
                {'type': 'session_meta', 'payload': {'id': name, 'originator': origin}}) + '\n')
        fake = self.root / 'fake-bin'
        fake.mkdir()
        log = self.root / 'deleted'
        (fake / 'codex').write_text(f"""#!/usr/bin/env python3
import json, sys
for line in sys.stdin:
    m = json.loads(line)
    if m.get('method') == 'thread/delete':
        open({str(log)!r}, 'a').write(m['params']['threadId'] + '\\n')
    if 'id' in m:
        print(json.dumps({{'id': m['id'], 'result': {{}}}}), flush=True)
""")
        (fake / 'codex').chmod(0o755)
        self.env['PATH'] = f"{fake}:{self.env['PATH']}"

        result = self.install('--slack-remove')
        self.assertFalse(run.exists())
        self.assertEqual([c['target'] for c in json.loads((mixed / 'manifest.json').read_text())['changes']],
                         [str(self.home / 'custom config/nvim/init.lua')])
        self.assertEqual(sorted(p.name for p in mixed.iterdir()), ['000-init.lua', 'before-restore-1', 'manifest.json'])
        self.assertEqual([p.name for p in saved.iterdir()], ['002-starship.toml'])
        self.assertFalse((project / bridge).exists() or (project / f'{bridge}.jsonl').exists())
        self.assertFalse((self.home / '.claude/session-env' / bridge).exists())
        self.assertTrue((project / f'{other}.jsonl').exists())
        self.assertEqual(log.read_text(), 'bridge\n')
        self.assertIn('1 Codex', result.stdout)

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
        for arguments in (['--slack-remove', '--check-args'], ['--skip-tools'], ['--doctor'], ['--restore', '/fake/manifest.json']):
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
        self.assertNotIn('bubblewrap', packages)
        subprocess.run([str(REPO / 'setup.sh'), '--slack'], env=env, check=True, capture_output=True)
        self.assertNotIn('bubblewrap', log.read_text().splitlines()[-1].split())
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
        for arguments in (['--slack-remove'], ['--restore=/missing/manifest.json'], ['--doc'], ['--no-sys']):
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
