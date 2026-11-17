"""Prepare Xcode framework stub identifiers and verify the final distribution app."""
import argparse
import os
from pathlib import Path
import plistlib
import re
import subprocess

from apple_bundle_versions import check_bundle_versions


def signature(path):
    result = subprocess.run(['/usr/bin/codesign', '-d', '--verbose=4', str(path)],
                            capture_output=True, text=True, check=True)
    return dict(re.findall(r'^([^=\n]+)=(.*)$', result.stderr, re.MULTILINE))


def frameworks(app):
    root = app.resolve(strict=True)
    folder = root / 'Frameworks'
    for framework in sorted(folder.glob('*.framework')):
        framework = framework.resolve(strict=True)
        if not framework.is_relative_to(root):
            raise RuntimeError('Framework resolves outside the application')
        with (framework / 'Info.plist').open('rb') as handle:
            info = plistlib.load(handle)
        identifier = info['CFBundleIdentifier']
        if not isinstance(identifier, str) or not identifier.strip():
            raise RuntimeError('Framework bundle identifier is missing')
        executable = (framework / info['CFBundleExecutable']).resolve(strict=True)
        if not executable.is_relative_to(framework):
            raise RuntimeError('Framework executable resolves outside its bundle')
        yield framework, identifier


def prepare(app):
    changed = check_bundle_versions(app, list(frameworks(app)), repair=True)
    for framework, expected in frameworks(app):
        current = signature(framework).get('Identifier')
        if current != expected or framework in changed:
            # Xcode 26 injects a linker-signed stub into static/codeless frameworks.
            # An unsigned archive leaves its temporary identifier (arm64-apple).
            # Cloud export preserves that designated requirement unless corrected here.
            subprocess.run(['/usr/bin/codesign', '--force', '--sign', '-',
                            '--identifier', expected, str(framework)], check=True)
            if signature(framework).get('Identifier') != expected:
                raise RuntimeError('Framework signature identifier was not corrected')
            print(f'Prepared framework signing identifier: {framework.name}', flush=True)
        else:
            print(f'Framework signing identifier already matches: {framework.name}', flush=True)
        subprocess.run(['/usr/bin/codesign', '--verify', '--strict', str(framework)], check=True)


def verify(app):
    check_bundle_versions(app, list(frameworks(app)))
    subprocess.run(['/usr/bin/codesign', '--verify', '--deep', '--strict', '--verbose=2', str(app)],
                   check=True)
    app_signature = signature(app)
    team = os.environ.get('APPLE_TEAM_ID')
    if not team or app_signature.get('TeamIdentifier') != team or app_signature.get('Signature') == 'adhoc':
        raise RuntimeError('Application does not have the expected distribution team signature')
    for framework, expected in frameworks(app):
        actual = signature(framework)
        if actual.get('Identifier') != expected or actual.get('TeamIdentifier') != team or actual.get('Signature') == 'adhoc':
            raise RuntimeError('Framework does not have the expected distribution signature: ' + framework.name)
        subprocess.run(['/usr/bin/codesign', '--verify', '--strict', str(framework)], check=True)
        print(f'Verified framework distribution signature: {framework.name}', flush=True)
    print('Distribution app and nested framework signatures verified.', flush=True)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('action', choices=['prepare', 'verify'])
    parser.add_argument('app', type=Path)
    args = parser.parse_args()
    {'prepare': prepare, 'verify': verify}[args.action](args.app)


if __name__ == '__main__':
    main()
