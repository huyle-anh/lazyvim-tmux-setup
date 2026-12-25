# SPDX-License-Identifier: Apache-2.0
"""Exercise pinned Octo/Diffview integrations with isolated plugins and a local gh fixture."""
import io
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
PLUGINS = Path(os.environ.get('OCTO_TEST_PLUGIN_DIR',
               Path(os.environ.get('XDG_DATA_HOME', Path.home() / '.local/share')) / 'nvim/lazy'))


@unittest.skipUnless(os.environ.get('RUN_OCTO_TESTS') == '1' and shutil.which('nvim'),
                     'Set RUN_OCTO_TESTS=1 after installing the pinned plugins')
class OctoTests(unittest.TestCase):
    def test_lazy_loading_pr_picker_and_review_diff(self):
        with tempfile.TemporaryDirectory(prefix='octo-integration-') as directory:
            root = Path(directory)
            home = root / 'different user'
            home.mkdir()
            env = {k: v for k, v in os.environ.items()
                   if not k.startswith(('XDG_', 'NVIM', 'TMUX', 'GH_', 'GITHUB_', 'GIT_', 'LAZYVIM_SETUP_'))}
            env.update(HOME=str(home), XDG_CONFIG_HOME=str(home / 'config with spaces'),
                       XDG_DATA_HOME=str(home / 'data'), XDG_STATE_HOME=str(home / 'state'),
                       XDG_CACHE_HOME=str(home / 'cache'), GH_CONFIG_DIR=str(home / 'gh'),
                       GIT_CONFIG_GLOBAL='/dev/null', GIT_CONFIG_NOSYSTEM='1',
                       NVIM_LOG_FILE=str(root / 'nvim.log'), OCTO_TEST_REPO=str(REPO),
                       OCTO_TEST_LOG=str(root / 'gh-requests.jsonl'), TERM='xterm-256color')
            subprocess.run([str(REPO / 'setup.sh'), '--no-system-deps', '--skip-tools', '--skip-plugins'],
                           env=env, check=True, capture_output=True)
            # Archives avoid modifying the working user's plugin repositories or caches.
            lock = json.loads((REPO / 'config/nvim/lazy-lock.json').read_text())
            for name, pin in lock.items():
                plugin = PLUGINS / name
                archive = subprocess.run(['git', '-C', str(plugin), 'archive', pin['commit']],
                                         capture_output=True, check=True).stdout
                target = home / 'data/nvim/lazy' / name
                target.mkdir(parents=True)
                with tarfile.open(fileobj=io.BytesIO(archive)) as source:
                    members = [item for item in source.getmembers()
                               if not (item.issym() and item.name.startswith('.github/'))]
                    source.extractall(target, members=members, filter='data')
            binary = home / '.local/bin/gh'
            binary.write_text('#!' + sys.executable + '\n' + (REPO / 'tests/octo-gh.py').read_text())
            binary.chmod(0o755)
            env['PATH'] = str(binary.parent) + os.pathsep + env['PATH']
            env['LAZYVIM_SETUP_LOCK'] = str(REPO / 'config/nvim/lazy-lock.json')
            output = ''
            scripts = ['octo.lua', 'octo-errors.lua', 'diffview.lua', 'diffview-request.lua', 'octo-pagination.lua',
                       'call-hierarchy.lua', 'callgraph-loading.lua']
            clangd = PLUGINS.parent / 'mason/bin/clangd'
            if clangd.is_file():
                fixture = root / 'callgraph macros'
                fixture.mkdir()
                env.update(CALLGRAPH_FIXTURE=str(fixture), CALLGRAPH_TEST_ROOT=str(REPO),
                           CALLGRAPH_CLANGD=str(clangd), CALLGRAPH_SNACKS='1')
                scripts.append('callgraph-macros.lua')
            for script in scripts:
                with self.subTest(script=script):
                    try:
                        result = subprocess.run(['nvim', '--headless', '-i', 'NONE', '-n', '-c',
                                                 'luafile ' + str(REPO / 'tests' / script)],
                                                cwd=root, env=env, capture_output=True, text=True, timeout=30)
                    except subprocess.TimeoutExpired as error:
                        partial = (error.stdout or b'') + (error.stderr or b'')
                        self.fail('Octo integration timed out:\n' + partial.decode(errors='replace')[-6000:])
                    output += result.stdout + result.stderr
                    self.assertEqual(result.returncode, 0, output[-6000:])
            self.assertIn('PASS: Issue creation handles missing, null, empty and existing templates', output)
            self.assertIn('PASS: repository with zero Issues creates Issue #1 and opens its editor', output)
            self.assertIn('PASS: inaccessible repositories report GitHub errors and stop Issue creation', output)
            self.assertIn('PASS: Octo lazy loading, Snacks PR picker and review diff', output)
            self.assertIn('PASS: PR list uses local login with auth fallback for tokens and dynamic environments', output)
            self.assertIn('PASS: Diffview lazy loading, working-tree/branch diffs and file history', output)
            self.assertIn('PASS: compare PR and MR refs without changing the checkout', output)
            self.assertIn('PASS: Octo pagination, visible progress, GitHub search, retry and cancellation', output)
            self.assertIn('PASS: incoming/outgoing calls finish with delayed and empty LSP results', output)
            self.assertIn('PASS: native call graph loads on demand without image plugins', output)
            if clangd.is_file():
                self.assertIn('PASS: LazyVim gai/gao navigate to real macro call sites and callee definitions', output)
                self.assertIn('PASS: configured Follow resumes after command-line mode with real clangd', output)
            requests = [json.loads(line) for line in (root / 'gh-requests.jsonl').read_text().splitlines()]
            self.assertTrue(any('graphql' in args for args in requests))
            mutations = [args for args in requests if any('query=mutation' in arg for arg in args)]
            self.assertEqual(len(mutations), 1, mutations)
            self.assertIn('input[repositoryId]=R_zero_issues_fixture', mutations[0])
            issue = json.loads((root / 'created-issue.json').read_text())
            self.assertEqual(issue['number'], 1)
            self.assertEqual(issue['title'], 'First issue fixture')
