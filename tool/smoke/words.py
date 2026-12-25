#!/usr/bin/env python3
"""Says which words android.py looks for that the app no longer has. Takes a second, where the check itself takes half an
hour."""
import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parents[2]
# Said by Google's scanner, the camera app and the test files.
OTHERS = {'Got it', 'Import from gallery', 'Something went wrong', 'Total due', 'while using the app', 'got it',
          'no thanks', 'inext', 'Photo taken on', 'More for saving copy', 'Renamed', '-first', '-second'}

app = '\n'.join(p.read_text() for folder, kind in (('lib', '*.dart'), ('android/app/src/main', '*.kt'))
                for p in (ROOT / folder).rglob(kind)).replace("\\'", "'")
script = (ROOT / 'tool/smoke/android.py').read_text()
gone = []
for call in re.finditer(r"\b(?:tap|find|look_for)\(\s*(?:r|f|rf)?(['\"])(.*?)\1(?:,\s*([A-Z_]+|'[^']*'))?", script):
    if call[3] not in (None, 'APP'):
        continue
    for one in call[2].split('|'):
        plain = re.sub(r'[()$^?*+]', '', re.sub(r'\\[dbw]', '0', one).replace('\\', ''))
        words = max(re.split(r'\.|\{[^}]*\}|\d+|"', plain), key=len).strip()
        if len(words) > 2 and words not in app and words not in OTHERS:
            gone.append(f"tool/smoke/android.py:{script[:call.start()].count(chr(10)) + 1}: the app doesn't say \"{words}\"")
print('\n'.join(gone) or 'The check on phones looks for words that the app has.')
sys.exit(bool(gone))
