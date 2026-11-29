#!/usr/bin/env python3
"""Check that a tag, app, widget, and Cargo manifest agree before using signing keys."""
import os
import plistlib
import re
import tomllib
from pathlib import Path

root = Path(__file__).resolve().parent.parent
version = tomllib.loads((root / 'Cargo.toml').read_text())['package']['version']
if not re.fullmatch(r'\d+\.\d+\.\d+', version):
    raise SystemExit('Cargo version must be a stable semantic version.')
for name in ('Info.plist', 'widget/Info.plist'):
    with (root / name).open('rb') as f:
        if plistlib.load(f).get('CFBundleShortVersionString') != version:
            raise SystemExit(f'{name} version does not match Cargo.toml.')
if os.environ.get('GITHUB_EVENT_NAME') == 'push' and os.environ.get('GITHUB_REF_NAME') != f'v{version}':
    raise SystemExit('Tag must match the app version.')
print(f'Release version {version} is consistent.')
