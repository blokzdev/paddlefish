"""Lays out what a release of the version in pubspec.yaml has: the downloads, release.json for the website, and
build/notes.md.
"""
import hashlib, json, re, shutil, sys
from datetime import datetime, timezone
from pathlib import Path

root = Path(__file__).parent.parent
version = re.search(r'^version: ([\d.]+)\+\d+$', (root / 'pubspec.yaml').read_text(), re.M)[1]

changes = re.split(r'^## ', (root / 'docs/CHANGES.md').read_text(), flags=re.M)
notes = next((c.split('\n', 1)[1].strip() for c in changes if re.match(rf'{re.escape(version)}\b', c)), '')
if not notes:
    sys.exit(f"docs/CHANGES.md doesn't say what's new in {version}.")

out = root / 'build/release'
shutil.rmtree(out, ignore_errors=True)
out.mkdir(parents=True)
# The names never change, so .../releases/latest/download/NAME is always the newest.
files = {
    'windows': ('build/windows/Paddlefish-Setup.exe', 'Paddlefish-Setup.exe'),
    'android': ('build/android/app-arm64-v8a-release.apk', 'Paddlefish.apk'),
    'android-old': ('build/android/app-armeabi-v7a-release.apk', 'Paddlefish-older-phones.apk'),
}
found = {}
for system, (source, name) in files.items():
    if (root / source).exists():
        shutil.copy(root / source, out / name)
        data = (out / name).read_bytes()
        found[system] = {'name': name, 'size': len(data), 'sha256': hashlib.sha256(data).hexdigest()}
if 'windows' not in found:
    sys.exit('There is no Windows installer.')

about = {'version': version, 'date': f'{datetime.now(timezone.utc):%Y-%m-%d}', 'files': found}
(out / 'release.json').write_text(json.dumps(about, indent=2) + '\n')
sums = '\n'.join(f"{f['sha256']}  {f['name']}" for f in found.values())
(root / 'build/notes.md').write_text(f'{notes}\n\n<details><summary>SHA-256</summary>\n\n```\n{sums}\n```\n</details>\n')
print(json.dumps(about, indent=2))
