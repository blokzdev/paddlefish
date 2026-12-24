"""Puts what Google Play asks for into build/google-play: the texts, ready to paste, and the pictures. CI adds the app.

The texts come from docs/STORE.md, what's new from docs/CHANGES.md, and other languages from store/translations.txt. Stops
if they don't fit this version, or Google.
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
news = re.sub(r'^- ', '• ', re.sub(r'\n {2,}', ' ', news), flags=re.M).replace('**', '')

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
    # A line that goes on in the next one would break in the middle of a sentence there too.
    if re.search(r'[^\n]\n[a-z]', words):
        sys.exit('A sentence goes over two lines.')


def shape(words):
    return [line[:1] == '•' for line in words.splitlines() if line]


# The other languages say the same, point by point, and at the end that the app is in English.
translations = (root / 'store/translations.txt').read_text()
for language, words in re.findall(r'^=== ([^\n]+) ===\n(.*?)(?=^=== |\Z)', translations, re.M | re.S):
    parts = re.fullmatch(
        r'\nApp name:\n([^\n]+)\n\nShort description:\n([^\n]+)\n\nFull description:\n(.+?)\n\n?', words, re.S
    )
    if not parts or any(len(part) > limit for part, (_, _, limit) in zip(parts.groups(), texts)):
        sys.exit(f'{language}: a text is missing, or too long for Google Play.')
    if shape(parts[3])[:-1] != shape(texts[2][1]):
        sys.exit(f"{language}: the full description doesn't have the same points as the English one.")
    print(f'{language}: fine')

# Google Play has seven kinds of English, and a Spanish of its own for the United States.
for name, code in {
    'United Kingdom': 'GB',
    'Australia': 'AU',
    'Canada': 'CA',
    'India': 'IN',
    'Singapore': 'SG',
    'South Africa': 'ZA',
}.items():
    app, short, full = (words if code == 'CA' else words.replace('recognized', 'recognised') for _, words, _ in texts[:3])
    translations += (
        f'\n=== English ({name}), en-{code} ===\n'
        f'\nApp name:\n{app}\n\nShort description:\n{short}\n\nFull description:\n{full}\n'
    )
latin = re.search(r'^=== Español \(Latinoamérica\), es-419 ===\n.*?(?=^=== )', translations, re.M | re.S)[0]
translations += '\n' + latin.replace('Latinoamérica), es-419', 'Estados Unidos), es-US').rstrip() + '\n'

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
(out / 'translations.txt').unlink()
(out / '5 Translations.txt').write_text(translations)
for name, words, _ in texts:
    # The Play Console takes what's new with its language around it.
    words = f'<en-US>\n{words}\n</en-US>' if name.startswith('4') else words
    (out / f'{name}.txt').write_text(words + '\n')
