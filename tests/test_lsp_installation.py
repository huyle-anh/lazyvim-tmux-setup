# SPDX-License-Identifier: Apache-2.0
"""Start the configured language servers after a full installation."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]


@unittest.skipUnless(os.environ.get('RUN_LSP_TESTS') == '1' and shutil.which('nvim'),
                     'Set RUN_LSP_TESTS=1 after full setup to test installed language servers')
class LspInstallationTests(unittest.TestCase):
    def test_configured_language_servers_initialize(self):
        with tempfile.TemporaryDirectory(prefix='installed-lsp-') as directory:
            root = Path(directory)
            files = {
                'main.c': 'int main(void) { return 0; }\n',
                'CMakeLists.txt': 'cmake_minimum_required(VERSION 3.20)\nproject(smoke C)\n',
                'package.json': '{"name":"smoke","version":"1.0.0"}\n',
                'init.lua': 'local answer = 42\n', 'README.md': '# Smoke\n',
                'config.toml': 'enabled = true\n', '.luarc.json': '{}\n',
            }
            for name, contents in files.items():
                (root / name).write_text(contents)
            subprocess.run(['git', 'init', '-q', str(root)], check=True, capture_output=True)
            env = dict(os.environ, APPIMAGE_EXTRACT_AND_RUN='1', LSP_SMOKE_ROOT=str(root),
                       LAZYVIM_SETUP_LOCK=str(REPO / 'config/nvim/lazy-lock.json'),
                       NVIM_LOG_FILE=str(root / 'nvim.log'))
            result = subprocess.run(['nvim', '--headless', '-i', 'NONE', '-c',
                                     'luafile ' + str(REPO / 'tests/lsp-smoke.lua')],
                                    env=env, cwd=root, capture_output=True, text=True, timeout=120)
            output = result.stdout + result.stderr
            self.assertEqual(result.returncode, 0, output[-4000:])
            for server in ('clangd', 'neocmake', 'jsonls', 'lua_ls', 'marksman', 'taplo'):
                self.assertIn('LSP ' + server + ': initialized', output)
