# SPDX-License-Identifier: Apache-2.0
"""Personal Slack Socket Mode bridge for local coding agents."""
from collections import OrderedDict
import fcntl
from getpass import getpass
import json
import stat
import os
from pathlib import Path
import re
import secrets
import signal
import sys
import tempfile
import threading
import time
from xml.sax.saxutils import unescape

AGENTS = ('codex', 'claude')


def validate(config):
    slack = config['slack']
    team = slack.get('workspace_id')
    users = slack.get('member_ids')
    if not isinstance(team, str) or not re.fullmatch('T[A-Z0-9]+', team):
        raise ValueError('Set workspace_id to your Slack Workspace ID (T...)')
    if not isinstance(users, list) or not users or not all(
            isinstance(user, str) and re.fullmatch('[UW][A-Z0-9]+', user) for user in users):
        raise ValueError('Set member_ids to a list of Slack Member IDs, e.g. ["U0123456789"]')
    return config


def parse_config(text):
    try:
        import tomllib
    except ImportError:
        try:
            import tomli as tomllib
        except ImportError:
            raise ImportError('Use Python 3.11+ or install python3-tomli') from None
    return tomllib.loads(text)


def load_config():
    path = Path(os.getenv('XDG_CONFIG_HOME', Path.home() / '.config')) / 'lazyvim-slack/config.toml'
    with os.fdopen(os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK), 'rb') as source:
        info = os.fstat(source.fileno())
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid() or info.st_mode & 0o077:
            raise ValueError(f'{path} must be a private file owned by you (chmod 600)')
        text = source.read().decode()
    config = validate(parse_config(text))
    for name in AGENTS:
        config.setdefault(name, {})
    config['_source'] = path, text
    return config


