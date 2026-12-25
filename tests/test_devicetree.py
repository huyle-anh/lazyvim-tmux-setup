# SPDX-License-Identifier: Apache-2.0
"""Navigate temporary Zephyr sources/builds with real Neovim, rg and discovery."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]


@unittest.skipUnless(shutil.which('nvim') and shutil.which('rg'), 'Neovim and ripgrep are required')
class DevicetreeTests(unittest.TestCase):
    def run_case(self, case):
        with tempfile.TemporaryDirectory(prefix='devicetree-test-') as directory:
            root = Path(directory)
            env = {k: v for k, v in os.environ.items()
                   if not k.startswith(('XDG_', 'NVIM', 'TMUX', 'ZEPHYR_BASE'))}
            env.update(HOME=str(root), XDG_CACHE_HOME=str(root / 'cache'),
                       NVIM_LOG_FILE=str(root / 'nvim.log'), DTS_TEST_ROOT=str(root),
                       DTS_TEST_REPO=str(REPO), DTS_TEST_CASE=case)
            result = subprocess.run(['nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l',
                                     str(REPO / 'tests/devicetree.lua')], env=env,
                                    capture_output=True, text=True, timeout=20)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('PASS: ' + case, result.stdout + result.stderr)

    def test_build_selector_switches_only_project_symlinks(self):
        self.run_case('selector')

    def test_generated_macros_and_multiline_expressions(self):
        self.run_case('generated')

    def test_startup_does_not_load_module_or_scan_files(self):
        self.run_case('startup')

    def test_cache_rebuild_unsaved_buffers_and_project_isolation(self):
        self.run_case('cache')

    def test_discovery_remembers_build_refreshes_and_finds_new_builds(self):
        self.run_case('discovery')

    def test_source_candidates_without_build_data(self):
        self.run_case('source')

    def test_async_requests_do_not_jump_after_context_changes(self):
        self.run_case('stale')
