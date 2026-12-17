# SPDX-License-Identifier: Apache-2.0
"""Search real files with rg; a deterministic picker records editor arguments."""
import base64
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import shlex
import shutil
import subprocess
import struct
import tempfile
import termios
import time
import unittest

REPO = Path(__file__).resolve().parents[1]
HELPER = REPO / 'bin/lazyvim-find'


@unittest.skipUnless(shutil.which('rg'), 'ripgrep is required')
class FindTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='terminal-search-')
        self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.bin = self.root / 'tools'
        self.bin.mkdir()
        self.work = self.root / 'work'
        self.work.mkdir()
        subprocess.run(['git', 'init', '-q', str(self.work)], check=True)
        self.filename = "board's driver: 測試.c"
        (self.work / self.filename).write_text('first line\nuart_init();\nthird line\n')
        (self.work / '.gitignore').write_text('build/\n')
        (self.work / 'build').mkdir()
        (self.work / 'build/generated.c').write_text('uart_init();\n')
        (self.work / '.hidden.c').write_text('uart_init();\n')
        self.log = self.root / 'editor.json'
        self.env = dict(os.environ, PATH=str(self.bin) + os.pathsep + os.environ['PATH'],
                        FIND_LOG=str(self.log), NVIM='parent-neovim', VIMRUNTIME='parent-runtime')
        self.env.pop('LAZYVIM_FIND_EDITOR', None)
        self.script('bat', 'import sys\n')
        editor = ('import os, sys, json\n'
                  'open(os.environ["FIND_LOG"], "w").write(json.dumps('
                  '{"editor":os.path.basename(sys.argv[0]), "args":sys.argv[1:], "cwd":os.getcwd(), '
                  '"NVIM":os.getenv("NVIM"), "VIMRUNTIME":os.getenv("VIMRUNTIME")}))\n')
        self.script('nvim', editor)
        self.script('vim', editor)
        self.script('fzf', 'import os, sys\n'
                    'if os.getenv("FIND_CANCEL"): sys.exit(130)\n'
                    'data = sys.stdin.buffer.read()\n'
                    'rows = data.splitlines()\n'
                    'if not rows: sys.exit(1)\n'
                    'sys.stdout.buffer.write(rows[0] + b"\\n")\n')

    def script(self, name, code):
        path = self.bin / name
        path.write_text('#!' + shutil.which('python3') + '\n' + code)
        path.chmod(0o755)

    def run_helper(self, *args, check=True):
        return subprocess.run([str(HELPER), *args], cwd=self.work, env=self.env,
                              capture_output=True, text=True, check=check)

    def test_search_literal_case_and_ignored_files(self):
        for query in ('uart_init()', 'UART_INIT'):
            result = self.run_helper('--search', query)
            rows = result.stdout.splitlines()
            self.assertEqual(len(rows), 1 if query.islower() else 0)
            if rows:
                path, line = json.loads(base64.urlsafe_b64decode(rows[0].split('\t')[0]))
                self.assertEqual(Path(path).name, self.filename)
                self.assertEqual(line, 2)

    def test_files_keep_special_names_and_ignore_build(self):
        rows = self.run_helper('--files').stdout.splitlines()
        names = [json.loads(base64.urlsafe_b64decode(row.split('\t')[0]))[0] for row in rows]
        self.assertEqual([Path(name).name for name in names], [self.filename])

    def test_selection_opens_correct_line_in_isolated_editor(self):
        self.run_helper('fs', 'uart_init')
        result = json.loads(self.log.read_text())
        self.assertEqual(result['editor'], 'nvim')
        self.assertEqual(result['args'], ['+2', '--', './' + self.filename])
        self.assertIsNone(result['NVIM'])
        self.assertIsNone(result['VIMRUNTIME'])

    def test_file_selection_and_editor_override(self):
        self.env['LAZYVIM_FIND_EDITOR'] = shlex.quote(str(self.bin / 'vim')) + ' -N'
        subprocess.run([str(REPO / 'bin/ff')], cwd=self.work, env=self.env,
                       check=True, capture_output=True)
        result = json.loads(self.log.read_text())
        self.assertEqual(result['editor'], 'vim')
        args = result['args']
        self.assertEqual(args[:3], ['-N', '+1', '--'])
        self.assertEqual(Path(args[3]).name, self.filename)

    def test_cancel_empty_and_no_match_never_open_editor(self):
        self.run_helper('fs', 'not present')
        self.run_helper('fs')
        self.env['FIND_CANCEL'] = '1'
        self.run_helper('ff')
        self.assertFalse(self.log.exists())

    def test_query_cannot_execute_shell_code(self):
        self.run_helper('fs', "'; touch SHOULD_NOT_EXIST; #")
        self.assertFalse((self.work / 'SHOULD_NOT_EXIST').exists())

    def test_whole_words_keep_smart_case_and_underscore_boundaries(self):
        (self.work / 'symbols.c').write_text(
            'uart_init();\nmy_uart_init();\nuart_init_internal();\nUART_INIT();\n')
        for query, flags, expected in (('uart_init', [], [1, 4]), ('UART_INIT', [], [4]),
                                       ('UART_Init', ['--ignore-case'], [1, 4])):
            result = self.run_helper('--search', query, '--word', *flags)
            matches = [json.loads(base64.urlsafe_b64decode(row.split('\t')[0]))
                       for row in result.stdout.splitlines()]
            lines = sorted(line for path, line in matches if Path(path).name == 'symbols.c')
            self.assertEqual(lines, expected)

    def test_directory_scope_handles_spaces_and_shell_characters(self):
        name = "driver's sources: 測試"
        scope = self.work / name
        scope.mkdir()
        (scope / 'scoped.c').write_text('my_uart_init();\nuart_init();\n')
        for mode, args, line in (('ff', ['scoped', name], '+1'),
                                 ('fs', ['-w', 'uart_init', name], '+2'),
                                 ('fs', ['-w', '-d', str(scope), 'uart_init'], '+2'),
                                 ('fs', ['-i', 'UART_Init', name], '+1'),
                                 ('fs', ['-iw', 'UART_Init', name], '+2')):
            with self.subTest(mode=mode, args=args):
                self.run_helper(mode, *args)
                result = json.loads(self.log.read_text())
                self.assertEqual(Path(result['args'][-1]).name, 'scoped.c')
                self.assertEqual(result['args'][0], line)
                self.assertEqual(result['cwd'], str(scope))

    def test_invalid_directory_fails_without_opening_picker(self):
        for args in (('fs', 'uart', 'missing-directory'), ('ff', '-d', self.filename)):
            result = self.run_helper(*args, check=False)
            self.assertEqual(result.returncode, 2)
            self.assertIn('not a directory', result.stderr)
        self.assertFalse(self.log.exists())

    @unittest.skipUnless(shutil.which('bat') or shutil.which('batcat'), 'bat is required')
    def test_real_bat_preview_handles_special_filename(self):
        (self.bin / 'bat').unlink()
        token = base64.urlsafe_b64encode(json.dumps([self.filename, 2]).encode()).decode()
        result = self.run_helper('--preview', token)
        self.assertIn('uart_init', result.stdout)

    @unittest.skipUnless(shutil.which('fzf'), 'fzf is required for the PTY smoke test')
    def test_real_fzf_live_search_and_file_selection(self):
        (self.bin / 'fzf').unlink()
        directory = "driver's sources: 測試"
        cases = [('ff', [], '+1', self.filename), ('fs', [], '+2', self.filename),
                 ('fs', ['-iw', '-d', directory], '+3', 'scoped.c')]
        for mode, arguments, line, filename in cases:
            with self.subTest(mode=mode, arguments=arguments):
                self.log.unlink(missing_ok=True)
                if arguments:
                    (self.work / directory).mkdir()
                    (self.work / directory / 'scoped.c').write_text(
                        'my_uart_init();\nuart_init_internal();\nuart_init();\n')
                env = dict(self.env, TERM='xterm-256color')
                child, terminal = pty.fork()
                if child == 0:
                    fcntl.ioctl(1, termios.TIOCSWINSZ, struct.pack('HHHH', 32, 160, 0, 0))
                    os.chdir(self.work)
                    os.execve(str(REPO / 'bin' / mode), [mode, *arguments], env)
                finished = False
                output = bytearray()
                try:
                    typed = False
                    reset = False
                    deadline = time.monotonic() + 10
                    while time.monotonic() < deadline:
                        if select.select([terminal], [], [], 0.1)[0]:
                            try:
                                output.extend(os.read(terminal, 65536))
                            except OSError:
                                break
                        if filename.encode() in output:
                            os.write(terminal, b'\r')
                            break
                        if mode == 'fs' and not typed and b'fs>' in output:
                            os.write(terminal, b"'; touch SHOULD_NOT_EXIST; #")
                            typed = True
                            query_time = time.monotonic()
                        if mode == 'fs' and typed and not reset and time.monotonic() - query_time > 0.4:
                            os.write(terminal, b'\x15UART_Init' if arguments else b'\x15uart_init')
                            reset = True
                    while time.monotonic() < deadline:
                        pid, status = os.waitpid(child, os.WNOHANG)
                        if pid:
                            finished = True
                            self.assertEqual(os.waitstatus_to_exitcode(status), 0, output.decode(errors='replace'))
                            break
                        if select.select([terminal], [], [], 0.05)[0]:
                            try:
                                output.extend(os.read(terminal, 65536))
                            except OSError:
                                pass
                    self.assertTrue(finished, output.decode(errors='replace'))
                    result = json.loads(self.log.read_text())
                    self.assertEqual(result['args'][0], line)
                    self.assertEqual(Path(result['args'][-1]).name, filename)
                    self.assertFalse((self.work / 'SHOULD_NOT_EXIST').exists())
                finally:
                    if not finished:
                        os.killpg(child, 9)
                        os.waitpid(child, 0)
                    os.close(terminal)
