#!/usr/bin/env python3
"""Lists the buttons that the website's guides and help name and the app doesn't have. Run it before a release."""

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# Names of other programs' buttons, and words that are bold for another reason.
OTHERS = {'Always', 'Open with', 'Choose another app', 'On Android', 'On Windows', 'Drag', 'Select', 'Bookmark',
          'type', 'picture', '+', 'JPEG', 'PNG',
          "A forgotten password can't be recovered"}

said = {v for k, v in json.loads((ROOT / 'lib/l10n/app_en.arb').read_text()).items() if k[0] != '@'}
said = {v.replace('’', "'") for v in said}
starts = tuple(s.split('{')[0].strip() for s in said if len(s.split('{')[0].strip()) > 3 and '{' in s)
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
