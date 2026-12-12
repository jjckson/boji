#!/usr/bin/env python3
"""Select getboji using the existing gateway/tunnel; retain legacy OAuth origin."""
from pathlib import Path
import argparse
import datetime
import json
import os
import plistlib
import shutil
import subprocess
import time

parser = argparse.ArgumentParser()
parser.add_argument('--activate', action='store_true', help='Select new domain for App invitations after public verification')
args = parser.parse_args()
root = Path.home() / 'Library/Application Support/Boji'
issuer = os.environ.get('BOJI_PUBLIC_ISSUER', 'https://getboji.com/boji')
legacy = os.environ.get('BOJI_PUBLIC_LEGACY_ISSUER', '')
label = 'com.jakksey.boji.public-gateway'
plist = Path.home() / 'Library/LaunchAgents' / (label + '.plist')
if args.activate:
    configured = plistlib.loads(plist.read_bytes()).get('EnvironmentVariables', {})
    if configured.get('BOJI_PUBLIC_ISSUER') != issuer:
        raise RuntimeError('Prepare and validate the new public gateway before selecting it')
    pending = root / '.public-issuer.getboji-next'
    pending.write_text(issuer + '\n')
    pending.chmod(0o600)
    pending.replace(root / 'public-issuer')
    print(json.dumps({'issuer': issuer, 'selectedForNewInvites': True}))
    raise SystemExit(0)
source = Path(__file__).resolve().parents[1] / 'dist/service/public-main.js'
target = root / 'public-gateway/dist/service/public-main.js'
if not source.exists() or not target.exists() or not plist.exists():
    raise RuntimeError('Build the project and verify the current public gateway before migration')
backup = root / 'backups' / ('getboji-gateway-' + datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ'))
backup.mkdir(parents=True, mode=0o700)
shutil.copy2(plist, backup / plist.name)
shutil.copy2(target, backup / 'public-main.js')
if (root / 'public-issuer').exists():
    shutil.copy2(root / 'public-issuer', backup / 'public-issuer')
config = plistlib.loads(plist.read_bytes())
env = config.setdefault('EnvironmentVariables', {})
if env.get('BOJI_PUBLIC_ISSUER') not in [issuer, legacy]:
    raise RuntimeError('Unexpected existing issuer; inspect before changing it')
env['BOJI_PUBLIC_ISSUER'] = issuer
env['BOJI_PUBLIC_ADDITIONAL_ISSUERS'] = legacy
shutil.copy2(source, target)
plist.write_bytes(plistlib.dumps(config))
plist.chmod(0o600)
service = 'gui/' + str(os.getuid()) + '/' + label
subprocess.run(['/bin/launchctl', 'bootout', service], check=True, capture_output=True)
def bootstrap():
    # launchd may report EIO briefly while the previous process exits.
    for attempt in range(10):
        result = subprocess.run(['/bin/launchctl', 'bootstrap', 'gui/' + str(os.getuid()), str(plist)], capture_output=True)
        if result.returncode == 0:
            return
        if attempt == 9:
            raise RuntimeError('launchd bootstrap failed: ' + result.stderr.decode(errors='replace'))
        time.sleep(0.5)
try:
    bootstrap()
except Exception:
    shutil.copy2(backup / plist.name, plist)
    shutil.copy2(backup / 'public-main.js', target)
    bootstrap()
    raise
print(json.dumps({'backup': str(backup), 'issuer': issuer, 'legacyIssuer': legacy, 'tunnelUnchanged': True, 'selectedForNewInvites': False}))
