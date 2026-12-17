#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Install the captured editor configuration with backups and rollback."""
import argparse
import datetime
import gzip
import hashlib
import json
import os
from pathlib import Path
import platform
import re
import shlex
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request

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


class Installer:
    def __init__(self):
        self.home = Path.home()
        self.config = Path(os.environ.get('XDG_CONFIG_HOME', self.home / '.config'))
        self.data = Path(os.environ.get('XDG_DATA_HOME', self.home / '.local/share'))
        self.state = Path(os.environ.get('XDG_STATE_HOME', self.home / '.local/state')) / 'lazyvim-tmux-setup'
        self.bin = self.home / '.local/bin'
        self.run = self.state / 'backups' / (datetime.datetime.now().strftime('%Y%m%d-%H%M%S-%f'))
        self.changes = []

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
        hook = '\n'.join([
            BEGIN,
            'export PATH="$HOME/.local/bin:$PATH"',
            'case "${TMUX-}" in',
            '  */lazyvim,*) source ' + shlex.quote(str(self.config / 'tmux/lazyvim-shell.bash')) + ' ;;',
            'esac',
            'source ' + shlex.quote(str(self.config / 'tmux/tmux-session-summary.bash')),
            'export STARSHIP_CONFIG=' + shlex.quote(str(self.config / 'starship.toml')),
            'case $- in',
            '  *i*) if command -v starship >/dev/null 2>&1; then',
            '         eval "$(starship init bash)"',
            '       fi ;;',
            'esac', END,
        ])
        bashrc = self.home / '.bashrc'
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

    def tools(self, stage):
        lock = json.loads((REPO / 'tools.lock.json').read_text())
        architecture = {'amd64': 'x86_64', 'arm64': 'aarch64'}.get(platform.machine(), platform.machine())
        if sys.platform != 'linux' or architecture not in ('x86_64', 'aarch64'):
            raise RuntimeError('Pinned binaries support Linux x86_64/aarch64; use --skip-tools with suitable tools installed.')
        cache = Path(os.environ.get('XDG_CACHE_HOME', self.home / '.cache')) / 'lazyvim-tmux-setup'
        for name, tool in lock.items():
            if name == 'sources':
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

    def install(self, skip_tools=False, skip_plugins=False):
        self.state.mkdir(parents=True, exist_ok=True)
        try:
            with tempfile.TemporaryDirectory(prefix='lazyvim-setup-') as directory:
                stage = Path(directory)
                main = self.prepare(stage)
                if not skip_tools:
                    self.tools(stage)
                self.replace(stage / 'nvim', self.config / 'nvim')
                self.replace(REPO / 'config/starship.toml', self.config / 'starship.toml')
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
                self.replace(stage / 'bashrc', self.home / '.bashrc')
                if not skip_plugins:
                    env = os.environ.copy()
                    env['PATH'] = str(self.bin) + os.pathsep + env.get('PATH', '')
                    executable = shutil.which('nvim', path=env['PATH'])
                    if not executable:
                        raise RuntimeError('nvim is missing; rerun without --skip-tools.')
                    result = subprocess.run([executable, '--headless', '+Lazy! restore', '-c',
                                             'lua dofile(' + json.dumps(str(REPO / 'scripts/finish-plugins.lua'), ensure_ascii=False) + ')', '+qa'],
                                            env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                            text=True)
                    output = re.sub(r'\x1b\[[0-9;]*[A-Za-z]', '', result.stdout)
                    log = self.state / 'last-plugin-restore.log'
                    log.write_text(output)
                    if result.returncode != 0 or re.search(r'Failed to run|Error in|Error detected|npm (?:ERR!|error)', output):
                        raise RuntimeError(f'Plugin setup failed; see {log}')
                    lock = json.loads((REPO / 'config/nvim/lazy-lock.json').read_text())
                    for name, expected in lock.items():
                        plugin = self.data / 'nvim/lazy' / name
                        actual = subprocess.check_output(['git', '-C', str(plugin), 'rev-parse', 'HEAD'], text=True).strip()
                        if actual != expected['commit']:
                            raise RuntimeError(f'Plugin revision mismatch: {name}; see {log}')
            self.save()
        except BaseException:
            print('Setup did not complete; restoring replaced configuration.', file=sys.stderr)
            self.rollback()
            raise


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
    failed = False
    for command in ('nvim', 'tmux', 'node', 'starship', 'git', 'rg', 'xclip', 'xauth', 'cc', 'make'):
        location = shutil.which(command)
        print(f'{command}: {location or "MISSING"}')
        failed |= location is None
    print('DISPLAY:', os.environ.get('DISPLAY', '<unset: clipboard over SSH requires ssh -Y>'))
    return int(failed)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--no-system-deps', action='store_true', help='Skip apt package installation (handled by setup.sh)')
    parser.add_argument('--skip-tools', action='store_true', help='Use existing tools, including Starship, instead of installing pinned binaries')
    parser.add_argument('--skip-plugins', action='store_true', help='Install configuration without downloading/restoring plugins')
    parser.add_argument('--restore', type=Path, metavar='MANIFEST', help='Restore configuration from a setup backup manifest')
    parser.add_argument('--doctor', action='store_true', help='Print dependency/clipboard diagnostics')
    parser.add_argument('--check-args', action='store_true', help=argparse.SUPPRESS)
    args = parser.parse_args()
    if args.check_args:
        return 0
    if args.restore:
        restore(args.restore)
    elif args.doctor:
        return doctor()
    else:
        installer = Installer()
        installer.install(args.skip_tools, args.skip_plugins)
        print('Setup complete.')
        print('Neovim configuration:', installer.config / 'nvim')
        print('Terminal launcher:', installer.bin / 'lazyvim-tmux')
        print('Activate the configuration in your current Bash shell:')
        print('  source ~/.bashrc')
        print('  hash -r')
        print('  nvim')
        print('Close existing Neovim instances first, or open a new Bash shell.')
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (RuntimeError, OSError, subprocess.CalledProcessError, tarfile.TarError) as error:
        sys.exit(str(error))
