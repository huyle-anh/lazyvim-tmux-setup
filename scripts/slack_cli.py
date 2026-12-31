# SPDX-License-Identifier: Apache-2.0
"""One CLI turn over stdin/stdout. Only the CLI proposes tool calls."""
import itertools
import json
import os
import re
import subprocess
import threading

TIMEOUT = 1800
LOCK = threading.Lock()
TOKEN = r'\b(?:xox[baprs]-|xapp-|sk-)[\w.-]+'
SECRET = r"""\b(?:[\w-]*(?:token|password|secret|api_key)|authorization)\\*["']?\s*[:=]"""


def write(proc, **message):
    with LOCK:
        proc.stdin.write(json.dumps(message) + '\n')
        proc.stdin.flush()


def clean(text):
    text = re.sub(r'\x1b\[[0-?]*[ -/]*[@-~]', '', text)
    text = re.sub(r'-----BEGIN [^-]*PRIVATE KEY-----.*?(?:-----END [^-]*PRIVATE KEY-----|$)',
                  '[private key hidden]', text, flags=re.S)
    text = re.sub(r'\A(?:(?!-----BEGIN ).)*?-----END [^-]*PRIVATE KEY-----', '[private key hidden]', text, flags=re.S)
    text = re.sub(TOKEN, '[redacted]', text)
    return re.sub(rf'({SECRET}\s*)[^\n]+', r'\1[redacted]', text, flags=re.I)


def trim(log, size=11998):
    _, newline, rest = log[-size:].partition('\n')
    kept = rest if newline else log[-size:]
    dropped = log[:len(log) - len(kept)]
    marks = re.findall(r'-----(BEGIN|END) [^-]*PRIVATE KEY-----', dropped + kept[:40])
    if not newline:
        head = dropped[dropped.rfind('\n') + 1:]
        for token in re.finditer(TOKEN, head[-128:] + kept[:128]):
            if token.start() < len(head[-128:]) < token.end():
                kept = kept[token.end() - len(head[-128:]):]
        if re.search(SECRET, head + kept[:64], re.I):
            kept = 'secret=' + kept
    return '…\n' + ('-----BEGIN PRIVATE KEY-----\n' if marks and marks[-1] == 'BEGIN' else '') + kept


