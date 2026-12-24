#!/usr/bin/env python3
"""For now: finds out how Android 7 takes real touches, and what Google's scanner looks like from the outside."""
import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'smoke'))
import android as a
from android import APP, FILES, GOOGLE, OUT, adb, look_for, picture, shell, tap

step = 0


def show(name):
    """All there is on the screen, with or without words."""
    global step
    step += 1
    raw = adb('exec-out', 'uiautomator', 'dump', '/dev/tty')
    found = re.search(r'<\?xml.*</hierarchy>', raw, re.S)
    print(f'== {step} {name}', flush=True)
    picture(f'{step:02}-{name}')
    if not found:
        print('   nothing to read')
        return
    for node in ET.fromstring(found[0]).iter('node'):
        of = node.attrib
        if of.get('text') or of.get('content-desc') or of.get('clickable') == 'true':
            print('  ', of.get('package'), of.get('class', '').split('.')[-1], repr(of.get('text')), repr(of.get('content-desc')),
                  of.get('resource-id', '').split('/')[-1], of.get('bounds'), 'tap' if of.get('clickable') == 'true' else '',
                  '' if of.get('enabled') == 'true' else 'off', flush=True)


def emu(x, y, held=0.08):
    for down in ('1', '0'):
        print('  ', adb('emu', 'event', 'mouse', str(x), str(y), '0', down).strip())
        time.sleep(held)


def sent(x, y, held=0.08):
    wide, tall = map(int, re.findall(r'\d+', shell('wm size'))[-2:])
    found = re.findall(r'add device \d+: (\S+)(.*?)(?=add device|\Z)', shell('su 0 getevent -p'), re.S)
    for device, about in found:
        x_most, y_most = (re.search(rf'\b{code}\s.*?max (\d+)', about) for code in ('0035', '0036'))
        if x_most and y_most:
            at = x * int(x_most[1]) // wide, y * int(y_most[1]) // tall
            down = [(3, 47, 0), (3, 57, 1), (3, 53, at[0]), (3, 54, at[1]), (3, 58, 50), (0, 0, 0)]
            up = [(3, 47, 0), (3, 57, 4294967295), (0, 0, 0)]
            send = lambda all: '; '.join(f'sendevent {device} {t} {c} {v}' for t, c, v in all)
            print('  ', device, at, shell(f'su 0 sh -c "{send(down)}; sleep {held}; {send(up)}"'))
            return
    print('   no touch screen')


def seven():
    print(shell('su 0 getevent -pl'))
    print(adb('emu', 'help', 'event', 'mouse'))
    watching = subprocess.Popen(['adb', 'shell', 'su 0 getevent -lt'], stdout=(OUT / 'touches.txt').open('wb'))
    for name, touch in (('emu', emu), ('sent', sent)):
        shell('am force-stop com.android.documentsui')
        shell('am start -a android.intent.action.OPEN_DOCUMENT -c android.intent.category.OPENABLE -t "*/*" '
              '--ez android.content.extra.SHOW_ADVANCED true')
        time.sleep(4)
        tap('Show roots', FILES)
        tap('Android SDK|Internal storage', FILES)
        time.sleep(2)
        folder = a.find('Pictures$', FILES)
        touch(*map(int, folder.middle.split()))
        time.sleep(2)
        works = not look_for('Podcasts$', FILES, 1)
        show(f'{name}-{"works" if works else "does-nothing"}')
        if works:
            a.Thing.tap = lambda self: touch(*map(int, self.middle.split()))
            a.Thing.hold = lambda self: touch(*map(int, self.middle.split()), 1.2)
            break
    watching.terminate()
    print((OUT / 'touches.txt').read_text(errors='replace')[:3000])
    sys.argv[1:] = ['saving', 'opening', 'pictures', 'combining', 'closed_while_opening', 'closed_while_saving']
    a.main()


def scan():
    print(a.install())
    a.calm_down()
    adb('push', str(a.ROOT / 'test/fixtures/paper.jpg'), '/sdcard/Pictures/paper.jpg')
    shell('content call --uri content://media --method scan_volume --arg external_primary')
    for _ in range(4):
        a.start()
        tap('Make a PDF')
        tap('Scan paper')
        for _ in range(60):
            things = a.screen()
            if any(re.match(GOOGLE, t.app) for t in things) and not any('Downloading' in w for t in things for w in t.words):
                break
            if any(w.startswith(a.NO_SCANNER) for t in things for w in t.words):
                break
            time.sleep(2)
        else:
            show('neither')
            continue
        if any(re.match(GOOGLE, t.app) for t in things):
            break
        time.sleep(20)
    time.sleep(5)
    show('scanner')
    ways = [r'(?i)got it$', r'(?i).*(gallery|import|photos)', r'(?i)(photo taken|media item|image|paper)',
            r'(?i)(add|done|select)( ?\(\d+\))?$', r'(?i)next$', r'(?i)(save|done|continue|finish)']
    used = {}
    for _ in range(14):
        things = [t for t in a.screen() if t.words]
        if any(t.app == APP for t in things):
            break
        for way in ways:
            thing = next((t for t in things if any(re.match(way, w) for w in t.words) and t.enabled), None)
            if thing and used.get(way, 0) < (4 if way == ways[-1] else 1):
                used[way] = used.get(way, 0) + 1
                print(f'   tapping {thing.words} {thing.middle}')
                thing.tap()
                break
        else:
            print('   nothing known here')
            if 'gallery' not in used:
                used['gallery'] = 1
                shell('input tap 243 1857')
        time.sleep(4)
        show('next')
    for _ in range(4):
        time.sleep(5)
        show('paddlefish')


if __name__ == '__main__':
    OUT.mkdir(parents=True, exist_ok=True)
    globals()[sys.argv[1]]()
