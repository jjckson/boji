"""Freeze a working tree without its Git history, ignored files, or experiment outputs."""
from pathlib import Path
import hashlib
import json
import os
import secrets
import shutil
import subprocess
import sys

root, dest = map(lambda v: Path(v).resolve(), sys.argv[1:])
dest.mkdir(exist_ok=True)
prereg = json.loads((Path(__file__).parent / 'preregistration.json').read_text())

def git(cwd, *args):
    return subprocess.check_output(['git', '-C', cwd, *args])

names = sorted(set(os.fsdecode(git(root, 'ls-files', '-co', '--exclude-standard', '-z')).split('\0')) - {''})
names = [n for n in names if not n.startswith('audit/context/') and (root / n).is_file()]
docs = [n for n in names if n.lower().endswith('.md')]
assert len(docs) == 34
digest = lambda p: hashlib.sha256(p.read_bytes()).hexdigest()
inventory = {n: {'bytes': (root/n).stat().st_size, 'sha256': digest(root/n)} for n in names}
(dest/'manifest.json').write_text(json.dumps(inventory, indent=2))
cohorts = list('ABC') * 3
secrets.SystemRandom().shuffle(cohorts)
mapping = {}
for cohort in cohorts:
    label = secrets.token_hex(4)
    work = dest / label
    work.mkdir()
    for name in names:
        if name in docs and cohort != 'A' and name not in prereg['conditions'][cohort]:
            continue
        path = work/name
        path.parent.mkdir(exist_ok=True, parents=True)
        shutil.copy2(root/name, path)
    git(work, 'init', '-q', '-b', 'trial')
    git(work, 'add', '-f', '.')
    git(work, '-c', 'user.name=Experiment', '-c', 'user.email=trial@localhost',
        '-c', 'commit.gpgSign=false', 'commit', '-qm', 'Snapshot')
    assert not git(work, 'status', '--porcelain')
    mapping[label] = {'arm': cohort, 'commit': git(work,'rev-parse','HEAD').decode().strip()}
(dest/'key.json').write_text(json.dumps(mapping,indent=2))
print('Opaque run IDs:', *mapping)
