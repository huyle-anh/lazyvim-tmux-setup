# SPDX-License-Identifier: Apache-2.0
"""Local GitHub fixture: PR/template reads and a simulated first Issue creation."""
import json
import os
from pathlib import Path
import sys
import time

args = sys.argv[1:]
created_issue = Path(os.environ['OCTO_TEST_LOG']).with_name('created-issue.json')
with Path(os.environ['OCTO_TEST_LOG']).open('a') as log:
    log.write(json.dumps(args) + '\n')
if args == ['--version'] or args == ['version']:
    print('gh version 2.108.0')
elif args[:2] == ['auth', 'status']:
    print("github.com\n  Logged in to github.com account fixture\n  Token scopes: 'repo', 'read:org'")
elif args[:3] == ['config', 'get', 'user']:
    if os.environ.get('OCTO_TEST_CONFIG_USER_MISSING') == '1':
        sys.exit(1)
    print('fixture')
elif args[:2] == ['api', 'graphql']:
    query = next((arg.removeprefix('query=') for arg in args if arg.startswith('query=')), '')
    if 'mutation' in query:
        if ('createIssue(input: $input)' not in query or
                'input[repositoryId]=R_zero_issues_fixture' not in args or
                'input[title]=First issue fixture' not in args or created_issue.exists()):
            sys.exit('Unexpected mutation in local GitHub fixture')
        issue = {
            '__typename': 'Issue', 'id': 'I_first_fixture', 'number': 1,
            'title': 'First issue fixture', 'body': 'No description provided.',
            'state': 'OPEN', 'stateReason': None, 'issueType': None,
            'createdAt': '2026-12-18T00:00:00Z', 'updatedAt': '2026-12-18T00:00:00Z',
            'lastEditedAt': None, 'closedAt': None, 'includesCreatedEdit': False,
            'url': 'https://github.com/setup-test/zero-issues/issues/1',
            'viewerDidAuthor': True, 'viewerCanUpdate': True, 'author': {'login': 'fixture'},
            'repository': {'nameWithOwner': 'setup-test/zero-issues'}, 'milestone': None,
            'participants': {'nodes': []}, 'reactionGroups': [],
            'timelineItems': {'nodes': []}, 'labels': {'nodes': []}, 'assignees': {'nodes': []},
        }
        created_issue.write_text(json.dumps(issue))
        print(json.dumps(issue))
        sys.exit(0)
    if '.data.repository.id' in args:
        print('R_zero_issues_fixture')
        sys.exit(0)
    if any('issueTemplates' in arg for arg in args):
        if 'name=unavailable' in args:
            print(json.dumps({'data': {'repository': None}, 'errors': [{'type': 'NOT_FOUND'}]}))
            print("gh: Could not resolve to a Repository with the name 'setup-test/unavailable'.", file=sys.stderr)
            sys.exit(1)
        if 'name=repository-null' in args:
            print('null')
            sys.exit(0)
        templates = {'pullRequestTemplates': []}
        if 'name=templates-null' in args:
            templates['issueTemplates'] = None
        elif 'name=templates-empty' in args:
            templates['issueTemplates'] = []
        elif 'name=templates-present' in args:
            templates['issueTemplates'] = [{'name': 'Bug report', 'about': 'Report a bug',
                                           'title': 'Bug: ', 'body': 'Describe the problem'}]
        print(json.dumps(templates))
        sys.exit(0)
    values = dict(arg.split('=', 1) for arg in args if '=' in arg and not arg.startswith('query='))
    name, cursor = values.get('name', ''), values.get('endCursor', '')
    if name.startswith('paged') or 'search(query:' in query:
        is_search = 'search(query:' in query
        prompt = values.get('prompt', '')
        kind = 'pr' if ('pullRequests(' in query or 'is:pr' in prompt) else 'issue'
        repo = prompt.split('repo:', 1)[1].split()[0] if is_search else 'setup-test/' + name
        start = int(cursor.removeprefix('cursor-')) if cursor else 0
        bulk_search = is_search and 'many-results' in prompt
        total = (1005 if bulk_search else 1) if is_search else (0 if name == 'paged-empty' else 205)
        if name == 'paged-delay' and cursor:
            time.sleep(0.2)
        if name == 'paged-failure' and cursor:
            marker = created_issue.with_name('page-failure-once')
            if not marker.exists():
                marker.touch()
                print('Temporary GitHub failure', file=sys.stderr)
                sys.exit(1)
        if name == 'paged-malformed':
            print(json.dumps({'data': {'repository': None}}))
            sys.exit(0)
        nodes = []
        for index in range(start, min(start+100, total)):
            number = 825 if is_search and not bulk_search else 1000-index
            nodes.append({
                '__typename': 'PullRequest' if kind == 'pr' else 'Issue', 'number': number,
                'title': 'old-target' if is_search or index == 175 else f'{kind} fixture {number}',
                'url': f'https://github.com/{repo}/' + ('pull/' if kind == 'pr' else 'issues/') + str(number),
                'state': 'OPEN', 'isDraft': False, 'headRefName': 'feature',
                'repository': {'nameWithOwner': repo},
            })
        next_page = start+100 < total
        if name == 'paged-duplicate' and start == 100:
            nodes[0].update(number=1000, title='pr fixture 1000', url=f'https://github.com/{repo}/pull/1000')
        end_cursor = 'cursor-' + str(start+100) if next_page else None
        if name == 'paged-bad-cursor':
            end_cursor = cursor or None
        connection = {'nodes': nodes, 'pageInfo': {'hasNextPage': next_page, 'endCursor': end_cursor}}
        connection['issueCount' if is_search else 'totalCount'] = total
        result = {'search': connection} if is_search else {'repository': {'pullRequests' if kind == 'pr' else 'issues': connection}}
        print(json.dumps({'data': result}))
        sys.exit(0)
    print(json.dumps({'data': {'repository': {'pullRequests': {'totalCount': 1,
        'pageInfo': {'hasNextPage': False, 'endCursor': None}, 'nodes': [{
        '__typename': 'PullRequest', 'id': 'PR_fixture', 'number': 17,
        'title': 'Octo integration fixture', 'state': 'OPEN', 'isDraft': False,
        'url': 'https://github.com/setup-test/review-fixture/pull/17',
        'repository': {'nameWithOwner': 'setup-test/review-fixture'},
        'baseRefName': 'main', 'headRefName': 'feature', 'author': {'login': 'fixture'},
        'labels': {'nodes': []},
    }]}}}}))
elif args[:1] == ['api'] and 'repos/setup-test/zero-issues/issues' in args:
    print(json.dumps([json.loads(created_issue.read_text())] if created_issue.exists() else []))
elif args[:1] == ['api'] and 'repos/setup-test/zero-issues/contributors' in args:
    print('[]')
else:
    print('Unexpected GitHub CLI operation in isolated test: ' + repr(args), file=sys.stderr)
    sys.exit(1)
