#!/usr/bin/env python3
"""Create a signed Sparkle feed for one release architecture on a macOS runner."""
import argparse
import base64
import datetime as dt
import hmac
import os
import plistlib
import re
import subprocess
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SPARKLE = 'http://www.andymatuschak.org/xml-namespaces/sparkle'
ET.register_namespace('sparkle', SPARKLE)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--arch', required=True, choices=('arm64', 'x86_64'))
    parser.add_argument('--archive', required=True, type=Path)
    parser.add_argument('--sign-tool', required=True, type=Path)
    parser.add_argument('--output', required=True, type=Path)
    parser.add_argument('--repository', default='ahmedhussainmv/usage-lens-mac')
    parser.add_argument('--app-info', type=Path, default=ROOT / 'Info.plist')
    parser.add_argument('--keychain-account', help='Use an existing local Sparkle Keychain key instead of the CI secret')
    args = parser.parse_args()
    if not re.fullmatch(r'[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+', args.repository):
        parser.error('Invalid repository name')
    if args.archive.name != f'Usage-Lens-macOS-{args.arch}.zip' or not args.archive.is_file():
        parser.error('The archive must match the requested architecture')
    with args.app_info.open('rb') as f:
        plist = plistlib.load(f)
    version, build = plist['CFBundleShortVersionString'], plist['CFBundleVersion']
    if not re.fullmatch(r'\d+\.\d+\.\d+', version) or not re.fullmatch(r'\d+', build):
        parser.error('The app version or build number is invalid')
    key = os.environ.pop('SPARKLE_ED_PRIVATE_KEY', '').strip()
    if args.keychain_account:
        if key:
            parser.error('Use either a Keychain account or SPARKLE_ED_PRIVATE_KEY')
        generate_keys = args.sign_tool.parent / 'generate_keys'
        public = subprocess.run([str(generate_keys), '--account', args.keychain_account, '-p'],
                                text=True, capture_output=True, check=True).stdout.strip()
    else:
        if not key:
            parser.error('SPARKLE_ED_PRIVATE_KEY is required')
        try:
            if len(base64.b64decode(key, validate=True)) != 32:
                raise ValueError()
        except ValueError:
            parser.error('The Sparkle signing key must be a base64-encoded Ed25519 seed')
        # Refuse to publish a feed signed by a different key than the app trusts.
        derive_public = """const c=require('crypto');let s='';process.stdin.on('data',x=>s+=x);
process.stdin.on('end',()=>{const der=Buffer.concat([Buffer.from('302e020100300506032b657004220420','hex'),Buffer.from(s.trim(),'base64')]);
const k=c.createPrivateKey({key:der,type:'pkcs8',format:'der'});
process.stdout.write(c.createPublicKey(k).export({type:'spki',format:'der'}).subarray(-32).toString('base64'));});"""
        public = subprocess.run(['node', '-e', derive_public], input=key, text=True, capture_output=True, check=True).stdout
    if not hmac.compare_digest(public, plist.get('SUPublicEDKey', '')):
        parser.error('The Sparkle signing key does not match the public key in Info.plist')

    def sign(path, only_signature=False):
        command = [str(args.sign_tool)]
        command += ['--account', args.keychain_account] if args.keychain_account else ['--ed-key-file', '-']
        if only_signature:
            command.append('-p')
        command.append(str(path))
        result = subprocess.run(command, input=None if args.keychain_account else key + '\n', text=True, capture_output=True, check=True)
        return result.stdout.strip()

    signature = sign(args.archive, True)
    try:
        if len(base64.b64decode(signature, validate=True)) != 64:
            raise ValueError()
    except ValueError:
        raise SystemExit('Sparkle returned an invalid archive signature')
    rss = ET.Element('rss', {'version': '2.0'})
    channel = ET.SubElement(rss, 'channel')
    ET.SubElement(channel, 'title').text = 'Usage Lens updates'
    item = ET.SubElement(channel, 'item')
    ET.SubElement(item, 'title').text = f'Usage Lens {version}'
    ET.SubElement(item, f'{{{SPARKLE}}}version').text = build
    ET.SubElement(item, f'{{{SPARKLE}}}shortVersionString').text = version
    ET.SubElement(item, f'{{{SPARKLE}}}minimumSystemVersion').text = '12.0.0'
    ET.SubElement(item, 'pubDate').text = dt.datetime.now(dt.timezone.utc).strftime('%a, %d %b %Y %H:%M:%S +0000')
    ET.SubElement(item, 'enclosure', {
        'url': f'https://github.com/{args.repository}/releases/download/v{version}/{args.archive.name}',
        f'{{{SPARKLE}}}edSignature': signature,
        'length': str(args.archive.stat().st_size),
        'type': 'application/octet-stream',
    })
    ET.ElementTree(rss).write(args.output, encoding='utf-8', xml_declaration=True)
    sign(args.output)
    print(f'Created signed feed {args.output} for {args.arch} version {version} ({build}).')


if __name__ == '__main__':
    main()
