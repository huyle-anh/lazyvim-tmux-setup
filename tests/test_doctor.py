# SPDX-License-Identifier: Apache-2.0
import contextlib
import importlib.util
import io
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import patch

REPO = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location('dependency_setup', REPO / 'scripts/setup.py')
setup = importlib.util.module_from_spec(spec)
spec.loader.exec_module(setup)


class DoctorTests(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix='setup-doctor-')
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.env = dict(os.environ, HOME=str(self.root), XDG_STATE_HOME=str(self.root / 'state'))
        self.receipt = self.root / 'mason-receipt.json'
        self.receipt.write_text(json.dumps({'links': {'bin': {'clangd': 'clangd'}}}))
        self.binary = self.root / 'clangd'
        self.binary.write_text('#!/bin/sh\nexit 0\n')
        self.binary.chmod(0o755)
        self.report = self.root / 'state/lazyvim-tmux-setup/dependencies.json'
        self.report.parent.mkdir(parents=True)
        self.report.write_text(json.dumps({'version': 1, 'packages': [
            {'name': 'clangd', 'receipt': str(self.receipt), 'binaries': [str(self.binary)]}],
            'parsers': [{'name': 'c', 'path': str(self.root / 'c.so')}]}))
        lock = json.loads((REPO / 'tools.lock.json').read_text())
        self.versions = {tool['binaries'][0]: tool['version']
                         for name, tool in lock.items() if name not in ('sources', 'blesh')}

    def doctor(self, missing=(), parser_failure=False):
        def which(command, **kwargs):
            if command in ('fd', *missing):
                return None
            return '/fake/' + command

        def run(args, **kwargs):
            if '-l' in args:
                self.assertIn('NONE', args)
                self.assertIn('check-parsers.lua', args[-1])
                return subprocess.CompletedProcess(args, 1 if parser_failure else 0,
                                                   'Parser ABI error' if parser_failure else 'Parser c: OK', '')
            return subprocess.CompletedProcess(args, 0, self.versions[Path(args[0]).name], '')

        output = io.StringIO()
        with patch.dict(os.environ, self.env, clear=True), patch('shutil.which', side_effect=which), \
                patch('subprocess.run', side_effect=run), contextlib.redirect_stdout(output):
            result = setup.doctor()
        return result, output.getvalue()

    def test_complete_dependencies_and_fdfind_fallback(self):
        status, output = self.doctor()
        self.assertEqual(status, 0)
        self.assertIn('fd/fdfind: /fake/fdfind', output)
        self.assertIn('Mason clangd: OK', output)

    def test_missing_cmake_is_failure(self):
        status, output = self.doctor(missing=('cmake',))
        self.assertEqual(status, 1)
        self.assertIn('cmake: MISSING', output)

    def test_missing_github_cli_is_failure(self):
        status, output = self.doctor(missing=('gh',))
        self.assertEqual(status, 1)
        self.assertIn('gh: MISSING', output)

    def test_missing_search_dependencies_are_failures(self):
        for missing in (('fzf',), ('zoxide',), ('bat', 'batcat')):
            with self.subTest(missing=missing):
                status, output = self.doctor(missing=missing)
                self.assertEqual(status, 1)
                self.assertIn('MISSING', output)

    def test_missing_dependency_report_is_failure(self):
        self.report.unlink()
        status, output = self.doctor()
        self.assertEqual(status, 1)
        self.assertIn('rerun setup without --skip-plugins', output)

    def test_dangling_mason_executable_is_failure(self):
        self.binary.unlink()
        status, output = self.doctor()
        self.assertEqual(status, 1)
        self.assertIn('Mason executable missing', output)

    def test_parser_abi_failure_is_reported(self):
        status, output = self.doctor(parser_failure=True)
        self.assertEqual(status, 1)
        self.assertIn('Parser ABI error', output)

    def test_malformed_report_is_failure(self):
        self.report.write_text('[]')
        status, output = self.doctor()
        self.assertEqual(status, 1)
        self.assertIn('Unsupported dependency report', output)