def codex(proc, job, cwd, prompt, session, approve, progress, ask):
    write(proc, id=1, method='initialize', params={'clientInfo': {'name': 'slack_bridge', 'version': '1'}})
    ids = itertools.count(10)
    changes = {}
    streamed = set()
    answer = ''
    for line in proc.stdout:
        msg = json.loads(line)
        method = msg.get('method')
        p = msg.get('params', {})
        if method and 'id' in msg:
            if method == 'item/tool/requestUserInput':
                answers = {}
                for question in p['questions']:
                    reply = None if question.get('isSecret') else ask(question)
                    answers[question['id']] = {'answers': [reply] if reply else []}
                write(proc, id=msg['id'], result={'answers': answers})
                continue
            detail = None
            if (method == 'item/commandExecution/requestApproval' and p.get('command')
                    and p.get('kind', 'command') == 'command' and not p.get('networkApprovalContext')):
                detail = {'cwd': p.get('cwd'), 'command': p['command'], 'reason': p.get('reason')}
            elif method == 'item/fileChange/requestApproval' and not p.get('grantRoot'):
                detail = changes.get(p['itemId'])
            if detail:
                decision = 'accept' if approve(detail) else 'decline'
                write(proc, id=msg['id'], result={'decision': decision})
            else:
                progress(f'Unsupported permission request denied: {method}')
                write(proc, id=msg['id'], error={'code': -32601, 'message': 'Unsupported approval request'})
        elif 'error' in msg:
            if msg.get('id', 0) < 10:
                raise ValueError('Codex request failed')
            progress('Codex did not accept the message. Send it again after the turn.')
        elif msg.get('id') == 1:
            write(proc, method='initialized', params={})
            options = dict(cwd=cwd, sandbox='read-only', approvalPolicy='untrusted', approvalsReviewer='user',
                           developerInstructions='Request approval for writes, builds and device access. '
                           'Use separate commands for flashing and resetting devices.')
            if session:
                options['threadId'] = session
            write(proc, id=2, method='thread/resume' if session else 'thread/start', params=options)
        elif msg.get('id') == 2:
            settings = msg['result']
            if (settings['approvalPolicy'] != 'untrusted' or settings['approvalsReviewer'] != 'user'
                    or settings['sandbox']['type'] != 'readOnly'):
                raise ValueError('Unexpected Codex permissions')
            session = job.session = settings['thread']['id']
            write(proc, id=3, method='turn/start', params={'threadId': session,
                  'input': [{'type': 'text', 'text': prompt}]})
        elif msg.get('id') == 3:
            turn = msg['result']['turn']['id']
            job.interrupt = lambda: write(proc, id=next(ids), method='turn/interrupt',
                                          params={'threadId': session, 'turnId': turn})
            job.steer = lambda text: write(proc, id=next(ids), method='turn/steer', params={
                'threadId': session, 'expectedTurnId': turn, 'input': [{'type': 'text', 'text': text}]})
        elif method == 'turn/plan/updated':
            progress('\n'.join(f"[{step['status']}] {step['step']}" for step in p['plan']))
        elif method in ('item/commandExecution/outputDelta', 'item/fileChange/outputDelta'):
            streamed.add(p['itemId'])
            progress(p['delta'], append=True)
        elif method == 'item/fileChange/patchUpdated':
            changes[p['itemId']] = p['changes']
        elif method in ('item/started', 'item/completed'):
            item = p['item']
            kind = item['type']
            done = method == 'item/completed'
            if kind == 'commandExecution':
                if not done:
                    progress(f"{item.get('cwd', cwd)} $ {item['command']}\n")
                else:
                    if item.get('aggregatedOutput') and item.get('id') not in streamed:
                        progress(item['aggregatedOutput'])
                    status = item.get('status', 'finished')
                    progress(f"{status} · exit {item['exitCode']}" if item.get('exitCode') is not None else status)
            elif kind == 'fileChange':
                changes[item['id']] = item.get('changes') or changes.get(item['id'], [])
                for change in changes[item['id']]:
                    progress(f"{change['kind']['type']} {change['path']} · {item.get('status', '')}")
                    if done and change.get('diff'):
                        progress(change['diff'])
            elif kind == 'agentMessage' and done:
                if item.get('phase') == 'commentary':
                    progress(item['text'])
                else:
                    answer = item['text']
            elif kind in ('mcpToolCall', 'webSearch', 'dynamicToolCall'):
                progress(f"{kind} · {item.get('tool') or item.get('query') or ''} · {item.get('status', '')}")
        elif method == 'turn/completed':
            job.steer = None
            if p['turn']['status'] == 'interrupted':
                return session, answer or 'Interrupted.'
            if p['turn']['status'] != 'completed':
                progress((p['turn'].get('error') or {}).get('message', 'Codex turn failed.'))
                raise ValueError('Turn failed')
            return session, answer or 'Done.'
    raise EOFError


