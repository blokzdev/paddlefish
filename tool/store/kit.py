"""Puts what Google Play asks for into build/google-play: the texts, ready to paste, and the pictures. CI adds the app.

The texts come from docs/STORE.md, and what's new from docs/CHANGES.md. Stops if they don't fit this version, or Google.
"""
import re, shutil, sys
from pathlib import Path

root = Path(__file__).parent.parent.parent
version = re.search(r'^version: ([\d.]+)\+\d+$', (root / 'pubspec.yaml').read_text(), re.M)[1]
listing, changes = [(root / 'docs' / name).read_text() for name in ('STORE.md', 'CHANGES.md')]

if f'**Fits version {version}.**' not in listing:
    sys.exit(f"docs/STORE.md isn't checked for {version} yet. Read it against what's new, then raise its number.")


def text(heading):
    found = re.search(rf'^### {heading}\n\n```text\n(.*?)\n```$', listing, re.M | re.S)
    return found[1] if found else sys.exit(f'docs/STORE.md has no "{heading}".')


news = re.search(rf'^## {re.escape(version)}\n(.*?)(?=^## |\Z)', changes, re.M | re.S)
news = news[1].strip() if news else sys.exit(f"docs/CHANGES.md doesn't say what's new in {version}.")
news = re.sub(r'^- ', '• ', news, flags=re.M).replace('**', '')

texts = [
    ('1 App name', text('App name'), 30),
    ('2 Short description', text('Short description'), 80),
    ('3 Full description', text('Full description'), 4000),
    ("4 What's new", news, 500),
]
for name, words, limit in texts:
    print(f'{name}: {len(words)} of {limit}')
    if len(words) > limit:
        sys.exit('Too long for Google Play.')

out = root / 'build/google-play'
shutil.rmtree(out, ignore_errors=True)
# As the Play Console calls them. Its desktops are Chromebooks, which show the app as a wide tablet does.
shutil.copytree(root / 'store', out, ignore=lambda _, names: [n for n in names if (root / 'store' / n).is_dir()])
for name, source in {
    'Phone': 'phone',
    'Foldable': 'foldable',
    'Tablet 7-inch': 'tablet-7',
    'Tablet 10-inch': 'tablet-10',
    'Desktop': 'tablet-10',
}.items():
    shutil.copytree(root / 'store' / source, out / name)
for name, words, _ in texts:
    # The Play Console takes what's new with its language around it.
    words = f'<en-US>\n{words}\n</en-US>' if name.startswith('4') else words
    (out / f'{name}.txt').write_text(words + '\n')
