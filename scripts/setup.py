#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Install the captured editor configuration with backups and rollback."""
import argparse
import datetime
import fcntl
import gzip
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import runpy
import shlex
import shutil
import signal
import subprocess
import sys
import tarfile
import tempfile
import threading
import urllib.request
import zipfile

REPO = Path(__file__).resolve().parents[1]
BEGIN = '# BEGIN lazyvim-tmux-setup'
END = '# END lazyvim-tmux-setup'


def remove(path):
    if path.is_symlink() or path.is_file():
        path.unlink()
    elif path.exists():
        shutil.rmtree(path)


def digest(path):
    if path.is_symlink():
        return 'link:' + os.readlink(path)
    if path.is_file():
        return hashlib.sha256(path.read_bytes()).hexdigest() + ':' + oct(path.stat().st_mode & 0o777)
    if path.is_dir():
        return [(str(item.relative_to(path)), digest(item))
                for item in sorted(path.rglob('*')) if not item.is_dir() or item.is_symlink()]
    return None


def tmux_quote(value):
    return '"' + str(value).replace('\\', '\\\\').replace('"', '\\"').replace('$', '\\$') + '"'


def fetch(url, target, expected):
    target.parent.mkdir(parents=True, exist_ok=True)
    if target.exists() and hashlib.sha256(target.read_bytes()).hexdigest() == expected:
        return
    temporary = target.with_suffix(target.suffix + '.part')
    try:
        request = urllib.request.Request(url, headers={'User-Agent': 'lazyvim-tmux-setup'})
        with urllib.request.urlopen(request, timeout=120) as response, temporary.open('wb') as output:
            shutil.copyfileobj(response, output)
        actual = hashlib.sha256(temporary.read_bytes()).hexdigest()
        if actual != expected:
            raise RuntimeError(f'Checksum mismatch for {url}: expected {expected}, got {actual}')
        temporary.replace(target)
    finally:
        temporary.unlink(missing_ok=True)


def extract(archive, destination):
    # data filtering allows the relative symlinks used by Node, rejecting traversal/device entries.
    with tarfile.open(archive) as source:
        source.extractall(destination, filter='data')


def dependency_report(path):
    report = json.loads(path.read_text())
    if (not isinstance(report, dict) or report.get('version') != 1
            or not isinstance(report.get('packages'), list) or not isinstance(report.get('parsers'), list)):
        raise ValueError('Unsupported dependency report')
    return report


