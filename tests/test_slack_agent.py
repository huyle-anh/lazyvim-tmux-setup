# SPDX-License-Identifier: Apache-2.0
import sys
import os
from pathlib import Path
import runpy
import tempfile
import unittest
from unittest.mock import Mock, patch

source = Path(__file__).resolve().parents[1] / 'scripts/slack_agent.py'
sys.path.insert(0, str(source.parent))
try:
    import slack_agent as agent
    import slack_cli
finally:
    sys.path.pop(0)


class SlackTests(unittest.TestCase):
    def setUp(self):
        self.config = {'slack': {'workspace_id': 'T1', 'member_ids': ['U1']}}
        self.bridge = agent.Bridge(agent.validate(self.config))
        self.dm = ('U1', 'D1', '', 'one')
        self.messages = []

    def event(self, identity='E1', **values):
        event = dict(user='U1', channel='D1', text='hello', type='message', channel_type='im', ts='1')
        event.update(values)
        return Mock(type='events_api', envelope_id=identity, payload=dict(
            team_id='T1', event_id=identity, event=event))

    def test_first_dm_setup_uses_one_private_file(self):
        with tempfile.TemporaryDirectory() as directory:
            app = Path(directory) / '.local/bin/lazyvim-slack'
            app.parent.mkdir(parents=True)
            app.touch()
            with patch.dict(os.environ, HOME=directory, XDG_CONFIG_HOME=directory), \
                    patch('sys.argv', ['slack-connect.py', 'codex']), patch('os.execv') as launch, \
                    patch('builtins.input', side_effect=['T123', 'U123', '']):
                runpy.run_path(str(source.with_name('slack-connect.py')), run_name='__main__')
            path = Path(directory) / 'lazyvim-slack/config.toml'
            self.assertEqual(list(path.parent.iterdir()), [path])
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            config = path.read_text()
            self.assertIn('workspace_id = "T123"', config)
            self.assertIn('member_ids = ["U123"]', config)
            self.assertNotIn('[projects.local]', config)
            self.assertIn('[codex]', config)
            self.assertIn('[claude]', config)
            self.assertEqual(launch.call_args.args[1][1:], [str(app), 'codex'])

    def test_config_tokens_and_prompt_fallback(self):
        config = dict(self.config, codex={'app_token': 'xapp-a', 'bot_token': 'xoxb-b'},
                      claude={'app_token': 'xapp-c', 'bot_token': ''})
        with patch.object(agent, 'getpass', return_value='xoxb-d') as prompt:
            codex = ('codex', 'xapp-a', 'xoxb-b')
            claude = ('claude', 'xapp-c', 'xoxb-d')
            self.assertEqual(agent.credentials(config, 'codex'), [codex])
            prompt.assert_not_called()
            self.assertEqual(agent.credentials(config, 'claude'), [claude])
            self.assertEqual(agent.credentials(config, 'both'), [codex, claude])
            self.assertEqual(prompt.call_count, 2)
        self.assertEqual(config['claude']['bot_token'], '')
        config['claude']['bot_token'] = 'xoxb-b'
        with self.assertRaisesRegex(ValueError, 'distinct'):
            agent.credentials(config, 'both')

    def test_config_file_permissions_and_project_selection(self):
        try:
            import tomllib
        except ImportError:
            try:
                import tomli
            except ImportError:
                self.skipTest('TOML reader unavailable')
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, XDG_CONFIG_HOME=directory):
            path = Path(directory) / 'lazyvim-slack/config.toml'
            path.parent.mkdir()
            path.write_text('[slack]\nworkspace_id="T1"\nmember_ids=["U1"]\n'
                            '[codex]\napp_token="xapp-a"\nbot_token="xoxb-b"\n')
            path.chmod(0o644)
            with self.assertRaisesRegex(ValueError, 'chmod 600'):
                agent.load_config()
            path.chmod(0o600)
            config = agent.load_config()
            self.assertNotIn('projects', config)
            self.assertEqual(agent.credentials(config, 'codex'), [('codex', 'xapp-a', 'xoxb-b')])
            self.assertFalse(path.with_name('.env').exists())

    def test_save_confirmed_tokens_and_reuse_without_prompt(self):
        with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, XDG_CONFIG_HOME=directory):
            path = Path(directory) / 'lazyvim-slack/config.toml'
            path.parent.mkdir()
            path.touch(mode=0o600)
            path.write_text('[slack]\nworkspace_id="T1"\nmember_ids=["U1"]\n'
                            '[codex]\napp_token="xapp-a"\nbot_token="" # keep\n'
                            f'[projects.one]\npath="{source.parents[1]}"\n')
            config = agent.load_config()
            apps = [('codex', 'xapp-a', 'xoxb-b'), ('claude', 'xapp-c', 'xoxb-d')]
            for app in apps:
                agent.save_tokens(config, *app)
            self.assertEqual(path.stat().st_mode & 0o777, 0o600)
            self.assertIn('# keep', path.read_text())
            with patch.object(agent, 'getpass') as prompt:
                self.assertEqual(agent.credentials(agent.load_config(), 'both'), apps)
                prompt.assert_not_called()
            path.write_text(path.read_text().replace('xapp-a', ''))
            config = agent.load_config()
            changed = path.read_text() + '# concurrent edit\n'
            path.write_text(changed)
            with self.assertRaisesRegex(ValueError, 'changed'):
                agent.save_tokens(config, *apps[0])
            self.assertEqual(path.read_text(), changed)

    def test_access_and_deduplication(self):
        route = self.bridge.route
        for changes in ({'user': 'U2'}, {'bot_id': 'B'}, {'subtype': 'message_changed'},
                        {'channel_type': 'channel'}, {'type': 'app_mention', 'channel': 'C2', 'text': '<@OTHER> test'}):
            self.assertIsNone(route(self.event(**changes), 'B'))
        wrong = self.event()
        wrong.payload['team_id'] = 'T2'
        self.assertIsNone(route(wrong, 'B'))
        self.assertEqual(route(self.event(), 'B')[1], 'hello')
        self.assertIsNone(route(self.event(), 'B'))

    def test_reject_slash_and_shared_messages(self):
        request = self.event()
        request.payload['is_ext_shared_channel'] = True
        self.assertIsNone(self.bridge.route(request, 'B'))
        request = self.event()
        request.type = 'slash_commands'
        self.assertIsNone(self.bridge.route(request, 'B'))






    @patch.object(slack_cli, 'run', side_effect=FileNotFoundError)
    def test_cli_failure_cleans_up(self, run):
        self.bridge.answer('codex', self.dm, 'test', self.messages.append)
        self.assertIn('Could not run codex', self.messages[-1])
        self.assertFalse(self.bridge.jobs)

    def test_socket_requires_slack_hello(self):
        client = Mock(message_listeners=[])
        client.connect.side_effect = lambda: client.message_listeners[0](client, {'type': 'hello'}, '')
        agent.open_socket(client)
        client.is_connected.assert_called_once()
        with patch.object(agent.threading, 'Event') as event:
            event.return_value.wait.return_value = False
            client.connect.side_effect = None
            with self.assertRaisesRegex(ValueError, 'No active Slack connection'):
                agent.open_socket(client)
            event.return_value.wait.assert_called_once_with(timeout=15)

    def test_both_bots_report_connection_and_close_on_quit_or_failure(self):
        for failed in (False, True):
            clients = [Mock(), Mock()]
            apps = [('codex', 'a', 'b'), ('claude', 'c', 'd')]
            with tempfile.TemporaryDirectory() as directory, patch.dict(os.environ, XDG_STATE_HOME=directory), \
                    patch.dict('sys.modules', {'slack_sdk.errors': Mock(SlackClientError=RuntimeError)}), \
                    patch.object(agent.signal, 'signal'), patch.object(agent, 'load_config', return_value=self.config), \
                    patch.object(agent, 'credentials', return_value=apps), patch.object(agent, 'connect', side_effect=clients), \
                    patch.object(agent, 'open_socket', side_effect=[None, OSError() if failed else None]), \
                    patch.object(agent, 'save_tokens') as save, \
                    patch.object(agent.threading, 'Event', return_value=Mock(wait=Mock(side_effect=KeyboardInterrupt))), \
                    patch('builtins.print') as output:
                if failed:
                    with self.assertRaisesRegex(ValueError, 'claude connection failed'):
                        agent.main('both')
                else:
                    agent.main('both')
                lines = [call.args[0] for call in output.call_args_list]
                self.assertEqual(save.call_count, 1 if failed else 2)
                self.assertIn('received successfully', lines[0])
                self.assertIn('Connecting to Slack', lines[1])
                self.assertIn('[codex] Connected to Slack (T1).', lines)
                self.assertEqual('[claude] Connected to Slack (T1).' in lines, not failed)
                self.assertEqual(any('Listening' in line for line in lines), not failed)
                for client in clients:
                    client.close.assert_called_once()

    @patch.object(slack_cli, 'run', return_value=('id', 'x' * 6001))
    def test_socket_delivery(self, ask):
        web = Mock()
        web.auth_test.return_value = dict(team_id='T1', user_id='B')
        web.chat_postMessage.return_value = {'ts': '2'}
        modules = {'slack_sdk': Mock(WebClient=Mock(return_value=web)),
                   'slack_sdk.errors': Mock(SlackClientError=RuntimeError),
                   'slack_sdk.http_retry.builtin_handlers': Mock(),
                   'slack_sdk.socket_mode': Mock(), 'slack_sdk.socket_mode.response': Mock()}
        with patch.dict('sys.modules', modules):
            socket = agent.connect(self.bridge, 'codex', 'x', 'y')
        receive = socket.socket_mode_request_listeners.append.call_args.args[0]
        receive(socket, self.event())
        socket.send_socket_mode_response.assert_called_once()
        send = web.chat_postMessage
        self.assertEqual(''.join(c.kwargs['text'] for c in send.call_args_list[1:]), 'x' * 6001)
        self.assertTrue(all(len(c.kwargs['text']) <= 3000 for c in send.call_args_list))
        request = Mock(type='slash_commands', envelope_id='S', payload=dict(
            team_id='T1', user_id='U1', channel_id='C1', command='/codex', text='hi'))
        receive(socket, request)
        web.conversations_info.return_value = {'channel': {'is_shared': True}}
        receive(socket, self.event('E2', type='app_mention', channel='C1', text='<@B> hello'))
        ask.assert_called_once()
        send.side_effect = RuntimeError('sensitive details')
        with patch('sys.stderr') as log:
            receive(socket, self.event('E3'))
            self.assertNotIn('sensitive details', str(log.write.call_args_list))
        self.assertFalse(self.bridge.jobs)

    @patch.object(slack_cli, 'run', return_value=('session', 'ok'))
    def test_channel_mentions_reply_in_place_and_block_shared_channels(self, run):
        web = Mock()
        web.auth_test.return_value = dict(team_id='T1', user_id='B')
        web.chat_postMessage.return_value = {'ts': '2'}
        web.conversations_info.return_value = {'channel': {'is_shared': False}}
        modules = {'slack_sdk': Mock(WebClient=Mock(return_value=web)),
                   'slack_sdk.errors': Mock(SlackClientError=RuntimeError),
                   'slack_sdk.http_retry.builtin_handlers': Mock(),
                   'slack_sdk.socket_mode': Mock(), 'slack_sdk.socket_mode.response': Mock()}
        with patch.dict('sys.modules', modules):
            socket = agent.connect(self.bridge, 'codex', 'x', 'y')
        receive = socket.socket_mode_request_listeners.append.call_args.args[0]
        receive(socket, self.event(type='app_mention', channel='C1', text='<@B> review'))
        self.assertEqual(run.call_args.args[0].key, ('U1', 'C1', '', str(Path.cwd())))
        self.assertEqual(run.call_args.args[3], 'review')
        self.assertTrue(all(c.kwargs['thread_ts'] is None for c in web.chat_postMessage.call_args_list))
        receive(socket, self.event('E2', type='app_mention', channel='C1', ts='3', text='<@B> continue'))
        self.assertEqual(run.call_args.args[4], 'session')
        web.chat_postMessage.reset_mock()
        receive(socket, self.event('E3', type='app_mention', channel='C1', thread_ts='3', text='<@B> here'))
        self.assertTrue(all(c.kwargs['thread_ts'] == '3' for c in web.chat_postMessage.call_args_list))
        for name in ('is_shared', 'is_ext_shared', 'is_org_shared'):
            web.conversations_info.return_value = {'channel': {name: True}}
            receive(socket, self.event(name, type='app_mention', channel='C1', text='<@B> run'))
        self.assertEqual(run.call_count, 3)

    @patch.object(slack_cli, 'run', return_value=('session', 'ok'))
    def test_bot_mentions_become_names(self, run):
        self.bridge.bots.update(BX='Codex', BY='Claude')
        text = '<@BY> !status'
        key, prompt = self.bridge.route(self.event(type='app_mention', channel='C1', text=text), 'BY')
        self.assertEqual(prompt, '!status')
        text = '<@BX|codex> hãy implement còn <@BY> hãy review, hỏi <@U9>'
        key, prompt = self.bridge.route(self.event('E2', type='app_mention', channel='C1', text=text), 'BY')
        self.assertEqual(prompt, '@Codex hãy implement còn @Claude hãy review, hỏi <@U9>')
        self.bridge.answer('claude', key, prompt, lambda text, **_: '1')
        self.assertEqual(run.call_args.args[3], f'You are @Claude in this Slack conversation.\n{prompt}')
        self.bridge.answer('claude', self.dm, 'review', lambda text, **_: '1')
        self.assertEqual(run.call_args.args[3], 'review')

    def test_channel_approval_only_requesting_member(self):
        job = self.bridge.jobs['codex'] = agent.Job(('U1', 'C1', '1', 'one'))
        job.code = 'nonce'
        job.expires = agent.time.monotonic() + 30
        payload = dict(type='block_actions', team={'id': 'T1'}, user={'id': 'U2'}, channel={'id': 'C1'},
                       actions=[dict(action_id='approve_once', value='nonce')])
        self.bridge.decide('codex', payload)
        self.assertFalse(job.decision.is_set())
        payload['user']['id'] = 'U1'
        self.bridge.decide('codex', payload)
        self.assertTrue(job.approved)

    @patch.object(slack_cli, 'run', return_value=('session', 'ok'))
    def test_no_projects_or_channel_mapping_needed(self, run):
        with tempfile.TemporaryDirectory() as directory, patch.object(agent.Path, 'cwd', return_value=Path(directory)):
            bridge = agent.Bridge(agent.validate({'slack': self.config['slack']}))
        for identity, channel, thread, text in [
                ('E1', 'D1', '', 'Vào /workspace/other và build'),
                ('E2', 'C1', '10', '<@B> Vào /workspace/other và build'),
                ('E3', 'C1', '10', '<@B> chạy test tiếp')]:
            request = self.event(identity, channel=channel, thread_ts=thread, text=text,
                                 type='message' if channel == 'D1' else 'app_mention')
            key, prompt = bridge.route(request, 'B')
            bridge.answer('codex', key, prompt, lambda text, **_: self.messages.append(text))
        self.assertEqual(run.call_count, 3)
        self.assertEqual([call.args[1] for call in run.call_args_list], [Path(directory)] * 3)
        self.assertEqual([call.args[4] for call in run.call_args_list], [None, None, 'session'])
        self.assertEqual(run.call_args_list[0].args[3], 'Vào /workspace/other và build')
        self.assertNotIn('project', self.messages[-1].lower())

    def test_old_project_configuration_does_not_route_channels(self):
        config = dict(self.config, projects={'unused': {'path': '/not-present', 'channel_id': 'COTHER'}})
        bridge = agent.Bridge(agent.validate(config))
        key, text = bridge.route(self.event(channel='C1', type='app_mention', text='<@B> pwd'), 'B')
        self.assertEqual(key, ('U1', 'C1', '', str(Path.cwd())))
        self.assertEqual(text, 'pwd')
