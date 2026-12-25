#!/usr/bin/env python3
"""Lists the buttons that the website's guides and help name and the app doesn't have. Run it before a release."""

import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# Names of other programs' buttons, and words that are bold for another reason.
OTHERS = {'Always', 'Open with', 'Choose another app', 'On Android', 'On Windows', 'Drag', 'Select', 'Bookmark',
          'type', 'JPEG', 'PNG',
          "A forgotten password can't be recovered"}

app = '\n'.join(p.read_text() for p in (ROOT / 'lib').rglob('*.dart'))
said = {m[1].replace("\\'", "'") for m in re.finditer(r"'((?:[^'\\\n]|\\')*)'", app)}
starts = tuple(s.split('$')[0].strip() for s in said if '$' in s and len(s.split('$')[0].strip()) > 3)
wrong = 0
for page in [*sorted((ROOT / 'site/src/guides').glob('*.md')), ROOT / 'site/src/pages/help.astro']:
    for n, line in enumerate(page.read_text().split('\n'), 1):
        for name in re.findall(r'\*\*(.+?)\*\*|<strong>(.+?)</strong>', line):
            name = (name[0] or name[1]).replace('’', "'").rstrip('.')
            if name in said or name in OTHERS or name.split('…')[0].strip().startswith(starts):
                continue
            wrong += 1
            print(f'{page.relative_to(ROOT)}:{n}: {name}')
sys.exit(1 if wrong else 0)
