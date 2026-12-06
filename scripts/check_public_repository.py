"""Check tracked source and reachable Git history without logging secret values.

This is a publication guard, not proof that no vulnerability/secret can exist.
It intentionally ignores untracked local builds and never uploads reports.
"""
from __future__ import annotations

import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
import subprocess

ROOT = Path(__file__).resolve().parents[1]
TOP_FILES = {
    'AGENTS.md', 'README.md', 'LICENSE', 'COPYRIGHT.md', 'CONTRIBUTING.md',
    'SECURITY.md', 'THIRD_PARTY_NOTICES.md', 'pubspec.yaml', 'pubspec.lock',
    'analysis_options.yaml', 'requirements-tools.txt', 'app-update.json',
    '.gitignore', '.gitattributes', '.metadata',
}
TOP_DIRS = {'.github', 'android', 'assets', 'config', 'docs', 'integration_test',
            'lib', 'plugins', 'scripts', 'test'}
BAD_PARTS = {'.git', '.runtime', '.dart_tool', 'build', '.gradle', '.kotlin',
             '.idea', '.vscode', 'data', 'secrets', 'screenshots', '__pycache__',
             'deploy_server', 'pro', 'node_modules'}
LOCAL_ONLY_FILES = {'docs/PUBLICATION-AUDIT.md'}
BAD_SUFFIXES = {'.apk', '.aab', '.zip', '.7z', '.rar', '.cbz', '.epub', '.pdf',
                '.mp4', '.mp3', '.jks', '.keystore', '.clixml', '.dpapi',
                '.arcshelf-secrets', '.pem', '.p12', '.pfx', '.key', '.db',
                '.sqlite', '.sqlite3', '.log', '.har', '.hprof', '.dump',
                '.salive', '.pyc', '.bak', '.tmp', '.so', '.dex', '.class'}
TEXT_SUFFIXES = {'.dart', '.py', '.md', '.txt', '.yaml', '.yml', '.json',
                 '.xml', '.kt', '.java', '.kts', '.pro', '.properties', '.ps1',
                 '.bat', '.sha256'}
TOKEN_PATTERNS = {
    'private-key': rb'-----BEGIN (?:RSA |EC |DSA |OPENSSH |ENCRYPTED )?PRIVATE KEY-----',
    'github-token': rb'\b(?:gh[pousr]_[A-Za-z0-9]{36,255}|github_pat_[A-Za-z0-9_]{50,255})\b',
    'aws-access-key': rb'\b(?:AKIA|ASIA)[A-Z0-9]{16}\b',
    'google-api-key': rb'\bAIza[A-Za-z0-9_-]{35}\b',
    'slack-token': rb'\bxox[baprs]-[0-9A-Za-z-]{20,200}\b',
    'jwt': rb'\beyJ[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{15,}\.[A-Za-z0-9_-]{20,}\b',
}


def path_issues(name: str, data: bytes) -> list[str]:
    path = PurePosixPath(name)
    parts = {part.lower() for part in path.parts}
    errors = []
    if not path.parts or path.is_absolute() or '..' in path.parts:
        errors.append('unsafe-path')
    if len(path.parts) == 1:
        if name not in TOP_FILES:
            errors.append('unreviewed-root-file')
    elif path.parts[0] not in TOP_DIRS:
        errors.append('unreviewed-directory')
    if name in LOCAL_ONLY_FILES:
        errors.append('local-maintenance-record')
    if parts & BAD_PARTS or path.suffix.lower() in BAD_SUFFIXES:
        errors.append('private-or-generated-file')
    lowered = path.name.lower()
    if (lowered.startswith(('.env', 'credentials', 'cookies', 'id_rsa', 'id_ed25519'))
            or lowered in {'key.properties', 'local.properties', 'thumbs.db', '.ds_store'}):
        errors.append('private-configuration')
    png = name == 'test/fixtures/plugin_icon.png'
    jar = name == 'android/gradle/wrapper/gradle-wrapper.jar'
    project_icon = name == 'docs/assets/arcshelf-icon.svg'
    if png:
        if not data.startswith(b'\x89PNG\r\n\x1a\n') or len(data) > 1024 * 1024:
            errors.append('invalid-image-asset')
    elif project_icon:
        # Only this reviewed vector is allowed; this is not general SVG permission.
        if hashlib.sha256(data).hexdigest() != '9bb1fd0b127d9d8e418719ea91cfd6388b25581b2a878a2b6c23fcc332d22bd9':
            errors.append('invalid-project-icon')
    elif jar:
        if hashlib.sha256(data).hexdigest() != 'b3a875ddc1f044746e1b1a55f645584505f4a10438c1afea9f15e92a7c42ec13':
            errors.append('invalid-gradle-wrapper')
    elif path.suffix not in TEXT_SUFFIXES and name not in TOP_FILES and name not in {'android/gradlew', '.github/CODEOWNERS'} and path.name != '.gitignore':
        errors.append('unreviewed-file-type')
    elif b'\0' in data:
        errors.append('binary-in-text-file')
    if len(data) > 2 * 1024 * 1024:
        errors.append('oversized-source-file')
    return errors


def secret_issues(data: bytes) -> list[str]:
    return [name for name, pattern in TOKEN_PATTERNS.items() if re.search(pattern, data)]


def git(*args: str, root: Path = ROOT) -> bytes:
    return subprocess.run(['git', '-C', str(root), *args], check=True,
                          capture_output=True, timeout=90).stdout


def scan(root: Path = ROOT, *, history: bool = False) -> dict:
    names = [p.decode('utf-8') for p in git('ls-files', '-z', root=root).split(b'\0') if p]
    issues = []
    checked = 0
    for name in names:
        file = root / name
        if not file.exists():
            issues.append({'path': name, 'rule': 'missing-tracked-file-stage-deletions'})
            continue
        if file.is_symlink():
            issues.append({'path': name, 'rule': 'symlink-not-allowed'})
            continue
        data = file.read_bytes()
        checked += 1
        for rule in path_issues(name, data) + secret_issues(data):
            issues.append({'path': name, 'rule': rule})
    historical = 0
    if history:
        objects = git('rev-list', '--objects', '--all', root=root).splitlines()
        # Batch reading avoids a process per blob. No contents enter reports.
        process = subprocess.Popen(['git', '-C', str(root), 'cat-file', '--batch'],
                                   stdin=subprocess.PIPE, stdout=subprocess.PIPE)
        try:
            for record in objects:
                sha, _, name = record.partition(b' ')
                process.stdin.write(sha + b'\n'); process.stdin.flush()
                header = process.stdout.readline().split()
                if len(header) != 3:
                    raise ValueError('Unreadable Git object')
                kind, size = header[1], int(header[2])
                data = process.stdout.read(size)
                if process.stdout.read(1) != b'\n':
                    raise ValueError('Truncated Git object')
                if kind != b'blob':
                    continue
                historical += 1
                for rule in secret_issues(data):
                    issues.append({'path': name.decode('utf-8', 'replace'),
                                   'object': sha.decode(), 'rule': rule})
        finally:
            process.stdin.close(); process.stdout.close(); process.wait(timeout=15)
    return {'tracked_files': checked, 'historical_blobs': historical,
            'issues': issues, 'ok': not issues}


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--history', action='store_true')
    args = parser.parse_args()
    result = scan(history=args.history)
    print(json.dumps(result, ensure_ascii=True, indent=2))
    raise SystemExit(0 if result['ok'] else 1)
