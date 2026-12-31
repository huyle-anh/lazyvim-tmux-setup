# SPDX-License-Identifier: Apache-2.0
import io
import json
import sys
import tempfile
import threading
import time
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
try:
    import slack_agent as agent
    import slack_cli as cli
finally:
    sys.path.pop(0)


class CliTests(unittest.TestCase):
    def setUp(self):
        self.config = {'slack': {'workspace_id': 'T1', 'member_ids': ['U1', 'U2']}}
        self.bridge = agent.Bridge(agent.validate(self.config))
        self.dm = ('U1', 'D1', '', 'repo')

    def test_removed_commands_never_reach_cli(self):
        with patch.object(cli, "run") as run:
            for text in ("!build", "!test", "!edit fix", "!approve 123", "!tmux"):
                self.bridge.answer("codex", self.dm, text, Mock())
            run.assert_not_called()

    def test_native_session_isolation_and_reset(self):
        run = Mock(return_value=('session', 'ok'))
        with patch.object(cli, "run", run):
            for name, message in [('codex', 'first'), ('codex', 'next'), ('claude', 'first'),
                                  ('codex', '!new'), ('codex', 'reset')]:
                self.bridge.answer(name, self.dm, message, Mock())
        self.assertEqual([c.args[4] for c in run.call_args_list], [None, 'session', None, None])

    def test_decision_bound_to_agent_member_dm_and_nonce(self):
        job = self.bridge.jobs['codex'] = agent.Job(self.dm)
        def respond(_, code=None):
            if not code:
                return
            payload = dict(type='block_actions', team={'id': 'T1'}, user={'id': 'U1'}, channel={'id': 'D1'},
                           actions=[dict(action_id='approve_once', value=code)])
            for change in [dict(team={'id': 'T2'}), dict(user={'id': 'U2'}), dict(channel={'id': 'D2'}),
                           dict(actions=[dict(action_id='approve_once', value='stale')])]:
                self.bridge.decide('codex', {**payload, **change})
            self.bridge.decide('claude', payload)
            self.assertFalse(job.decision.is_set())
            self.bridge.decide('codex', payload)
            payload['actions'][0]['action_id'] = 'reject_once'
            self.bridge.decide('codex', payload)
        self.assertTrue(self.bridge.confirm(job, 'codex', {'command': 'make'}, respond))
        self.assertIsNone(job.code)
        job.decision.clear()
        job.code, job.expires = 'old', time.monotonic() - 1
        self.bridge.decide('codex', dict(type='block_actions', team={'id': 'T1'}, user={'id': 'U1'},
            channel={'id': 'D1'}, actions=[dict(action_id='approve_once', value='old')]))
        self.assertFalse(job.decision.is_set())
        self.assertFalse(self.bridge.confirm(job, 'codex', {'command': 'x' * 3000}, Mock()))
        self.assertFalse(self.bridge.confirm(job, 'codex', {}, lambda *args: job.stop()))

    def test_codex_approval_and_resume(self):
        settings = dict(approvalPolicy='untrusted', approvalsReviewer='user', sandbox={'type': 'readOnly'},
                        thread={'id': 'session'})
        events = [dict(id=1, result={}), dict(id=2, result=settings),
                  dict(id=4, method='item/commandExecution/requestApproval', params={'command': 'make'}),
                  dict(method='item/completed', params={'item': {'type': 'agentMessage', 'text': 'ok'}}),
                  dict(method='turn/completed', params={'turn': {'status': 'completed'}})]
        proc = Mock(stdout=list(map(json.dumps, events)), stdin=io.StringIO())
        self.assertEqual(cli.codex(proc, agent.Job(None), '/tmp', 'hi', 'session', lambda _: False, Mock(), Mock()), ('session', 'ok'))
        sent = list(map(json.loads, proc.stdin.getvalue().splitlines()))
        self.assertEqual(sent[2]['method'], 'thread/resume')
        self.assertEqual(sent[-1]['result'], {'decision': 'decline'})
        settings['approvalPolicy'] = 'never'
        proc.stdout = list(map(json.dumps, events))
        with self.assertRaises(ValueError):
            cli.codex(proc, agent.Job(None), '/tmp', 'hi', None, Mock(), Mock(), Mock())

    def test_codex_hidden_actions_are_refused(self):
        settings = dict(approvalPolicy='untrusted', approvalsReviewer='user', sandbox={'type': 'readOnly'},
                        thread={'id': 'session'})
        approve = Mock(return_value=True)
        for extra in ({'kind': 'writeStdin'}, {'networkApprovalContext': {'host': 'x', 'protocol': 'https'}}):
            events = [dict(id=1, result={}), dict(id=2, result=settings),
                      dict(id=4, method='item/commandExecution/requestApproval',
                           params=dict(command='python3', **extra)),
                      dict(method='turn/completed', params={'turn': {'status': 'completed'}})]
            proc = Mock(stdout=list(map(json.dumps, events)), stdin=io.StringIO())
            cli.codex(proc, agent.Job(None), '/tmp', 'hi', None, approve, Mock(), Mock())
            self.assertIn('error', json.loads(proc.stdin.getvalue().splitlines()[-1]))
        approve.assert_not_called()
        events[2]['params'] = dict(command='make', reason='retry without sandbox')
        proc = Mock(stdout=list(map(json.dumps, events)), stdin=io.StringIO())
        cli.codex(proc, agent.Job(None), '/tmp', 'hi', None, approve, Mock(), Mock())
        self.assertEqual(approve.call_args.args[0]['reason'], 'retry without sandbox')

    def test_approval_shows_hidden_unicode(self):
        job = agent.Job(self.dm)
        sent = []

        def respond(text, code=None):
            sent.append(text)
            job.stop()

        self.bridge.confirm(job, 'codex', {'command': 'echo a\u202e'}, respond)
        self.assertIn('\\u202e', sent[0])
        self.assertNotIn('\u202e', sent[0])

    def test_claude_approves_exact_input_only(self):
        params = dict(command='make')
        events = [dict(type='control_request', request_id='1', request=dict(
                    subtype='can_use_tool', tool_name='Bash', input=params)),
                  dict(type='result', session_id='sid', subtype='success', result='ok')]
        proc = Mock(stdout=list(map(json.dumps, events)), stdin=io.StringIO())
        self.assertEqual(cli.claude(proc, agent.Job(None), 'hi', lambda _: True, Mock(), Mock()), ('sid', 'ok'))
        response = json.loads(proc.stdin.getvalue().splitlines()[-1])['response']
        self.assertEqual(response['response'], {'behavior': 'allow', 'updatedInput': params})

    def test_dm_question_and_live_log(self):
        updates, sent = [], []

        def reply():
            while not self.bridge.jobs['codex'].question_ts:
                time.sleep(0.01)
            self.bridge.answer('codex', self.dm, '1', Mock(), ts='0.5')
            for key in [('U2', 'D1', '', 'repo'), ('U1', 'D2', '', 'repo'), ('U1', 'D1', '123', 'repo')]:
                self.bridge.answer('codex', key, '1', Mock(), ts='2')
            self.bridge.answer('codex', self.dm, '2', Mock(), ts='2')

        def send(text, **_):
            sent.append(text)
            if 'Which board?' in text:
                self.bridge.answer('codex', self.dm, '1', Mock(), ts='3')
                threading.Thread(target=reply).start()
            return '1'

        def run(job, project, agent, prompt, session, approve, progress, ask):
            progress('$ make')
            progress('xapp-secret\npassword=hidden')
            answer = ask(dict(question='Which board?', options=[dict(label='A'), dict(label='B')]))
            self.assertEqual(answer, 'B')
            self.assertFalse(job.approved)
            progress('build failed · exit 2')
            return 'session', 'Fixed.'

        with patch.object(cli, 'run', run):
            self.bridge.answer('codex', self.dm, 'build', send, lambda ts, text: updates.append((ts, text)))
        self.assertEqual(sent[-1], 'Fixed.')
        self.assertEqual({ts for ts, _ in updates}, {'1'})
        self.assertIn('$ make', updates[-1][1])
        self.assertIn('exit 2', updates[-1][1])
        self.assertNotIn('xapp-secret', str(updates))
        self.assertNotIn('hidden', str(updates))

    def test_trimmed_log_hides_cut_secrets(self):
        updates = []
        key = '-----BEGIN OPENSSH PRIVATE KEY-----\n' + 'KEYBODY\n' * 400 + '-----END OPENSSH PRIVATE KEY-----'

        def run(job, project, agent, prompt, session, approve, progress, ask):
            progress('$ cat id_ed25519\n' + key)
            progress('x' * 11000)
            progress('password=' + 'p' * 11990)
            progress('done')
            return 'session', 'Done.'

        with patch.object(cli, 'run', run):
            self.bridge.answer('codex', self.dm, 'read', lambda text, **_: '1', lambda ts, text: updates.append(text))
        self.assertNotIn('KEYBODY', str(updates))
        self.assertNotIn('ppp', str(updates))
        self.assertIn('done', updates[-1])

    def test_trimmed_open_private_key_stays_hidden(self):
        updates = []

        def run(job, project, agent, prompt, session, approve, progress, ask):
            progress('$ head big.pem\n-----BEGIN RSA PRIVATE KEY-----')
            for _ in range(400):
                progress('KEYBODY' * 9)
            approve(dict(command='password=x'))
            for _ in range(10):
                progress('KEYBODY' * 9)
            progress('-----END RSA PRIVATE KEY-----\ndone')
            return 'session', 'Done.'

        with patch.object(cli, 'run', run):
            self.bridge.answer('codex', self.dm, 'read', lambda text, **_: '1', lambda ts, text: updates.append(text))
        self.assertNotIn('KEYBODY', str(updates))
        self.assertIn('done', updates[-1])

    def test_trim_carries_secrets_cut_mid_line(self):
        cases = ['password=' + 'p' * 13000,
                 '{"a": 1, "api_key": "' + 'p' * 13000,
                 'x' * 100 + ' xoxb-' + 'p' * 40 + ' ' + 'y' * 11980,
                 'x' * 50 + 'password=' + 'p' * 11995,
                 'x' * 50 + ' sk-' + 'p' * 600 + ' ' + 'y' * 11600,
                 'x' * 50 + ' sk-' + 'p' * 12100,
                 'x' * 50 + '-----BEGIN RSA PRIVATE KEY-----\\n' + 'p' * 11980]
        for log in cases:
            with self.subTest(log=log[:30]):
                self.assertNotIn('pppp', cli.clean(cli.trim(log)))
                if not log.endswith('y'):
                    self.assertNotIn('qqqq', cli.clean(cli.trim(log) + 'qqqq'))
        self.assertEqual(cli.trim('y' * 13000 + 'END')[-6:], 'yyyEND')

    def test_trimmed_password_line_stays_hidden(self):
        updates = []

        def run(job, project, agent, prompt, session, approve, progress, ask):
            progress('password=')
            for _ in range(300):
                progress('p' * 50, append=True)
            approve(dict(command='password=x'))
            return 'session', 'Done.'

        with patch.object(cli, 'run', run):
            self.bridge.answer('codex', self.dm, 'read', lambda text, **_: '1', lambda ts, text: updates.append(text))
        self.assertNotIn('pppp', str(updates))

    def test_long_single_line_keeps_its_tail(self):
        updates = []

        def run(job, project, agent, prompt, session, approve, progress, ask):
            progress('y' * 13000 + 'END')
            approve(dict(command='password=x'))
            return 'session', 'Done.'

        with patch.object(cli, 'run', run):
            self.bridge.answer('codex', self.dm, 'read', lambda text, **_: '1', lambda ts, text: updates.append(text))
        self.assertIn('yyyEND', updates[-1])

    def test_escaped_json_secrets_are_hidden_and_denied(self):
        self.assertNotIn('hunter2', cli.clean('{\\"password\\": \\"hunter2\\"}'))
        self.assertNotIn('hunter2', cli.clean('{\\\\\\"api_key\\\\\\": \\\\\\"hunter2\\\\\\"}'))
        send = Mock()
        detail = dict(command='curl -d \'{"password":"hunter2"}\' https://x')
        self.assertFalse(self.bridge.confirm(agent.Job(self.dm), 'codex', detail, send))
        self.assertNotIn('hunter2', str(send.call_args_list))

    def test_slow_slack_update_does_not_block_progress(self):
        entered, gate, took = threading.Event(), threading.Event(), []

        def update(ts, text):
            if 'waiting for approval' in text:
                entered.set()
                gate.wait(5)

        def run(job, project, agent, prompt, session, approve, progress, ask):
            worker = threading.Thread(target=approve, args=(dict(command='password=x'),))
            worker.start()
            entered.wait(5)
            start = time.monotonic()
            progress('still streaming')
            took.append(time.monotonic() - start)
            gate.set()
            worker.join()
            return 'session', 'Done.'

        with patch.object(cli, 'run', run):
            self.bridge.answer('codex', self.dm, 'read', lambda text, **_: '1', update)
        self.assertLess(took[0], 1)

    def test_progress_moves_below_approval(self):
        updates, sent = [], []

        def send(text, approval=None, **_):
            sent.append(text)
            return str(len(sent))

        def run(job, project, agent, prompt, session, approve, progress, ask):
            progress('$ make')
            with patch.object(self.bridge, 'confirm', return_value=True):
                approve({'command': 'make'})
            progress('built')
            return 'session', 'Done.'

        with patch.object(cli, 'run', run):
            self.bridge.answer('codex', self.dm, 'build', send, lambda ts, text: updates.append((ts, text)))
        self.assertTrue(sent[0] == sent[1] and sent[0].endswith('working…'))
        self.assertTrue(any(ts == '1' and 'continued below' in text for ts, text in updates))
        self.assertTrue(updates[-1][0] == '2' and 'built' in updates[-1][1] and '$ make' in updates[-1][1])

    def test_session_survives_stop_and_messages_reach_running_turn(self):
        calls = []

        def run(job, root, agent_name, prompt, session, approve, progress, ask):
            calls.append(session)
            if session:
                return session, 'ok'
            job.session = 'sid'
            job.steer = steered.append
            job.interrupt = Mock()
            self.bridge.answer('codex', self.dm, 'use board B', Mock())
            self.bridge.answer('codex', ('U1', 'D1', '9', ''), 'other thread', other)
            self.assertEqual(self.bridge.control('codex', self.dm, '!stop'), 'Interrupting. The conversation is kept.')
            job.interrupt.assert_called_once()
            return None, 'Stopped.'

        steered, other = [], Mock()
        with patch.object(cli, 'run', run):
            self.bridge.answer('codex', self.dm, 'build', Mock())
            self.bridge.answer('codex', self.dm, 'continue', Mock())
        self.assertEqual(steered, ['use board B'])
        self.assertIn('busy', other.call_args.args[0])
        self.assertEqual(calls, [None, 'sid'])

    def test_claude_sessions_are_listed_for_removal(self):
        def run(job, root, agent_name, prompt, session, approve, progress, ask):
            job.session = 'sid'
            return 'sid', 'ok'

        with tempfile.TemporaryDirectory() as directory, patch.object(cli, 'run', run):
            self.bridge.state = Path(directory)
            for name in ('claude', 'claude', 'codex'):
                self.bridge.answer(name, self.dm, 'hi', lambda text, **_: '1')
            self.assertEqual((Path(directory) / 'claude-sessions').read_text(), 'sid\n')

    def test_codex_steer_interrupt_and_late_steer_error(self):
        settings = dict(approvalPolicy='untrusted', approvalsReviewer='user', sandbox={'type': 'readOnly'},
                        thread={'id': 'thr'})
        job = agent.Job(None)

        def events():
            for event in [dict(id=1, result={}), dict(id=2, result=settings), dict(id=3, result={'turn': {'id': 't1'}})]:
                yield json.dumps(event)
            job.steer('board B')
            job.interrupt()
            yield json.dumps(dict(id=10, error={'message': 'no active turn'}))
            yield json.dumps(dict(method='turn/completed', params={'turn': {'status': 'interrupted'}}))

        proc = Mock(stdout=events(), stdin=io.StringIO())
        progress = Mock()
        self.assertEqual(cli.codex(proc, job, '/tmp', 'hi', None, Mock(), progress, Mock()), ('thr', 'Interrupted.'))
        sent = [json.loads(line) for line in proc.stdin.getvalue().splitlines()]
        self.assertEqual(sent[-2]['params'], {'threadId': 'thr', 'expectedTurnId': 't1',
                                              'input': [{'type': 'text', 'text': 'board B'}]})
        self.assertEqual(sent[-1]['method'], 'turn/interrupt')
        self.assertEqual(job.session, 'thr')
        self.assertIsNone(job.steer)

    def test_claude_waits_for_steered_turn_and_interrupts(self):
        job = agent.Job(None)

        def events():
            yield json.dumps(dict(type='system', subtype='init', session_id='sid'))
            job.steer('then run tests')
            yield json.dumps(dict(type='result', session_id='sid', subtype='success', result='built'))
            yield json.dumps(dict(type='result', session_id='sid', subtype='success', result='tested'))

        proc = Mock(stdout=events(), stdin=io.StringIO())
        output = []
        self.assertEqual(cli.claude(proc, job, 'build', Mock(), output.append, Mock()), ('sid', 'tested'))
        self.assertIn('built', output)
        self.assertEqual(len(proc.stdin.getvalue().splitlines()), 2)
        job = agent.Job(None)
        job.interrupted = True
        proc = Mock(stdout=[json.dumps(dict(type='result', session_id='sid', subtype='error_during_execution',
                                            is_error=True))], stdin=io.StringIO())
        self.assertEqual(cli.claude(proc, job, 'build', Mock(), Mock(), Mock()), ('sid', 'Interrupted.'))

    def test_slack_markdown_is_escaped_and_chunked(self):
        text = agent.escape('<!channel> & ```x```' + '<' * 3000, code=True)
        self.assertTrue(text.startswith('&lt;!channel&gt; &amp; `\u200b``x'))
        parts = list(agent.chunks(text))
        self.assertEqual(''.join(parts), text)
        self.assertTrue(all(len(part) <= 2900 and not part.endswith(('&', '&l', '&lt')) for part in parts))

    def test_codex_command_output_file_change_and_questions(self):
        command = dict(type='commandExecution', id='a', command='make', cwd='/repo')
        changes = [dict(kind={'type': 'update'}, path='main.c', diff='+fix')]
        events = [
            dict(method='item/started', params=dict(item=command)),
            dict(method='item/commandExecution/outputDelta', params=dict(itemId='a', delta='build log')),
            dict(method='item/completed', params=dict(item=dict(command, aggregatedOutput='build log', exitCode=1))),
            dict(method='item/completed', params=dict(item=dict(type='fileChange', id='b', changes=changes))),
            dict(method='item/tool/requestUserInput', id=91, params=dict(questions=[
                dict(id='board', question='Board?'), dict(id='secret', isSecret=True)])),
            dict(method='turn/completed', params={'turn': {'status': 'completed'}})]
        proc = Mock(stdout=list(map(json.dumps, events)), stdin=io.StringIO())
        ask = Mock(return_value='A')
        progress = Mock()
        cli.codex(proc, agent.Job(None), '/tmp', 'hi', 'session', Mock(), progress, ask)
        output = [c.args[0] for c in progress.call_args_list]
        self.assertEqual(output.count('build log'), 1)
        for text in ('$ make', 'exit 1', 'main.c', '+fix'):
            self.assertIn(text, str(output))
        ask.assert_called_once()
        answers = json.loads(proc.stdin.getvalue().splitlines()[-1])['result']['answers']
        self.assertEqual(answers, {'board': {'answers': ['A']}, 'secret': {'answers': []}})

    def test_claude_tool_results_and_questions(self):
        events = [
            dict(type='assistant', message=dict(content=[
                dict(type='tool_use', name='Bash', id='a', input=dict(command='make')),
                dict(type='tool_use', name='Read', id='b', input=dict(file_path='board.c'))])),
            dict(type='user', message=dict(content=[
                dict(type='tool_result', tool_use_id='a', content='broken', is_error=True),
                dict(type='tool_result', tool_use_id='b', content='private source')])),
            dict(type='control_request', request_id='q', request=dict(subtype='can_use_tool',
                tool_name='AskUserQuestion', input=dict(questions=[dict(question='Board?')]))),
            dict(type='result', session_id='sid', subtype='success', result='done')]
        proc = Mock(stdout=list(map(json.dumps, events)), stdin=io.StringIO())
        output, approve = [], Mock()
        cli.claude(proc, agent.Job(None), 'test', approve, output.append, lambda _: 'B')
        self.assertIn('$ make', output)
        self.assertIn('broken', output)
        self.assertIn('Read board.c', output)
        self.assertNotIn('private source', output)
        approve.assert_not_called()
        result = json.loads(proc.stdin.getvalue().splitlines()[-1])['response']['response']
        self.assertEqual(result['updatedInput']['answers'], {'Board?': 'B'})