def claude(proc, job, prompt, approve, progress, ask):
    tools = {}
    commentary = []
    sent = done = 0

    def steer(text):
        nonlocal sent
        sent += 1
        write(proc, type='user', message={'role': 'user', 'content': text})

    steer(prompt)
    job.steer = steer
    job.interrupt = lambda: write(proc, type='control_request', request_id='interrupt',
                                  request={'subtype': 'interrupt'})
    for line in proc.stdout:
        msg = json.loads(line)
        job.session = msg.get('session_id') or job.session
        if msg['type'] == 'control_request':
            req = msg['request']
            tool = req.get('tool_name')
            result = dict(behavior='deny', message='Permission denied')
            if req['subtype'] == 'can_use_tool':
                params = req['input']
                if tool == 'AskUserQuestion':
                    answers = {}
                    for question in params['questions']:
                        reply = ask(question)
                        if not reply:
                            break
                        answers[question['question']] = reply
                    else:
                        result = dict(behavior='allow', updatedInput={**params, 'answers': answers})
                elif tool and approve({'tool': tool, 'input': params}):
                    result = dict(behavior='allow', updatedInput=params)
            write(proc, type='control_response', response=dict(subtype='success',
                  request_id=msg['request_id'], response=result))
        elif msg['type'] == 'assistant':
            for block in msg['message']['content']:
                if block['type'] == 'text':
                    commentary.append(block['text'])
                elif block['type'] == 'tool_use':
                    if commentary:
                        progress('\n'.join(commentary))
                        commentary.clear()
                    name, params = block['name'], block['input']
                    tools[block['id']] = name
                    if name == 'Bash':
                        progress('$ ' + params.get('command', ''))
                    elif name != 'AskUserQuestion':
                        target = params.get('file_path') or params.get('path', '')
                        progress(f"{name} {target} {params.get('pattern', '')}".rstrip())
        elif msg['type'] == 'user':
            for block in msg['message']['content']:
                if not isinstance(block, dict) or block.get('type') != 'tool_result':
                    continue
                name = tools.pop(block['tool_use_id'], 'Tool')
                content = block.get('content', '')
                if isinstance(content, list):
                    content = '\n'.join(part.get('text', '') for part in content if part.get('type') == 'text')
                status = 'error' if block.get('is_error') else 'done'
                progress(f'{name} · {status}')
                if content and (name in ('Bash', 'Edit', 'Write', 'Glob', 'Grep') or status == 'error'):
                    progress(content)
        elif msg['type'] == 'result':
            done += 1
            if job.interrupted:
                return msg['session_id'], 'Interrupted.'
            if done < sent:
                progress(msg.get('result'))
                continue
            job.steer = None
            if msg.get('is_error') or msg['subtype'] != 'success':
                progress(msg.get('result') or 'Claude turn failed.')
                raise ValueError('Turn failed')
            return msg['session_id'], msg.get('result') or 'Done.'
    raise EOFError


def run(job, root, agent, prompt, session, approve, progress, ask):
    if root.resolve(strict=True) != root or not root.is_dir():
        raise OSError('Project changed')
    if agent == 'codex':
        args = ['codex', 'app-server', '--stdio', '-c', 'features.default_mode_request_user_input=true']
    else:
        args = ['claude', '-p', '--verbose', '--permission-mode', 'manual',
                '--permission-prompt-tool', 'stdio', '--input-format', 'stream-json',
                '--output-format', 'stream-json', '--settings',
                json.dumps({'permissions': {'ask': ['Bash', 'Edit', 'Write'],
                                             'deny': ['Read(~/.claude/.credentials.json)']}})]
        if session:
            args.extend(['--resume', session])
    env = {k: v for k, v in os.environ.items() if k in
           ('PATH', 'HOME', 'USER', 'LANG', 'SHELL', 'TERM', 'LC_ALL', 'XDG_RUNTIME_DIR')}
    with subprocess.Popen(args, cwd=root, env=env, start_new_session=True,
                          stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                          text=True, encoding='utf-8') as proc:
        job.proc = proc
        timer = threading.Timer(TIMEOUT, job.stop)
        timer.start()
        try:
            if job.stopped.is_set():
                return None, 'Stopped.'
            if agent == 'codex':
                return codex(proc, job, str(root), prompt, session, approve, progress, ask)
            return claude(proc, job, prompt, approve, progress, ask)
        except (EOFError, BrokenPipeError, ValueError, KeyError, TypeError):
            if job.stopped.is_set():
                return None, 'Stopped or timed out.'
            return None, f'{agent} session failed. Check CLI version, login and connection. Use !new to reset.'
        finally:
            timer.cancel()
            job.stop()