class Job:
    def __init__(self, key):
        self.key = key
        self.stopped = threading.Event()
        self.proc = None
        self.decision = threading.Event()
        self.code = None
        self.approved = False
        self.waiting = False
        self.question_ts = None
        self.reply = None
        self.session = None
        self.steer = None
        self.interrupt = None
        self.interrupted = False

    def stop(self):
        self.stopped.set()
        self.decision.set()
        if self.proc and self.proc.poll() is None:
            try:
                os.killpg(self.proc.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass


class Bridge:
    def __init__(self, config):
        self.team = config['slack']['workspace_id']
        self.users = config['slack']['member_ids']
        self.cwd = Path.cwd().resolve()
        self.bots = {}
        self.state = None
        self.jobs = {}
        self.sessions = OrderedDict()
        self.seen = OrderedDict()
        self.lock = threading.Lock()

    def route(self, request, bot):
        data = request.payload
        if request.type != 'events_api' or data.get('team_id') != self.team or data.get('is_ext_shared_channel'):
            return
        event = data.get('event', {})
        user, channel = event.get('user'), event.get('channel', '')
        if event.get('bot_id') or event.get('subtype') or user == bot or user not in self.users:
            return
        text = event.get('text', '').strip()
        mention = event.get('type') == 'app_mention' and channel.startswith(('C', 'G'))
        if mention:
            if not re.search(rf'<@{bot}(?:\|[^>]*)?>', text):
                return
            text = re.sub(rf'^<@{bot}(?:\|[^>]*)?>', '', text).strip()
        elif event.get('type') != 'message' or event.get('channel_type') != 'im' or not channel.startswith('D'):
            return
        identity = data['event_id']
        thread = event.get('thread_ts', '')
        with self.lock:
            if identity in self.seen:
                return
            self.seen[identity] = None
            if len(self.seen) > 1024:
                self.seen.popitem(last=False)
        text = re.sub(r'<@([UWB][A-Z0-9]+)(?:\|[^>]*)?>',
                      lambda m: f'@{self.bots[m[1]]}' if m[1] in self.bots else m[0], text)
        return (user, channel, thread, str(self.cwd)), unescape(text)

    def ask(self, job, question, send):
        import slack_cli
        choices = question.get('options') or []
        lines = [question['question']]
        for number, option in enumerate(choices, 1):
            lines.append(f"{number}. {option['label']} — {option.get('description', '')}")
        lines.append('Reply here within 5 minutes. Do not send secrets.')
        with self.lock:
            if job.stopped.is_set():
                return
            job.decision.clear()
            job.reply = None
            job.waiting = True
        try:
            job.question_ts = send(slack_cli.clean('\n'.join(lines)))
            job.decision.wait(300)
        finally:
            with self.lock:
                job.waiting = False
                job.question_ts = None
        if not job.reply or job.stopped.is_set():
            return
        if choices:
            numbers = job.reply.split(',') if question.get('multiSelect') else [job.reply]
            labels = {str(i): option['label'] for i, option in enumerate(choices, 1)}
            if all(n.strip() in labels for n in numbers):
                return ', '.join(labels[n.strip()] for n in numbers)
        return job.reply

    def confirm(self, job, agent, detail, send):
        import slack_cli
        body = json.dumps(detail, indent=2)
        if slack_cli.clean(body) != body:
            send('Potential secret in approval request. Denied. Use a local credential reference instead.')
            return False
        if len(body) > 2500:
            send('Request too large to review safely. Denied. Ask for a smaller step.')
            return False
        with self.lock:
            if job.stopped.is_set():
                return False
            job.approved = False
            job.decision.clear()
            job.code = secrets.token_hex(8)
            job.expires = time.monotonic() + 300
        try:
            send(f'{agent} · native · {job.key[3]} · Approve once within 5 minutes?\n{body}',
                 job.code)
            job.decision.wait(300)
        finally:
            with self.lock:
                job.code = None
        allowed = job.approved and not job.stopped.is_set()
        send('Approved once.' if allowed else 'Denied, stopped or expired.')
        return allowed

    def decide(self, agent, data):
        if data.get('type') != 'block_actions' or data.get('team', {}).get('id') != self.team:
            return
        user = data.get('user', {}).get('id')
        channel = data.get('channel', {}).get('id', '')
        actions = data.get('actions', [])
        if user not in self.users or not channel.startswith(('D', 'C', 'G')) or len(actions) != 1:
            return
        action = actions[0]
        if action.get('action_id') not in ('approve_once', 'reject_once'):
            return
        with self.lock:
            job = self.jobs.get(agent)
            if (not job or job.key[:2] != (user, channel) or not job.code
                    or job.code != action.get('value') or job.decision.is_set()
                    or time.monotonic() >= job.expires):
                return
            job.approved = action['action_id'] == 'approve_once'
            job.decision.set()

    def control(self, agent, key, text):
        user, channel, thread, directory = key
        cmd, _, arg = text.partition(' ')
        if user not in self.users:
            return 'Access denied.'
        if cmd == '!new':
            if any(job.key == key for job in self.jobs.values()):
                return 'Stop the running job first.'
            self.sessions.pop((agent, key), None)
            return 'Conversation reset.'
        if cmd in ('!status', '!stop'):
            job = self.jobs.get(agent)
            if not job or job.key[:2] != key[:2] or job.key[3] != directory:
                return f'{agent} idle in {directory}.'
            if cmd == '!stop':
                job.interrupted = True
                job.decision.set()
                try:
                    job.interrupt()
                except (TypeError, OSError, ValueError):
                    job.stop()
                    return 'Stopping.'
                timer = threading.Timer(10, job.stop)
                timer.daemon = True
                timer.start()
                return 'Interrupting. The conversation is kept.'
            state = 'waiting for your reply' if job.waiting else 'waiting for approval' if job.code else 'running'
            return f'{agent} {state} in {directory}.'
        if not text or cmd.startswith('!'):
            return 'Describe the task and directory, or use !status, !stop or !new.'

    def answer(self, agent, key, text, send, update=None, ts=None):
        import slack_cli
        session_key = agent, key
        with self.lock:
            active = self.jobs.get(agent)
            if (active and active.waiting and not active.decision.is_set() and text and not text.startswith('!')
                    and active.key[:2] == key[:2] and active.key[3] == key[3]
                    and key[2] in (active.key[2], active.question_ts)
                    and ts and active.question_ts and float(ts) > float(active.question_ts)):
                active.reply = text
                active.decision.set()
                return
            message = self.control(agent, key, text)
            steer = active.steer if active and active.key == key and not active.interrupted else None
            if not message and active and not steer:
                message = 'Agent is busy. Try again later.'
            if not message and not steer:
                job = self.jobs[agent] = Job(key)
                session = self.sessions.get(session_key)
        if message:
            send(message)
            return
        if steer:
            try:
                steer(text)
                send(f'Sent to the running {agent} turn.')
            except (OSError, ValueError):
                send('Could not deliver. Send it again after the turn.')
            return
        ticking = threading.Event()
        try:
            title = f'{agent} · {key[3]} · native'
            ts = send(f'{title} · working…')
            if job.stopped.is_set():
                return
            log = ''
            state = 'working…'
            started = time.monotonic()
            view = threading.Lock()
            push = threading.Lock()

            def show(new_state=None):
                nonlocal state
                with push:
                    with view:
                        state = new_state or state
                        current, header, body = ts, state, log
                    if update and current:
                        minutes, seconds = divmod(int(time.monotonic() - started), 60)
                        update(current, f'{title} · {header} {minutes}m{seconds:02d}s\n{slack_cli.clean(body)}')

            def progress(text, append=False):
                nonlocal log
                if not text:
                    return
                with view:
                    log += ('' if append or not log or log.endswith('\n') else '\n') + text
                    if len(log) > 12000:
                        _, newline, rest = log[-11998:].partition('\n')
                        kept = rest if newline else log[-11998:]
                        marks = re.findall(r'-----(BEGIN|END) [^-]*PRIVATE KEY-----', log[:len(log) - len(kept)])
                        if marks and marks[-1] == 'BEGIN':
                            kept = '-----BEGIN PRIVATE KEY-----\n' + kept
                        log = '…\n' + kept

            def tick():
                while not ticking.wait(3):
                    show()

            def resume():
                nonlocal ts
                show('continued below')
                if not job.stopped.is_set():
                    new_ts = send(f'{title} · working…')
                    with view:
                        ts = new_ts
                show('working…')

            def approve(detail):
                show('waiting for approval')
                allowed = self.confirm(job, agent, detail, send)
                resume()
                return allowed

            def ask(question):
                show('waiting for your reply')
                reply = self.ask(job, question, send)
                resume()
                return reply

            threading.Thread(target=tick, daemon=True).start()
            prompt = text
            if any(f'@{name}' in text for name in self.bots.values()):
                prompt = f'You are @{agent.capitalize()} in this Slack conversation.\n{text}'
            resumed = session
            session, reply = slack_cli.run(job, self.cwd, agent, prompt, session,
                                           approve, progress, ask)
            if agent == 'claude' and job.session and job.session != resumed and self.state:
                with (self.state / 'claude-sessions').open('a') as listing:
                    listing.write(job.session + '\n')
            if job.session or session:
                with self.lock:
                    self.sessions[session_key] = job.session or session
                    self.sessions.move_to_end(session_key)
                    if len(self.sessions) > 64:
                        self.sessions.popitem(last=False)
            ticking.set()
            show('interrupted' if job.interrupted else 'finished' if session else 'stopped or failed')
            send(slack_cli.clean(reply) or 'No output.', markdown=True)
        except OSError:
            send(f'Could not run {agent}. Check the directory, executable and permissions.')
        finally:
            ticking.set()
            with self.lock:
                del self.jobs[agent]


def credentials(config, selected):
    apps = []
    for name in AGENTS:
        if selected not in (None, 'both', name):
            continue
        section = config.get(name, {})
        if not isinstance(section, dict):
            raise ValueError(f'Expected a [{name}] section')
        if selected is None and not any(section.values()):
            continue
        tokens = []
        for field, prefix in [('app_token', 'xapp-'), ('bot_token', 'xoxb-')]:
            token = section.get(field, '')
            if token == '' and selected:
                token = getpass(f'{name} {field} ({prefix}..., saved to config.toml after connection): ').strip()
            if not isinstance(token, str) or not re.fullmatch(prefix + r'[A-Za-z0-9._-]+', token):
                raise ValueError(f'Set {name}.{field} to a {prefix} token in config.toml')
            tokens.append(token)
        apps.append((name, *tokens))
    if not apps:
        raise ValueError('Set Slack app and bot tokens in config.toml')
    if len(apps) == 2 and (apps[0][1] == apps[1][1] or apps[0][2] == apps[1][2]):
        raise ValueError('Use distinct Slack apps for Codex and Claude')
    return apps


def save_tokens(config, name, app_token, bot_token):
    section = config[name]
    missing = {key: token for key, token in [('app_token', app_token), ('bot_token', bot_token)]
               if not section.get(key)}
    if not missing:
        return
    path, original = config['_source']
    expected = parse_config(original)
    expected.setdefault(name, {}).update(missing)
    lines = original.splitlines(keepends=True)
    start = None
    for i, line in enumerate(lines):
        if line.lstrip().startswith('['):
            if start is not None:
                break
            if re.fullmatch(rf'\s*\[\s*{name}\s*\]\s*(?:#.*)?', line.rstrip()):
                start = i + 1
        elif start is not None:
            match = re.match(r"""\s*(app_token|bot_token)\s*=\s*(?:""|'')""", line)
            if match and match[1] in missing:
                token = missing.pop(match[1])
                lines[i] = line[:match.end()-2] + json.dumps(token) + line[match.end():]
    if start is None:
        lines.append(f'\n[{name}]\n')
        start = len(lines)
    if missing:
        lines.insert(start, '\n' + ''.join(f'{key} = "{value}"\n' for key, value in missing.items()))
    updated = ''.join(lines)
    if parse_config(updated) != expected:
        raise ValueError('Use standard token sections in config.toml')
    with tempfile.TemporaryDirectory(dir=path.parent) as directory:
        temp = Path(directory) / 'config.toml'
        temp.touch(mode=0o600)
        temp.write_bytes(updated.encode())
        if path.is_symlink() or path.read_bytes() != original.encode():
            raise ValueError('config.toml changed during login')
        temp.replace(path)
    config['_source'] = path, updated
    section.update(app_token=app_token, bot_token=bot_token)
    print(f'[{name}] Tokens saved to config.toml.', flush=True)


def escape(text, code=False):
    text = text.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')
    return text.replace('```', '`\u200b``') if code else text


def chunks(text, size=2900):
    while text:
        cut = len(text) if len(text) <= size else text.rfind('\n', 0, size) + 1
        if not cut:
            cut = size
            amp = text.rfind('&', size - 5, size)
            if amp > text.rfind(';', size - 5, size):
                cut = amp
        yield text[:cut]
        text = text[cut:]


def connect(bridge, agent, app_token, bot_token):
    from slack_sdk import WebClient
    from slack_sdk.errors import SlackClientError
    from slack_sdk.http_retry.builtin_handlers import RateLimitErrorRetryHandler
    from slack_sdk.socket_mode import SocketModeClient
    from slack_sdk.socket_mode.response import SocketModeResponse

    web = WebClient(token=bot_token, timeout=10)
    web.retry_handlers.append(RateLimitErrorRetryHandler(max_retry_count=1))
    auth = web.auth_test()
    if auth['team_id'] != bridge.team:
        raise ValueError('Slack token belongs to another team')
    bridge.bots[auth['user_id']] = agent.capitalize()
    client = SocketModeClient(app_token=app_token, web_client=web)

    def receive(socket, request):
        socket.send_socket_mode_response(SocketModeResponse(envelope_id=request.envelope_id))
        if request.type == 'interactive':
            bridge.decide(agent, request.payload)
            return
        route = bridge.route(request, auth['user_id'])
        if not route:
            return
        key, text = route
        _, channel, thread, _ = key

        def update(ts, text):
            header, _, log = text.partition('\n')
            blocks = [{'type': 'section', 'text': {'type': 'plain_text', 'text': header}}]
            blocks += [{'type': 'section', 'text': {'type': 'mrkdwn', 'text': f'```{chunk}```'}}
                       for chunk in chunks(escape(log, code=True)) if chunk.strip()]
            try:
                web.chat_update(channel=channel, ts=ts, text=escape(header), mrkdwn=False, parse='none', blocks=blocks)
            except (SlackClientError, OSError):
                print('Could not refresh Slack progress.', file=sys.stderr)

        def send(reply, approval=None, markdown=False):
            parts = chunks(escape(reply)) if markdown else (reply[i:i + 2900] for i in range(0, len(reply), 2900))
            for chunk in parts:
                kind = 'mrkdwn' if markdown else 'plain_text'
                options = dict(channel=channel, text=chunk, mrkdwn=False, parse='none',
                               blocks=[{'type': 'section', 'text': {'type': kind, 'text': chunk}}])
                if approval:
                    options['blocks'].append({'type': 'actions', 'elements': [
                        dict(type='button', action_id=action, value=approval, style=style,
                             text={'type': 'plain_text', 'text': label})
                        for action, label, style in [('approve_once', 'Approve once', 'primary'),
                                                     ('reject_once', 'Reject', 'danger')]]})
                result = web.chat_postMessage(thread_ts=thread or None, unfurl_links=False,
                                              unfurl_media=False, **options)
            return result['ts']

        try:
            if not channel.startswith('D'):
                info = web.conversations_info(channel=channel)['channel']
                if info.get('is_shared') or info.get('is_ext_shared') or info.get('is_org_shared') or info.get('is_mpim'):
                    return
            bridge.answer(agent, key, text, send, update, request.payload.get('event', {}).get('ts'))
        except (SlackClientError, OSError) as error:
            print(f'Slack delivery failed ({type(error).__name__}). Check app scopes and membership.', file=sys.stderr)

    client.socket_mode_request_listeners.append(receive)
    return client


def open_socket(client):
    ready = threading.Event()

    def on_message(socket, message, raw):
        if message.get('type') == 'hello':
            ready.set()

    client.message_listeners.append(on_message)
    client.connect()
    if not ready.wait(timeout=15) or not client.is_connected():
        raise ValueError('No active Slack connection confirmed. Check Socket Mode and your network.')


def main(selected=None):
    signal.signal(signal.SIGTERM, lambda signum, _: sys.exit(128 + signum))
    config = load_config()
    try:
        apps = credentials(config, selected)
    except (KeyboardInterrupt, EOFError):
        sys.exit('\nSlack login cancelled.')
    print('Slack IDs and tokens received successfully.', flush=True)
    bridge = Bridge(config)
    state = Path(os.getenv('XDG_STATE_HOME', Path.home() / '.local/state')) / 'lazyvim-slack'
    state.mkdir(mode=0o700, parents=True, exist_ok=True)
    bridge.state = state
    with (state / 'bridge.lock').open('a') as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        from slack_sdk.errors import SlackClientError
        clients = []
        try:
            for name, app_token, bot_token in apps:
                print(f'[{name}] Connecting to Slack... Ctrl+C to cancel.', flush=True)
                field = 'bot_token'
                try:
                    client = connect(bridge, name, app_token, bot_token)
                    clients.append(client)
                    field = 'app_token and Socket Mode'
                    open_socket(client)
                except (SlackClientError, OSError) as error:
                    raise ValueError(f'{name} connection failed ({type(error).__name__}). '
                                     f'Check {field} and your network.') from error
                except ValueError as error:
                    raise ValueError(f'{name}: {error}') from error
                print(f'[{name}] Connected to Slack ({bridge.team}).', flush=True)
                if selected:
                    try:
                        save_tokens(config, name, app_token, bot_token)
                    except (OSError, ValueError):
                        print(f'[{name}] Tokens not saved. Check config.toml and permissions.', file=sys.stderr)
            print(f'CLI starting directory: {bridge.cwd}', flush=True)
            print('Native access enabled for authorized DMs and channel mentions.', flush=True)
            print('Listening for Slack messages. Stop with Ctrl+C.', flush=True)
            threading.Event().wait()
        except (KeyboardInterrupt, EOFError):
            pass
        finally:
            print('\nStopping Slack bridge...', flush=True)
            with bridge.lock:
                for job in bridge.jobs.values():
                    job.stop()
            for client in clients:
                client.close()
            print('Slack bridge stopped.', flush=True)


if __name__ == '__main__':
    try:
        main(sys.argv[1] if len(sys.argv) > 1 else None)
    except KeyboardInterrupt:
        sys.exit('\nSlack bridge interrupted.')
    except BlockingIOError:
        sys.exit('Bridge already running.')
    except (ValueError, KeyError, TypeError, OSError, ImportError) as error:
        sys.exit(f'Check Slack configuration: {error}')
