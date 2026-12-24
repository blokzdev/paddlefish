"""Looks at the newest release the way the people who download it get it. Run after publishing: python3 tool/check_release.py

Takes every file, and the bundle for Google Play from the same run, into build/published. Checks that they are whole,
signed with our key and of the version in pubspec.yaml, and that the website leads to them. Needs `gh`, and ANDROID_HOME.
"""
import hashlib, json, os, re, shutil, subprocess, sys, urllib.request, zipfile
from pathlib import Path

root = Path(__file__).parent.parent
repo, site = 'blokzdev/paddlefish', 'https://www.paddlefish.app/download'
# Of the key that every version must have, or it can't be installed over the one before. Anyone can read it in the app.
key = '0fdbd2733c3faa914d3471641fe344f4571da00edf2f5d7f28bba52aefacc00e'
version, code = re.search(r'^version: ([\d.]+)\+(\d+)$', (root / 'pubspec.yaml').read_text(), re.M).groups()
tools = max(Path(os.environ['ANDROID_HOME'], 'build-tools').iterdir())
out = root / 'build/published'
shutil.rmtree(out, ignore_errors=True)
out.mkdir(parents=True)
wrong = []


def check(what, fine):
    print('✓' if fine else '✗', what)
    if not fine:
        wrong.append(what)


def run(*command):
    return subprocess.run(command, capture_output=True, check=True).stdout


def github(path, *more):
    return run('gh', 'api', f'repos/{repo}/{path}', *more)


release = json.loads(github('releases/latest'))
check(f'{version} is the newest release', release['tag_name'] == f'v{version}')
for asset in release['assets']:
    data = github(f"releases/assets/{asset['id']}", '-H', 'Accept: application/octet-stream')
    (out / asset['name']).write_bytes(data)

about = json.loads((out / 'release.json').read_text())
check(f'release.json is about {version}', about['version'] == version)
check('Windows, Android and older phones are there', set(about['files']) == {'windows', 'android', 'android-old'})
for file in about['files'].values():
    data = (out / file['name']).read_bytes()
    fine = len(data) == file['size'] and hashlib.sha256(data).hexdigest() == file['sha256']
    check(f"{file['name']} is whole", fine)
    if file['name'].endswith('.apk'):
        apk = str(out / file['name'])
        check(f"{file['name']} has our key", key in run(tools / 'apksigner', 'verify', '--print-certs', apk).decode())
        badge = run(tools / 'aapt2', 'dump', 'badging', apk).decode().split('\n')[0]
        fine = f"name='app.paddlefish' versionCode='{code}' versionName='{version}'" in badge
        check(f"{file['name']} is {version}, number {code}", fine)

commit = json.loads(github(f"commits/{release['tag_name']}"))['sha']
runs = json.loads(github('actions/workflows/build.yml/runs?event=workflow_dispatch&status=success&per_page=50'))
made = [r for r in runs['workflow_runs'] if r['head_sha'] == commit]
check('The run that made it is there', made)
if made:
    print(f"  {made[0]['html_url']}")
    kits = json.loads(github(f"actions/runs/{made[0]['id']}/artifacts"))['artifacts']
    kit = next((k for k in kits if k['name'] == 'paddlefish-google-play' and not k['expired']), None)
    check('It has the download for Google Play', kit)
    if kit:
        (out / 'kit.zip').write_bytes(github(f"actions/artifacts/{kit['id']}/zip"))
        zipfile.ZipFile(out / 'kit.zip').extractall(out / 'google-play')
        (out / 'kit.zip').unlink()
        bundle = next((out / 'google-play').glob('*.aab'), None)
        check('The bundle is in it', bundle)
        if bundle:
            seen = run('keytool', '-printcert', '-jarfile', bundle).decode().replace(':', '').lower()
            check(f'{bundle.name} has our key', key in seen)

page = urllib.request.urlopen(site).read().decode()
check(f'The website says {version}', f'Version {version}' in page)
for file in about['files'].values():
    link = f"https://github.com/{repo}/releases/latest/download/{file['name']}"
    check(f"The website leads to {file['name']}", f'"{link}"' in page)

if wrong:
    sys.exit(f'\nNot right: {len(wrong)}. Stop, and find out why before anyone is told about this version.')
print(f'\n{version} is out, and everything about it is right. The files are in {out.relative_to(root)}.')
