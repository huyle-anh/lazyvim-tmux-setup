#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Configure credentials and launch the installed Slack bridge."""
import argparse
import os
from pathlib import Path
import re
import sys

CONFIG_TEMPLATE = """[slack]
workspace_id = ""  # Workspace ID (T...)
member_ids = []    # Member IDs, e.g. ["U0123456789"]

[codex]
app_token = ""     # xapp-...
bot_token = ""     # xoxb-...

[claude]
app_token = ""     # xapp-...
bot_token = ""     # xoxb-...
"""


def init_config(directory):
    directory.mkdir(parents=True, exist_ok=True, mode=0o700)
    try:
        fd = os.open(directory / 'config.toml', os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    except FileExistsError:
        return
    with os.fdopen(fd, 'w') as template:
        template.write(CONFIG_TEMPLATE)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('agent', choices=('codex', 'claude', 'both'), default='both', nargs='?',
                        help='agents to connect (default: %(default)s)')
    agent = parser.parse_args().agent
    app = Path.home() / '.local/bin/lazyvim-slack'
    if not app.is_file():
        parser.error('Install the bridge first with ./setup.sh --slack')
    config = Path(os.getenv('XDG_CONFIG_HOME', Path.home() / '.config')) / 'lazyvim-slack/config.toml'
    init_config(config.parent)
    initial = config.read_text()
    if initial == CONFIG_TEMPLATE:
        team = input('Workspace ID (T...): ').strip()
        user = input('Member ID (U...): ').strip()
        if not re.fullmatch('T[A-Z0-9]+', team) or not re.fullmatch('[UW][A-Z0-9]+', user):
            parser.error('Invalid workspace or member ID')
        settings = initial.replace('workspace_id = ""', f'workspace_id = "{team}"')
        settings = settings.replace('member_ids = []', f'member_ids = ["{user}"]')
        with config.open('r+') as out:
            if out.read() != initial:
                parser.error('Configuration changed. Restart slack-connect.')
            out.seek(0)
            out.write(settings)
            out.truncate()
    print(f'Using {config}', flush=True)
    os.execv(sys.executable, [sys.executable, str(app), agent])


if __name__ == '__main__':
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        sys.exit('\nSlack setup cancelled.')
