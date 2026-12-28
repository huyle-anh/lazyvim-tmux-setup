# SPDX-License-Identifier: Apache-2.0
"""Check global key mappings in real Neovim without plugins."""
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

REPO = Path(__file__).resolve().parents[1]
NVIM = shutil.which('nvim')
CHECK = r'''
dofile(vim.env.KEYMAPS)
vim.api.nvim_buf_set_lines(0, 0, -1, false, { "first", "second" })
vim.api.nvim_win_set_cursor(0, { 1, 0 })
vim.cmd("execute \"normal \\<CR>\"")
assert(vim.api.nvim_win_get_cursor(0)[1] == 2, "Enter did not move to the next line")
assert(vim.api.nvim_buf_get_lines(0, 0, -1, false)[1] == "first", "Enter changed the buffer")
local target = vim.api.nvim_get_current_buf()
vim.cmd("enew")
vim.fn.setqflist({ { bufnr = target, lnum = 2, text = "entry" } })
vim.cmd("copen")
vim.cmd("execute \"normal \\<CR>\"")
assert(vim.bo.buftype == "" and vim.api.nvim_get_current_buf() == target, "Enter did not open the quickfix entry")
assert(vim.api.nvim_win_get_cursor(0)[1] == 2, "Enter opened the wrong quickfix line")
print("PASS")
'''


@unittest.skipUnless(NVIM, 'Neovim is required')
class KeymapTests(unittest.TestCase):
    def test_enter_keeps_builtin_behavior_outside_terminals(self):
        with tempfile.TemporaryDirectory(prefix='keymaps-test-') as directory:
            script = Path(directory) / 'check.lua'
            script.write_text(CHECK)
            result = subprocess.run([NVIM, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', str(script)],
                                    env={'HOME': directory,
                                         'KEYMAPS': str(REPO / 'config/nvim/lua/config/keymaps.lua')},
                                    capture_output=True, text=True, timeout=20)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('PASS', result.stdout + result.stderr)


if __name__ == '__main__':
    unittest.main()
