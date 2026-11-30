#!/usr/bin/env python3
"""Check that a tag, app, widget, and Cargo manifest agree before using signing keys."""
import os
import base64
import plistlib
import re
import tomllib
from pathlib import Path

root = Path(__file__).resolve().parent.parent
version = tomllib.loads((root / 'Cargo.toml').read_text())['package']['version']
if not re.fullmatch(r'\d+\.\d+\.\d+', version):
    raise SystemExit('Cargo version must be a stable semantic version.')
builds = []
for name in ('Info.plist', 'widget/Info.plist'):
    with (root / name).open('rb') as f:
        info = plistlib.load(f)
        if info.get('CFBundleShortVersionString') != version:
            raise SystemExit(f'{name} version does not match Cargo.toml.')
        builds.append(info.get('CFBundleVersion', ''))
        if name == 'Info.plist':
            try:
                if len(base64.b64decode(info.get('SUPublicEDKey', ''), validate=True)) != 32:
                    raise ValueError()
            except ValueError:
                raise SystemExit('The Sparkle public key must be a valid Ed25519 key.')
if builds[0] != builds[1] or not re.fullmatch(r'\d+', builds[0]):
    raise SystemExit('App and widget must have the same numeric build number.')
if os.environ.get('GITHUB_EVENT_NAME') == 'push' and os.environ.get('GITHUB_REF_NAME') != f'v{version}':
    raise SystemExit('Tag must match the app version.')
print(f'Release version {version} is consistent.')