class Installer:
    def __init__(self):
        self.home = Path.home()
        self.config = Path(os.environ.get('XDG_CONFIG_HOME', self.home / '.config'))
        self.data = Path(os.environ.get('XDG_DATA_HOME', self.home / '.local/share'))
        self.state = Path(os.environ.get('XDG_STATE_HOME', self.home / '.local/state')) / 'lazyvim-tmux-setup'
        self.bin = self.home / '.local/bin'
        self.run = self.state / 'backups' / (datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f'))
        self.changes = []
        self.blesh = self.data / 'lazyvim-tmux-setup/ble'

    def replace(self, source, target):
        if digest(source) == digest(target):
            return
        target.parent.mkdir(parents=True, exist_ok=True)
        backup = None
        if target.exists() or target.is_symlink():
            self.run.mkdir(parents=True, exist_ok=True)
            os.chmod(self.run, 0o700)
            backup = self.run / f'{len(self.changes):03d}-{target.name}'
            shutil.move(str(target), backup)
        self.changes.append({'target': str(target), 'backup': str(backup) if backup else None})
        if source.is_dir():
            shutil.copytree(source, target, symlinks=True)
        elif source.is_symlink():
            target.symlink_to(os.readlink(source))
        else:
            shutil.copy2(source, target)
        print('Installed:', target)

    def rollback(self):
        for change in reversed(self.changes):
            target = Path(change['target'])
            remove(target)
            if change['backup']:
                shutil.move(change['backup'], target)

    def save(self):
        if not self.changes:
            print('Configuration already matches; no new backup needed.')
            return
        self.run.mkdir(parents=True, exist_ok=True)
        os.chmod(self.run, 0o700)
        manifest = self.run / 'manifest.json'
        manifest.write_text(json.dumps({'home': str(self.home), 'changes': self.changes}, indent=2) + '\n')
        print('Backup/restore manifest:', manifest)

    def prepare(self, stage):
        shutil.copytree(REPO / 'config/nvim', stage / 'nvim')
        main = self.config / 'tmux/tmux.conf'
        inner = self.config / 'tmux/lazyvim.conf'
        helper = lambda name: self.bin / name
        tokens = {
            '@@TMUX_MAIN@@': tmux_quote(main),
            '@@TMUX_LOCAL@@': tmux_quote(self.config / 'tmux/tmux.conf.local'),
            '@@TMUX_INNER@@': tmux_quote(inner),
            '@@COPY_COMMAND@@': tmux_quote(shlex.quote(str(helper('lazyvim-copy-clipboard')))),
            '@@LAST_SESSION_COMMAND@@': tmux_quote(shlex.quote(str(helper('lazyvim-last-session'))) + ' #{q:client_name}'),
        }
        for source, name in [('lazyvim.conf.in', 'lazyvim.conf'), ('tmux.conf.local.in', 'tmux.conf.local')]:
            text = (REPO / 'templates' / source).read_text()
            for token, value in tokens.items():
                text = text.replace(token, value)
            if '@@' in text:
                raise RuntimeError(f'Unresolved template variable in {source}')
            (stage / name).write_text(text)
        # Keep both profiles based on the same theme and identity settings.
        full_prompt = (REPO / 'config/starship.toml').read_text()
        for module in ('git_status', 'git_metrics'):
            full_prompt = full_prompt.replace(f'[{module}]\ndisabled = true',
                                              f'[{module}]\ndisabled = false')
        (stage / 'starship-full.toml').write_text(full_prompt)
        hook = '\n'.join([
            BEGIN,
            'case ":$PATH:" in',
            '  *":$HOME/.local/bin:"*) ;;',
            '  *) export PATH="$HOME/.local/bin:$PATH" ;;',
            'esac',
            'case "${TMUX-}:${LAZYVIM_TMUX_TERMINAL-}" in',
            '  */lazyvim,*|*:1) source ' + shlex.quote(str(self.config / 'tmux/lazyvim-shell.bash')) + ' ;;',
            'esac',
            'source ' + shlex.quote(str(self.config / 'tmux/tmux-session-summary.bash')),
            'source ' + shlex.quote(str(self.config / 'prompt-git.bash')),
            'case $- in',
            '  *i*) if command -v starship >/dev/null 2>&1; then',
            '         eval "$(starship init bash)"',
            '       fi',
            '       if command -v zoxide >/dev/null 2>&1; then',
            '         eval "$(zoxide init bash)"',
            '         source ' + shlex.quote(str(self.config / 'zoxide-completion.bash')) +
            ' ' + shlex.quote(str(self.blesh / 'ble.sh')),
            '       fi ;;',
            'esac', END,
        ])
        bashrc = (self.home / '.bashrc').resolve()
        text = bashrc.read_text() if bashrc.exists() else ''
        if BEGIN in text:
            first, _, rest = text.partition(BEGIN)
            _, found, last = rest.partition(END)
            if not found:
                raise RuntimeError('Incomplete managed block in .bashrc; restore it before rerunning setup.')
            text = first + hook + last
        else:
            text = text.rstrip() + '\n\n' + hook + '\n'
        (stage / 'bashrc').write_text(text)
        if bashrc.exists():
            os.chmod(stage / 'bashrc', bashrc.stat().st_mode & 0o777)
        return main

    def install_blesh(self, tool, cache, stage):
        # ble.sh is sourced by Bash and uses the same archive on both architectures.
        marker = self.blesh / '.archive-sha256'
        required = ('ble.sh', 'lib/core-complete.sh')
        if (marker.is_file() and marker.read_text() == tool['sha256']
                and all((self.blesh / name).is_file() for name in required)):
            return
        unpack = stage / 'blesh'
        unpack.mkdir()
        source = unpack / ('ble-' + tool['version'])
        archive = cache / (source.name + '.tar.xz')
        fetch(tool['url'], archive, tool['sha256'])
        extract(archive, unpack)
        if not all((source / name).is_file() for name in required):
            raise RuntimeError('Missing ble.sh in shell integration archive')
        (source / marker.name).write_text(tool['sha256'])
        self.replace(source, self.blesh)

    def tools(self, stage):
        lock = json.loads((REPO / 'tools.lock.json').read_text())
        architecture = {'amd64': 'x86_64', 'arm64': 'aarch64'}.get(platform.machine(), platform.machine())
        if sys.platform != 'linux' or architecture not in ('x86_64', 'aarch64'):
            raise RuntimeError('Pinned binaries support Linux x86_64/aarch64; use --skip-tools with suitable tools installed.')
        cache = Path(os.environ.get('XDG_CACHE_HOME', self.home / '.cache')) / 'lazyvim-tmux-setup'
        for name, tool in lock.items():
            if name == 'sources':
                continue
            if name == 'blesh':
                self.install_blesh(tool, cache, stage)
                continue
            asset = tool['assets'][architecture]
            destination = self.data / 'lazyvim-tmux-setup/tools' / f'{name}-{tool["version"]}-{architecture}'
            binary_directory = Path(asset['directory']) / asset.get('bin_directory', 'bin')
            executable = destination / binary_directory / tool['binaries'][0]
            if not executable.exists():
                archive = cache / asset['url'].rsplit('/', 1)[-1]
                print('Fetching verified tool:', name, tool['version'], flush=True)
                fetch(asset['url'], archive, asset['sha256'])
                unpack = stage / name
                unpack.mkdir()
                if asset.get('format') == 'gzip':
                    binary = unpack / binary_directory / tool['binaries'][0]
                    binary.parent.mkdir(parents=True)
                    with gzip.open(archive, 'rb') as source, binary.open('wb') as target:
                        shutil.copyfileobj(source, target)
                    binary.chmod(0o755)
                else:
                    extract(archive, unpack)
                if not (unpack / binary_directory / executable.name).is_file():
                    raise RuntimeError(f'Tool archive lacks expected executable: {executable.name}')
                self.replace(unpack, destination)
            for binary in tool['binaries']:
                link = stage / ('link-' + binary)
                link.symlink_to(executable.parent / binary)
                self.replace(link, self.bin / binary)

    def install_slack(self, stage):
        url = ('https://files.pythonhosted.org/packages/ef/1f/'
               '32bcf088e535c1870b1a1f2e3b916129c66fdfe565a793316317241d41e5/'
               'slack_sdk-3.39.0-py2.py3-none-any.whl')
        cache = Path(os.environ.get('XDG_CACHE_HOME', self.home / '.cache')) / 'lazyvim-tmux-setup'
        wheel = cache / url.rsplit('/', 1)[-1]
        fetch(url, wheel, 'b1556b2f5b8b12b94e5ea3f56c4f2c7f04462e4e1013d325c5764ff118044fa8')
        # The pure Python wheel doubles as a zipapp with a deterministic entry point.
        shebang = b'#!/usr/bin/env python3\n'
        app = stage / 'lazyvim-slack'
        with app.open('wb') as output, wheel.open('rb') as source:
            output.write(shebang)
            shutil.copyfileobj(source, output)
        with zipfile.ZipFile(app, 'a') as archive:
            archive.writestr(zipfile.ZipInfo('__main__.py'), (REPO / 'scripts/slack_agent.py').read_bytes())
            archive.writestr(zipfile.ZipInfo('slack_cli.py'), (REPO / 'scripts/slack_cli.py').read_bytes())
        app.chmod(0o755)
        self.replace(app, self.bin / app.name)

        source = REPO / 'scripts/slack-connect.py'
        launcher = stage / 'slack-connect'
        launcher.write_bytes(shebang + source.read_bytes().split(b'\n', 1)[1])
        launcher.chmod(0o755)
        self.replace(launcher, self.bin / launcher.name)
        # The private configuration must survive upgrades and restores without entering backups.
        runpy.run_path(str(source))['init_config'](self.config / 'lazyvim-slack')

    def install(self, skip_tools=False, skip_plugins=False, slack=False):
        self.state.mkdir(parents=True, exist_ok=True)
        try:
            with tempfile.TemporaryDirectory(prefix='lazyvim-setup-') as directory:
                stage = Path(directory)
                main = self.prepare(stage)
                if not skip_tools:
                    self.tools(stage)
                self.replace(stage / 'nvim', self.config / 'nvim')
                self.replace(REPO / 'config/starship.toml', self.config / 'starship.toml')
                self.replace(stage / 'starship-full.toml', self.config / 'starship-full.toml')
                self.replace(REPO / 'config/prompt-git.bash', self.config / 'prompt-git.bash')
                self.replace(REPO / 'config/zoxide-completion.bash', self.config / 'zoxide-completion.bash')
                self.replace(REPO / 'config/claude/CLAUDE.md', self.home / '.claude/CLAUDE.md')
                vendor = stage / 'vendor'
                shutil.copytree(REPO / 'vendor/oh-my-tmux', vendor)
                vendor_target = self.data / 'lazyvim-tmux-setup/oh-my-tmux'
                self.replace(vendor, vendor_target)
                link = stage / 'main.conf'
                link.symlink_to(vendor_target / '.tmux.conf')
                self.replace(link, main)
                for name in ('lazyvim.conf', 'tmux.conf.local'):
                    self.replace(stage / name, self.config / 'tmux' / name)
                # Legacy files take precedence over XDG configuration in tmux.
                for legacy, target in (('.tmux.conf', main), ('.tmux.conf.local', self.config / 'tmux/tmux.conf.local')):
                    link = stage / legacy
                    link.symlink_to(target)
                    self.replace(link, self.home / legacy)
                self.replace(REPO / 'config/lazyvim-shell.bash', self.config / 'tmux/lazyvim-shell.bash')
                self.replace(REPO / 'config/tmux-session-summary.bash', self.config / 'tmux/tmux-session-summary.bash')
                for source in sorted((REPO / 'bin').iterdir()):
                    self.replace(source, self.bin / source.name)
                self.replace(stage / 'bashrc', (self.home / '.bashrc').resolve())
                if not skip_plugins:
                    env = os.environ.copy()
                    env['PATH'] = str(self.bin) + os.pathsep + env.get('PATH', '')
                    report = stage / 'dependencies.json'
                    env['LAZYVIM_SETUP_REPORT'] = str(report)
                    env['LAZYVIM_SETUP_LOCK'] = str(REPO / 'config/nvim/lazy-lock.json')
                    executable = shutil.which('nvim', path=env['PATH'])
                    if not executable:
                        raise RuntimeError('nvim is missing; rerun without --skip-tools.')
                    try:
                        result = subprocess.run([executable, '--headless', '+Lazy! restore', '-c',
                                                 'lua dofile(' + json.dumps(str(REPO / 'scripts/finish-plugins.lua'), ensure_ascii=False) + ')', '+qa'],
                                                env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                                text=True, timeout=1800)
                    except subprocess.TimeoutExpired as error:
                        output = error.stdout or ''
                        if isinstance(output, bytes):
                            output = output.decode(errors='replace')
                        log = self.state / 'last-plugin-restore.log'
                        log.write_text(output)
                        raise RuntimeError(f'Plugin setup timed out; see {log}') from error
                    output = re.sub(r'\x1b\[[0-9;]*[A-Za-z]', '', result.stdout)
                    log = self.state / 'last-plugin-restore.log'
                    log.write_text(output)
                    if result.returncode != 0 or re.search(r'Failed to run|Error in|Error detected|npm (?:ERR!|error)', output):
                        raise RuntimeError(f'Plugin setup failed; see {log}')
                    try:
                        installed_dependencies = dependency_report(report)
                    except (OSError, ValueError) as error:
                        raise RuntimeError(f'Plugin dependency report is missing or invalid; see {log}: {error}') from error
                    lock = json.loads((REPO / 'config/nvim/lazy-lock.json').read_text())
                    for name, expected in lock.items():
                        plugin = self.data / 'nvim/lazy' / name
                        actual = subprocess.check_output(['git', '-C', str(plugin), 'rev-parse', 'HEAD'], text=True).strip()
                        if actual != expected['commit']:
                            raise RuntimeError(f'Plugin revision mismatch: {name}; see {log}')
                    report.write_text(json.dumps(installed_dependencies, indent=2, sort_keys=True) + '\n')
                    self.replace(report, self.state / 'dependencies.json')
                if slack:
                    self.install_slack(stage)
            self.save()
        except BaseException:
            print('Setup did not complete; restoring replaced configuration.', file=sys.stderr)
            self.rollback()
            raise


def ensure_slack_stopped(lock):
    if not lock.is_file() or lock.is_symlink():
        return
    with lock.open('rb') as stream:
        try:
            fcntl.flock(stream, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise RuntimeError('Slack bridge is running. Stop it with Ctrl+C and retry --slack-remove.') from None


def slack_program(path):
    if path.is_symlink() or not path.is_file():
        return False
    if path.name.endswith('slack-connect'):
        with path.open('rb') as source:
            return b'launch the installed Slack bridge' in source.read(512)
    if path.name.endswith('lazyvim-slack') and zipfile.is_zipfile(path):
        with zipfile.ZipFile(path) as archive:
            return '__main__.py' in archive.namelist() and 'slack_sdk/__init__.py' in archive.namelist()
    return False


def remove_slack_backups(root, ours):
    if root.is_symlink() or not root.is_dir():
        return
    for run in sorted(root.iterdir()):
        if run.is_symlink() or not run.is_dir():
            continue
        for saved in run.glob('before-restore-*'):
            for path in saved.iterdir():
                if slack_program(path) or (path.name.endswith('-config.toml') and not path.is_symlink()
                                           and re.search(r'^\[slack\]', path.read_text(errors='replace'), re.M)):
                    path.unlink()
        manifest = run / 'manifest.json'
        try:
            data = json.loads(manifest.read_text())
            changes = [item for item in data['changes'] if not ours(Path(item['target']))]
            dropped = [item['backup'] for item in data['changes'] if ours(Path(item['target'])) and item['backup']]
        except (OSError, ValueError, KeyError, TypeError):
            continue
        for backup in map(Path, dropped):
            if backup.parent == run:
                remove(backup)
        if changes != data['changes']:
            data['changes'] = changes
            manifest.write_text(json.dumps(data, indent=2) + '\n')
        if not changes and [path.name for path in run.iterdir()] == ['manifest.json']:
            remove(run)


def remove_claude_sessions(listing):
    home = Path(os.getenv('CLAUDE_CONFIG_DIR', Path.home() / '.claude'))
    try:
        ids = set(listing.read_text().split())
    except OSError:
        return
    ids = {sid for sid in ids if re.fullmatch(r'[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}', sid)}
    for sid in ids:
        for path in [*home.glob(f'projects/*/{sid}.jsonl'), *home.glob(f'projects/*/{sid}'),
                     home / 'session-env' / sid, home / 'file-history' / sid]:
            remove(path)
    if ids:
        print(f'Removed {len(ids)} Claude sessions started by the Slack bridge.')


def remove_codex_sessions():
    home = Path(os.getenv('CODEX_HOME', Path.home() / '.codex'))
    ids = []
    for path in [*home.glob('sessions/**/rollout-*.jsonl'), *home.glob('archived_sessions/**/rollout-*.jsonl')]:
        with path.open(errors='replace') as source:
            header = source.readline()
        if '"slack_bridge"' not in header:
            continue
        try:
            meta = json.loads(header)['payload']
        except (ValueError, KeyError, TypeError):
            continue
        if meta.get('originator') == 'slack_bridge' and meta.get('id'):
            ids.append(meta['id'])
    if not ids:
        return
    codex = shutil.which('codex')
    if not codex:
        print(f'Kept {len(ids)} Codex sessions from the Slack bridge: codex is not on PATH.')
        return
    deleted = 0
    with subprocess.Popen([codex, 'app-server', '--stdio'], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                          stderr=subprocess.DEVNULL, text=True) as proc:
        timer = threading.Timer(60, proc.kill)
        timer.start()

        def call(number, method, params):
            proc.stdin.write(json.dumps({'id': number, 'method': method, 'params': params}) + '\n')
            proc.stdin.flush()
            for line in proc.stdout:
                reply = json.loads(line)
                if reply.get('id') == number:
                    return 'result' in reply
            raise EOFError

        try:
            call(0, 'initialize', {'clientInfo': {'name': 'lazyvim_setup', 'version': '1'}})
            proc.stdin.write(json.dumps({'method': 'initialized', 'params': {}}) + '\n')
            for number, sid in enumerate(ids, 1):
                deleted += call(number, 'thread/delete', {'threadId': sid})
        except (OSError, ValueError, EOFError):
            pass
        finally:
            timer.cancel()
            proc.kill()
    print(f'Removed {deleted} Codex sessions started by the Slack bridge.')
    if deleted < len(ids):
        print(f'Kept {len(ids) - deleted} Codex sessions. Rerun --slack-remove to retry.')


def remove_slack():
    installer = Installer()
    config = installer.config / 'lazyvim-slack'
    state = installer.state.parent / 'lazyvim-slack'
    cache = Path(os.getenv('XDG_CACHE_HOME', installer.home / '.cache')) / 'lazyvim-tmux-setup'
    if not all(path.is_absolute() for path in (config, state, cache)):
        raise RuntimeError('Use absolute XDG directories for --slack-remove.')
    app = installer.bin / 'lazyvim-slack'
    programs = (app, installer.bin / 'slack-connect')
    if not state.is_symlink():
        ensure_slack_stopped(state / 'bridge.lock')
        remove_claude_sessions(state / 'claude-sessions')
    remove_codex_sessions()
    remove_slack_backups(installer.state / 'backups', lambda target: target in programs
                         or target.is_relative_to(config) or target.is_relative_to(state))
    for directory in (config, state):
        remove(directory)
    for path in programs:
        if slack_program(path):
            path.unlink()
        elif path.exists() or path.is_symlink():
            print('Kept unrecognized file:', path)
    if not cache.is_symlink():
        for path in cache.glob('slack_sdk-*.whl*'):
            if re.fullmatch(r'slack_sdk-[^/]+\.whl(?:\.part)?', path.name) and not path.is_dir():
                path.unlink()
    print('Removed local Slack bridge, configuration and credentials.')
    print('Slack workspace apps and remote tokens are unchanged.')


def restore(manifest):
    data = json.loads(manifest.read_text())
    if Path(data['home']) != Path.home():
        raise RuntimeError('Restore must run as the user who created the backup.')
    changes = data['changes']
    # Validate before changing anything. A backup can be restored once.
    for item in changes:
        if item['backup'] and not (Path(item['backup']).exists() or Path(item['backup']).is_symlink()):
            raise RuntimeError('Backup missing or already restored: ' + item['backup'])
    saved = manifest.parent / ('before-restore-' + datetime.datetime.now().strftime('%H%M%S-%f'))
    saved.mkdir(mode=0o700)
    for index, item in enumerate(reversed(changes)):
        target = Path(item['target'])
        if target.exists() or target.is_symlink():
            shutil.move(str(target), saved / f'{index:03d}-{target.name}')
        if item['backup']:
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(item['backup'], target)
    print('Original configuration restored; replaced files saved in', saved)


def doctor():
    installer = Installer()
    env = os.environ.copy()
    env['PATH'] = str(installer.bin) + os.pathsep + env.get('PATH', '')
    failed = False
    commands = ('python3', 'nvim', 'tmux', 'node', 'npm', 'npx', 'tree-sitter', 'starship',
                'git', 'gh', 'curl', 'rg', 'xclip', 'xauth', 'cc', 'c++', 'make', 'cmake', 'ninja',
                'vim', 'fzf', 'zoxide', 'tar', 'gzip', 'xz', 'unzip', 'gettext')
    for command in commands:
        location = shutil.which(command, path=env['PATH'])
        print(f'{command}: {location or "MISSING"}')
        failed |= location is None
    finder = shutil.which('fd', path=env['PATH']) or shutil.which('fdfind', path=env['PATH'])
    print(f'fd/fdfind: {finder or "MISSING"}')
    failed |= finder is None
    preview = shutil.which('bat', path=env['PATH']) or shutil.which('batcat', path=env['PATH'])
    print(f'bat/batcat: {preview or "MISSING"}')
    failed |= preview is None
    lock = json.loads((REPO / 'tools.lock.json').read_text())
    for name, tool in lock.items():
        if name == 'sources':
            continue
        if name == 'blesh':
            available = (installer.blesh / 'ble.sh').is_file()
            print('ble.sh:', 'installed' if available else 'not installed (standard zoxide completion)')
            continue
        binary = shutil.which(tool['binaries'][0], path=env['PATH'])
        if not binary:
            continue
        try:
            result = subprocess.run([binary, '--version'], env=env, capture_output=True, text=True, timeout=15)
            output = result.stdout + result.stderr
            version = re.search(r'\d+\.\d+\.\d+', output)
            if result.returncode != 0 or not version:
                raise RuntimeError(output.strip() or 'version probe failed')
            print(f'{name} version: {version.group()} (pinned: {tool["version"]})')
            if version.group() != tool['version']:
                print(f'WARNING: {name} differs from the pinned version (--skip-tools may be in use).')
        except (OSError, RuntimeError, subprocess.TimeoutExpired) as error:
            print(f'{name}: FAILED: {error}')
            failed = True
    report_path = installer.state / 'dependencies.json'
    try:
        report = dependency_report(report_path)
        for package in report['packages']:
            receipt = Path(package['receipt'])
            if not receipt.is_file():
                raise ValueError(f'Mason receipt missing: {package["name"]}')
            installed_receipt = json.loads(receipt.read_text())
            links = installed_receipt.get('links', {}).get('bin', {})
            binaries = package['binaries']
            if not links or not binaries:
                raise ValueError(f'Mason package has no executable links: {package["name"]}')
            for binary in binaries:
                if not os.access(binary, os.X_OK):
                    raise ValueError(f'Mason executable missing: {binary}')
            print(f'Mason {package["name"]}: OK')
        executable = shutil.which('nvim', path=env['PATH'])
        if executable:
            env['LAZYVIM_SETUP_REPORT'] = str(report_path)
            result = subprocess.run([executable, '--headless', '-u', 'NONE', '-i', 'NONE', '-l',
                                     str(REPO / 'scripts/check-parsers.lua')], env=env,
                                    capture_output=True, text=True, timeout=30)
            print((result.stdout + result.stderr).strip())
            failed |= result.returncode != 0
    except (OSError, ValueError, KeyError, TypeError, subprocess.TimeoutExpired) as error:
        print(f'Dependencies: FAILED: {error}; rerun setup without --skip-plugins.')
        failed = True
    print('DISPLAY:', os.environ.get('DISPLAY', '<unset: clipboard over SSH requires ssh -Y>'))
    return int(failed)


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument('--no-system-deps', action='store_true', help='Skip apt package installation (handled by setup.sh)')
    parser.add_argument('--skip-tools', action='store_true', help='Use existing tools, including Starship, instead of installing pinned binaries')
    parser.add_argument('--skip-plugins', action='store_true', help='Install configuration without downloading/restoring plugins')
    parser.add_argument('--slack', action='store_true', help='Also install the optional Slack bridge for Codex and Claude Code')
    parser.add_argument('--slack-remove', action='store_true',
                        help='Permanently delete the stopped local Slack bridge, its configuration, tokens, backups and CLI sessions')
    parser.add_argument('--restore', type=Path, metavar='MANIFEST', help='Restore configuration from a setup backup manifest')
    parser.add_argument('--doctor', action='store_true', help='Print dependency/clipboard diagnostics')
    parser.add_argument('--check-args', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.slack_remove:
        if args.slack or args.restore or args.doctor:
            parser.error('--slack-remove cannot be combined with --slack, --restore or --doctor')
        if not args.check_args:
            remove_slack()
        return 0
    for signum in (signal.SIGHUP, signal.SIGTERM):
        signal.signal(signum, lambda signum, _: sys.exit(128 + signum))
    install_tools = not (args.skip_tools or args.restore or args.doctor)
    if install_tools and sys.version_info < (3, 12):
        raise RuntimeError('Installing pinned tools requires Python 3.12+. Use Ubuntu 24.04+ or --skip-tools with existing tools.')
    if args.check_args:
        return 0
    if args.restore:
        restore(args.restore)
    elif args.doctor:
        return doctor()
    else:
        installer = Installer()
        installer.install(args.skip_tools, args.skip_plugins, args.slack)
        if args.slack:
            print('Slack configuration:', installer.config / 'lazyvim-slack')
            print('Authorized Slack DMs use native host access. Run slack-connect for both agents, or slack-connect codex or slack-connect claude for one.')
        print('Setup complete.')
        print('Neovim configuration:', installer.config / 'nvim')
        print('Terminal launcher:', installer.bin / 'lazyvim-tmux')
        print('Activate the configuration in your current Bash shell:')
        print('  source ~/.bashrc')
        print('  hash -r')
        print('  nvim')
        print('Close existing Neovim instances first, or open a new Bash shell.')
        print('If the LazyVim tmux server is already running, reload its configuration:')
        print('  tmux -L lazyvim source-file ' + shlex.quote(str(installer.config / 'tmux/lazyvim.conf')))
        print('Rerunning setup updates files; an existing tmux server keeps its bindings until reloaded.')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (RuntimeError, OSError, subprocess.CalledProcessError, tarfile.TarError) as error:
        sys.exit(str(error))
