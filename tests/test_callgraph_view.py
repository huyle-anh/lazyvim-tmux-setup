"""Check the native, on-demand LSP call tree without third-party plugins."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[1]
PLUGINS = Path.home() / '.local/share/nvim/lazy'


@unittest.skipUnless(shutil.which('nvim'), 'Neovim is required')
class CallGraphViewTests(unittest.TestCase):
    def test_symbol_information_handles_lsp_formats_and_lifecycle(self):
        for case in ('formats', 'hover_only', 'definition_error', 'multiple', 'empty',
                     'stale_definition', 'stale_alias', 'cancel', 'cursor', 'close_replacement'):
            with self.subTest(case=case), tempfile.TemporaryDirectory(prefix='callgraph-info-') as directory:
                root = Path(directory)
                env = {k: v for k, v in os.environ.items()
                       if not k.startswith(('XDG_', 'NVIM', 'TMUX', 'LAZYVIM_SETUP_', 'ZEPHYR_'))}
                env.update(HOME=directory, XDG_STATE_HOME=str(root / 'state'),
                           XDG_CACHE_HOME=str(root / 'cache'), NVIM_LOG_FILE=str(root / 'nvim.log'),
                           CALLGRAPH_TEST_ROOT=str(REPO), CALLGRAPH_FIXTURE=directory,
                           CALLGRAPH_CASE=case)
                result = subprocess.run(['nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n',
                                         '-l', str(REPO / 'tests/callgraph-info.lua')],
                                        env=env, capture_output=True, text=True, timeout=15)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                self.assertIn('PASS: symbol information ' + case, result.stdout + result.stderr)

    @unittest.skipUnless((PLUGINS.parent / 'mason/bin/clangd').is_file(), 'Mason clangd is required')
    def test_real_symbol_values_share_the_existing_pane(self):
        self.run_clangd_inspector('callgraph-values.lua',
                                  'PASS: real clangd macro, constant and variable values share the call tree pane')

    @unittest.skipUnless((PLUGINS.parent / 'mason/bin/clangd').is_file(), 'Mason clangd is required')
    def test_struct_inspector(self):
        self.run_clangd_inspector('callgraph-struct.lua', 'PASS: clangd struct inspector')

    def run_clangd_inspector(self, script, expected):
        with tempfile.TemporaryDirectory(prefix='callgraph-values-') as directory:
            root = Path(directory)
            env = {k: v for k, v in os.environ.items()
                   if not k.startswith(('XDG_', 'NVIM', 'TMUX', 'LAZYVIM_SETUP_', 'ZEPHYR_'))}
            env.update(HOME=directory, XDG_STATE_HOME=str(root / 'state'),
                       XDG_CACHE_HOME=str(root / 'cache'), NVIM_LOG_FILE=str(root / 'nvim.log'),
                       CALLGRAPH_TEST_ROOT=str(REPO), CALLGRAPH_FIXTURE=directory,
                       CALLGRAPH_CLANGD=str(PLUGINS.parent / 'mason/bin/clangd'))
            result = subprocess.run(['nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n',
                                     '-l', str(REPO / 'tests' / script)],
                                    env=env, capture_output=True, text=True, timeout=45)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn(expected, result.stdout + result.stderr)

    @unittest.skipUnless(shutil.which('rg'), 'ripgrep is required')
    def test_zephyr_inspectors(self):
        self.run_follow_case('zephyr', 'callgraph-zephyr.lua', 'PASS: Zephyr inspectors')

    def run_follow_case(self, case, script='callgraph-follow.lua', expected=None):
        with tempfile.TemporaryDirectory(prefix='callgraph-follow-') as directory:
            root = Path(directory)
            env = {k: v for k, v in os.environ.items()
                   if not k.startswith(('XDG_', 'NVIM', 'TMUX', 'LAZYVIM_SETUP_', 'ZEPHYR_'))}
            env.update(HOME=directory, XDG_STATE_HOME=str(root / 'state'),
                       XDG_CACHE_HOME=str(root / 'cache'), NVIM_LOG_FILE=str(root / 'nvim.log'),
                       CALLGRAPH_TEST_ROOT=str(REPO), CALLGRAPH_FIXTURE=directory,
                       CALLGRAPH_CASE=case)
            result = subprocess.run(['nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n',
                                     '-l', str(REPO / 'tests' / script)],
                                    env=env, capture_output=True, text=True, timeout=20)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn(expected or 'PASS: call tree Follow ' + case, result.stdout + result.stderr)

    def test_follow_starts_enabled(self):
        self.run_follow_case('default')

    def test_follow_resumes_after_real_mode_transitions(self):
        for case in ('visual_timer', 'visual_reply', 'commandline'):
            with self.subTest(case=case):
                self.run_follow_case(case)

    def test_follow_recovers_from_temporarily_empty_symbols(self):
        for case in ('empty_symbols', 'empty_idle', 'empty_forever', 'attach_late', 'rejected_symbols'):
            with self.subTest(case=case):
                self.run_follow_case(case)

    def test_follow_cleans_up_synchronous_symbol_responses(self):
        self.run_follow_case('sync_symbols')

    def test_follow_updates_in_the_background(self):
        for case in ('basic', 'same_function', 'debounce', 'cache_edit', 'other_buffer', 'external_update', 'busy_tree', 'callee'):
            with self.subTest(case=case):
                self.run_follow_case(case)

    def test_unrelated_buffer_events_cannot_cancel_follow(self):
        for case in ('unrelated_event', 'unrelated_pending'):
            with self.subTest(case=case):
                self.run_follow_case(case)

    def test_follow_cannot_escape_its_lifecycle(self):
        for case in ('pin', 'symbols_late', 'prepare_late', 'close', 'outside', 'preview', 'insert', 'failure'):
            with self.subTest(case=case):
                self.run_follow_case(case)

    def run_accuracy_case(self, case):
        with tempfile.TemporaryDirectory(prefix='callgraph-accuracy-') as directory:
            root = Path(directory)
            env = {k: v for k, v in os.environ.items()
                   if not k.startswith(('XDG_', 'NVIM', 'TMUX', 'LAZYVIM_SETUP_', 'ZEPHYR_'))}
            env.update(HOME=directory, XDG_STATE_HOME=str(root / 'state'),
                       XDG_CACHE_HOME=str(root / 'cache'), NVIM_LOG_FILE=str(root / 'nvim.log'),
                       CALLGRAPH_TEST_ROOT=str(REPO), CALLGRAPH_FIXTURE=directory,
                       CALLGRAPH_CASE=case)
            result = subprocess.run(['nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n',
                                     '-l', str(REPO / 'tests/callgraph-accuracy.lua')],
                                    env=env, capture_output=True, text=True, timeout=20)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('PASS: call tree accuracy ' + case, result.stdout + result.stderr)

    def test_stale_sources_block_navigation(self):
        for case in ('origin', 'caller', 'disk', 'unloaded'):
            with self.subTest(case=case):
                self.run_accuracy_case(case)

    def test_changes_during_discovery_reject_stale_locations(self):
        for case in ('discovery_disk', 'discovery_loaded', 'discovery_delete',
                     'refresh_discovery_disk', 'refresh_discovery_loaded', 'refresh_discovery_delete'):
            with self.subTest(case=case):
                self.run_accuracy_case(case)

    def test_refresh_requeries_incomplete_results(self):
        self.run_accuracy_case('refresh')

    def test_failed_refresh_cannot_reenable_stale_navigation(self):
        self.run_accuracy_case('refresh_failure')

    def test_late_refresh_cannot_replace_newer_results(self):
        self.run_accuracy_case('refresh_late')

    def test_cancelled_refresh_does_not_stay_loading(self):
        self.run_accuracy_case('refresh_cancel')

    def test_old_site_picker_cannot_navigate_after_refresh(self):
        self.run_accuracy_case('late_site_picker')

    def test_call_sites_keep_the_correct_caller(self):
        self.run_accuracy_case('callsites')

    def test_new_functions_reuse_the_existing_tree_pane(self):
        for case in ('reuse_tree', 'reuse_pending', 'reuse_other_source', 'reuse_duplicates'):
            with self.subTest(case=case):
                self.run_accuracy_case(case)

    def test_cursor_previews_incoming_sites_without_leaving_tree(self):
        self.run_accuracy_case('preview_incoming')
        self.run_accuracy_case('preview_return')

    def test_rapid_movement_only_previews_the_latest_row(self):
        self.run_accuracy_case('preview_latest')

    def test_preview_cannot_interrupt_source_or_use_stale_locations(self):
        for case in ('preview_leave', 'preview_stale', 'preview_close', 'preview_cancel', 'preview_nopane'):
            with self.subTest(case=case):
                self.run_accuracy_case(case)

    def test_initializer_variables_have_distinct_labels(self):
        self.run_accuracy_case('symbol_kind')

    @unittest.skipUnless((PLUGINS.parent / 'mason/bin/clangd').is_file(), 'Mason clangd is required')
    def test_real_clangd_macro_sites_and_refresh(self):
        with tempfile.TemporaryDirectory(prefix='callgraph-macros-') as directory:
            root = Path(directory)
            env = {k: v for k, v in os.environ.items()
                   if not k.startswith(('XDG_', 'NVIM', 'TMUX', 'LAZYVIM_SETUP_', 'ZEPHYR_'))}
            env.update(HOME=directory, XDG_STATE_HOME=str(root / 'state'),
                       XDG_CACHE_HOME=str(root / 'cache'), NVIM_LOG_FILE=str(root / 'nvim.log'),
                       CALLGRAPH_TEST_ROOT=str(REPO), CALLGRAPH_FIXTURE=directory,
                       CALLGRAPH_CLANGD=str(PLUGINS.parent / 'mason/bin/clangd'))
            result = subprocess.run(['nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n',
                                     '-l', str(REPO / 'tests/callgraph-macros.lua')],
                                    env=env, capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('PASS: real clangd macro sites, callback kinds and refresh', result.stdout + result.stderr)

    @unittest.skipUnless((PLUGINS.parent / 'mason/bin/clangd').is_file(), 'Mason clangd is required')
    def test_real_clangd_incoming_and_outgoing(self):
        with tempfile.TemporaryDirectory(prefix='callgraph-clangd-') as directory:
            root = Path(directory)
            env = {k: v for k, v in os.environ.items()
                   if not k.startswith(('XDG_', 'NVIM', 'TMUX', 'LAZYVIM_SETUP_', 'ZEPHYR_'))}
            env.update(HOME=directory, XDG_STATE_HOME=str(root / 'state'),
                       XDG_CACHE_HOME=str(root / 'cache'), NVIM_LOG_FILE=str(root / 'nvim.log'),
                       CALLGRAPH_TEST_ROOT=str(REPO), CALLGRAPH_FIXTURE=directory,
                       CALLGRAPH_CLANGD=str(PLUGINS.parent / 'mason/bin/clangd'))
            result = subprocess.run(['nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n',
                                     '-l', str(REPO / 'tests/callgraph-clangd.lua')],
                                    env=env, capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('PASS: real clangd incoming/outgoing graphs', result.stdout + result.stderr)

    def test_on_demand_calls_limits_and_navigation(self):
        with tempfile.TemporaryDirectory(prefix='callgraph-view-') as directory:
            root = Path(directory)
            env = {k: v for k, v in os.environ.items()
                   if not k.startswith(('XDG_', 'NVIM', 'TMUX', 'LAZYVIM_SETUP_', 'ZEPHYR_'))}
            env.update(HOME=directory, XDG_CONFIG_HOME=str(root / 'config'),
                       XDG_DATA_HOME=str(root / 'data'), XDG_STATE_HOME=str(root / 'state'),
                       XDG_CACHE_HOME=str(root / 'cache'), NVIM_LOG_FILE=str(root / 'nvim.log'),
                       CALLGRAPH_TEST_ROOT=str(REPO), CALLGRAPH_FIXTURE=str(root))
            result = subprocess.run(['nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n',
                                     '-l', str(REPO / 'tests/callgraph-view.lua')],
                                    env=env, capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn('PASS: native call tree loads branches on demand and preserves navigation',
                          result.stdout + result.stderr)
