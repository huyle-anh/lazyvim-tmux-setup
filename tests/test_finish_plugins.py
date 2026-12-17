# SPDX-License-Identifier: Apache-2.0
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('nvim'), 'Neovim is required for Lua dependency checks')
class FinishPluginsTests(unittest.TestCase):
    def test_install_inventory_and_failure_propagation(self):
        with tempfile.TemporaryDirectory(prefix='finish-plugins-') as directory:
            for case in ('success', 'failed-lsp', 'missing-link', 'failed-parser-install',
                         'missing-parser', 'bad-parser-abi'):
                with self.subTest(case=case):
                    env = dict(os.environ, APPIMAGE_EXTRACT_AND_RUN='1',
                               NVIM_LOG_FILE=str(Path(directory) / 'nvim.log'),
                               DEPENDENCY_TEST_ROOT=str(REPO), DEPENDENCY_TEST_CASE=case)
                    result = subprocess.run(['nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-l',
                                             str(REPO / 'tests/finish-plugins.lua')], env=env,
                                            capture_output=True, text=True, timeout=10)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    self.assertIn('PASS: ' + case, result.stdout + result.stderr)

    def test_bootstrap_pins_survive_incremental_imports(self):
        with tempfile.TemporaryDirectory(prefix='lazy-bootstrap-') as directory:
            env = dict(os.environ, APPIMAGE_EXTRACT_AND_RUN='1',
                       NVIM_LOG_FILE=str(Path(directory) / 'nvim.log'), DEPENDENCY_TEST_ROOT=str(REPO))
            result = subprocess.run(['nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-l',
                                     str(REPO / 'tests/lazy-bootstrap.lua')], env=env,
                                    capture_output=True, text=True, timeout=10)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('PASS:', result.stdout + result.stderr)
