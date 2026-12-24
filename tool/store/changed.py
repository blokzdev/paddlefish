"""Says which texts and pictures for Google Play changed since a release, so that only those are uploaded again.

Run: python3 tool/store/changed.py v1.0.2, or with any commit. 1.0.1 itself came before there was such a kit.
"""
import subprocess, sys, tempfile
from pathlib import Path

root = Path(__file__).parent.parent.parent
since = sys.argv[1] if len(sys.argv) == 2 else sys.exit(__doc__)


def kit(folder):
    if not (folder / 'tool/store/kit.py').exists():
        return {}
    subprocess.run([sys.executable, folder / 'tool/store/kit.py'], check=True, stdout=subprocess.DEVNULL)
    made = folder / 'build/google-play'
    # The app itself changes every time.
    return {str(f.relative_to(made)): f.read_bytes() for f in made.rglob('*') if f.is_file() and f.suffix != '.aab'}


with tempfile.TemporaryDirectory() as then:
    old = subprocess.run(['git', 'archive', since], cwd=root, check=True, capture_output=True).stdout
    subprocess.run(['tar', 'x', '-C', then], input=old, check=True)
    before, now = kit(Path(then)), kit(root)

for name in sorted(before | now):
    if before.get(name) != now.get(name):
        print('new:    ' if name not in before else 'gone:   ' if name not in now else 'changed:', name)
print(f'{sum(before.get(n) == b for n, b in now.items())} of {len(now)} are the same as in {since}.')
