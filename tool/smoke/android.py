#!/usr/bin/env python3
"""Uses the release build on the connected Android device the way someone would.

Only this build is shrunk, so only here does it show when that took something out. Every way out of the app is walked: the
scanner, the file pickers, the share sheet, printing, the browser, the text reader. Android also closes the app behind a
picker, as it does when memory is short. Fails if one of these goes wrong, or if the app ended or reported an error, after
walking them all. Pictures, and what the device had to say: build/smoke/.

    flutter build apk --release --split-per-abi && tool/smoke/android.py [journey ...]
"""

import re
import subprocess
import sys
import time
import xml.etree.ElementTree as ET
from functools import cache
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'build/smoke'
APP = 'app.paddlefish'
FILES = r'com\.(google\.)?android\.documentsui'
GOOGLE = r'com\.google\.android\.gms'
CAMERA = r'com\.(google\.)?android\.(camera2?|GoogleCamera)'
NO_SCANNER = "Google's scanner isn't ready"
NO_CAMERA = 'This device has no camera app'


class Failed(Exception):
    pass


def adb(*command, binary=False):
    done = subprocess.run(['adb', *command], capture_output=True, timeout=120)
    return done.stdout if binary else done.stdout.decode(errors='replace')


def shell(command):
    return adb('shell', command).strip()


@cache
def version():
    return int(shell('getprop ro.build.version.sdk'))


class Thing:
    """Something on the screen, in any app."""

    def __init__(self, node):
        of = node.attrib
        # On Android 7 what a button does stands on a second line, after an empty one.
        self.words = [w.strip() for w in (of.get('text'), of.get('content-desc'), of.get('hint')) if w]
        self.app, self.enabled = of.get('package', ''), of.get('enabled') == 'true'
        self.is_button = of.get('clickable') == 'true'
        self.left, self.top, self.right, self.bottom = map(int, re.findall(r'-?\d+', of['bounds']))

    @property
    def middle(self):
        return f'{(self.left + self.right) // 2} {(self.top + self.bottom) // 2}'

    def tap(self):
        self._touch(f'tap {self.middle}', 0.06)

    def hold(self):
        self._touch(f'swipe {self.middle} {self.middle} 1200', 1.2)

    def _touch(self, command, seconds):
        if version() >= 29 or not re.match(FILES, self.app):
            shell(f'input {command}')
            return
        # Android 7 doesn't say that its own touches are a finger's, and its file picker ignores them then. These come from
        # the glass. Our app has to do with the others, because that is how Voice Access and the like touch it.
        for down in (1, 0):
            adb('emu', 'event', 'mouse', *self.middle.split(), '0', str(down))
            time.sleep(seconds)


def screen():
    """What can be seen. Asking for it is what makes Flutter describe its screens."""
    raw = adb('exec-out', 'uiautomator', 'dump', '/dev/tty')
    found = re.search(r'<\?xml.*</hierarchy>', raw, re.S)
    if not found:
        return []  # Something is still moving.
    return [Thing(node) for node in ET.fromstring(found[0]).iter('node') if 'bounds' in node.attrib]


def clear_the_way(things):
    """Closes what the device says about another app that hangs, and lets the camera have what it asks for. If it is about
    ours, that is what we are here for."""
    if question := next((t for t in things if re.search('packageinstaller|permissioncontroller', t.app) and t.words), None):
        if 'Paddlefish' in question.words[0]:
            raise Failed(f'Paddlefish needs no permission: {question.words[0]}')
        print(f'  In the way: {question.words[0]}', flush=True)
        yes = next((t for t in things if any(re.match('(?i)(allow|while using the app)$', w) for w in t.words)), None)
        return yes.tap() if yes else back()
    for thing in things:
        for words in thing.words if thing.app == 'android' else []:
            if re.search(r"isn.t responding|keeps stopping|has stopped", words):
                if 'Paddlefish' in words:
                    raise Failed(words)
                print(f'  In the way: {words}', flush=True)
                next((t for t in things if 'Close app' in t.words), thing).tap()
                return


def look_for(words, app='', seconds=20):
    """The first thing whose words start with [words], above all one that can be tapped, or None."""
    until = time.time() + seconds
    while True:
        things = screen()
        found = [t for t in things if re.match(app or '', t.app) and any(re.match(words, w) for w in t.words)]
        if found:
            return next((t for t in found if t.is_button), found[0])
        clear_the_way(things)
        if time.time() > until:
            return None
        time.sleep(0.5)


def find(words, app='', seconds=20):
    thing = look_for(words, app, seconds)
    if not thing:
        raise Failed(f'Nothing on the screen says: {words}')
    return thing


def find_app(app, seconds=20):
    until = time.time() + seconds
    while time.time() < until:
        if any(re.fullmatch(app, t.app) for t in screen()):
            return
        time.sleep(0.5)
    raise Failed(f'{app} did not open')


def tap(words, app='', seconds=20):
    find(words, app, seconds).tap()
    time.sleep(0.7)


def write(text):
    time.sleep(1)
    shell(f"input text '{text.replace(' ', '%s')}'")
    time.sleep(0.7)


def back():
    shell('input keyevent BACK')
    time.sleep(1)


def picture(name):
    (OUT / f'android-{name}.png').write_bytes(adb('exec-out', 'screencap', '-p', binary=True))


def first_letters():
    """Where the first dark letters below the app's bar are."""
    top = find('More$', APP).bottom + 10
    raw = adb('exec-out', 'screencap', binary=True)
    wide, tall = (int.from_bytes(raw[i:i + 4], 'little') for i in (0, 4))
    colors = raw[-wide * tall * 4:]  # What comes before is longer on newer versions.
    for y in range(top, tall):
        row = colors[y * wide * 4:(y + 1) * wide * 4]
        for x in range(wide // 10, wide * 9 // 10):
            if max(row[x * 4:x * 4 + 3]) < 90:
                return x + wide // 120, y + wide // 80
    raise Failed('There are no letters on the page')


def expect(true, otherwise):
    if not true:
        raise Failed(otherwise)


def calm_down():
    """Waits until a device that has just started is done with itself, or everything takes ten times as long. One that is
    stuck before anything has begun is started once more."""
    for again in (False, True):
        for _ in range(36):
            # Without an answer it is as busy as can be.
            busy = float((shell('cat /proc/loadavg').split() or ['999'])[0])
            print(f'  The device is this busy: {busy}', flush=True)
            if busy < 3:
                return
            time.sleep(5)
        if again or busy < 20:
            return
        print('  It is stuck. Starting it again', flush=True)
        adb('reboot')
        time.sleep(20)
        adb('wait-for-device')
        for _ in range(60):
            if shell('getprop sys.boot_completed') == '1':
                break
            time.sleep(5)
        shell('input keyevent 82')  # Past the lock screen.


def process():
    return shell(f'pidof {APP}')


def start():
    """The library, in a fresh start."""
    for _ in range(3):
        said = shell(f'am start -S -W -n {APP}/.MainActivity')
        # Android gives no time if the one before wasn't quite gone yet.
        if took := re.search(r'TotalTime: (\d+)', said):
            return int(took[1])
        time.sleep(3)
    raise Failed(f'Android did not say how long the start took: {said}')


def memory():
    said = re.search(r'TOTAL(?: PSS)?:?\s+(\d+)', shell(f'dumpsys meminfo {APP}'))
    return f'{int(said[1]) // 1024} MB' if said else 'an unknown amount'


def put(fixture, name):
    """Puts a fixture among the device's own files, and returns the address other apps know it by."""
    path = f'/sdcard/Download/{name}'
    adb('push', str(ROOT / f'test/fixtures/{fixture}.pdf'), '/data/local/tmp/fixture.pdf')
    shell(f"cp /data/local/tmp/fixture.pdf '{path}'")  # Made now, so that file pickers show it first.
    shell('content call --uri content://media --method scan_volume --arg external_primary')
    shell(f'am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file://{path}')
    for _ in range(20):
        said = shell(f'''content query --uri content://media/external/file --projection _id --where "_data LIKE '%/{name}'"''')
        if known := re.search(r'_id=(\d+)', said):
            return f'content://media/external/file/{known[1]}'
        time.sleep(1)
    raise Failed(f'Android does not know {name}')


def open_pdf(fixture, name, over_changes=False):
    """Opens a fixture as a file manager would. If the one before has changes, the app has to ask about them."""
    address = put(fixture, name)
    shell(f'am start -W -a android.intent.action.VIEW -t application/pdf --grant-read-uri-permission -d {address} '
          f'-n {APP}/.MainActivity')
    if over_changes:
        tap('Discard changes')
    # What it is called stands at the top.
    find(re.escape(name.removesuffix('.pdf')), APP, 40)
    find('More$', APP)


def size_of(name):
    return int(shell(f"stat -c %s '/sdcard/Download/{name}'") or 0)


def go_to_downloads():
    """Leads Android's own file picker to where the files lie."""
    if version() >= 29:
        tap('Show roots', FILES)
        tap('Downloads', FILES)
        return
    # What an old Android calls Downloads holds only what came from the internet. The folder is in the device's storage,
    # which is there only if the app asks for it.
    if not look_for('Open from|Save to', FILES, 2):
        tap('Show roots', FILES)
    names = [shell('getprop ro.product.model'), shell('settings get global device_name'), 'Internal storage']
    tap('|'.join(re.escape(n) for n in names if n), FILES)
    tap('Download$', FILES)


def find_file(name):
    """A file in Android's own file picker, which may have to be led to it, or down to where it is."""
    find_app(FILES)
    words = re.escape(name)
    if found := at_rest(words, 5):
        return found
    go_to_downloads()
    for _ in range(5):
        if found := at_rest(words, 4):
            return found
        wide, tall = max(t.right for t in screen()), max(t.bottom for t in screen())
        shell(f'input swipe {wide // 2} {tall * 3 // 4} {wide // 2} {tall // 3} 400')
    raise Failed(f'The file picker does not show {name}')


def at_rest(words, seconds):
    """A file once it stays where it is. The picker shows what it knows at first, and puts more in between later."""
    found = look_for(words, FILES, seconds)
    for _ in range(10):
        time.sleep(0.7)
        again = found and look_for(words, FILES, seconds)
        if not again or again.middle == found.middle:
            return again
        found = again
    return found


def choose(name):
    """Picks a file in Android's own file picker."""
    find_file(name).tap()
    time.sleep(0.7)


def save_here():
    """Agrees to the name and the place in Android's own file picker."""
    find_app(FILES)
    button = find('(?i)save$', FILES)
    if not button.enabled or version() < 29:
        go_to_downloads()
        button = find('(?i)save$', FILES)
    button.tap()


def close_in_the_background():
    """What Android does to apps that aren't in front when it needs their memory."""
    time.sleep(4)
    before = process()
    for command in (f'am kill {APP}', f'su 0 kill -9 {before}'):
        shell(command)
        time.sleep(2)
        if process() != before:
            return
    raise Failed('Android kept the app, so there is nothing to see here')


# Journeys -----------------------------------------------------------------------------------------------------------


def starts():
    for run in ('first', 'second', 'third'):
        print(f'  The {run} start took {start()} ms')
    find('No documents yet')
    picture('library')
    print(f'  The library uses {memory()}')
    open_pdf('report', 'report.pdf')
    time.sleep(3)
    picture('document')
    print(f'  With a document it uses {memory()}')


def scanning():
    """From paper to a PDF that can be searched. The scanner is part of Google Play services, which a test device may lack.
    Then the camera app takes its place, and pictures do without one."""
    adb('push', str(ROOT / 'test/fixtures/paper.jpg'), '/sdcard/Pictures/paper.jpg')
    shell('cp /sdcard/Pictures/paper.jpg /sdcard/Download/paper.jpg')
    shell('content call --uri content://media --method scan_volume --arg external_primary')
    start()
    for last in (False, False, True):
        tap('Create PDF')
        tap('Scan paper')
        seen = None
        for _ in range(20):
            on_screen = screen()
            if any(re.match(GOOGLE, t.app) for t in on_screen):
                seen = 'scanner'
            elif any(re.fullmatch(CAMERA, t.app) for t in on_screen):
                seen = 'camera'
            elif any(w.startswith(NO_CAMERA) for t in on_screen for w in t.words):
                seen = 'pictures'
            if seen:
                break
            clear_the_way(on_screen)
            time.sleep(1)
        expect(seen, 'Neither the scanner nor the camera, nor a word about it')
        if seen == 'scanner' or last:
            break
        # The first call makes Google Play services fetch it.
        print(f'  There is no scanner here yet, but: {seen}')
        back_to_the_library()
        time.sleep(20)
    time.sleep(5)
    picture('scan')
    for thing in screen():
        print(f'  {thing.app}: {thing.words}' if thing.words else '', end='\n' if thing.words else '')
    if seen == 'scanner':
        # Someone who thinks better of it, and then goes through with it.
        for _ in range(6):
            # Google Play services may be updating itself first. That can close the scanner before anything is in it.
            there = find(r'(Got it|Import from gallery|Something went wrong|Create PDF)$', seconds=180)
            if 'Something went wrong' in there.words:
                tap('Cancel$', GOOGLE)
            elif there.app != APP:
                break
            print('  Google is still putting its scanner together')
            time.sleep(20)
            tap('Create PDF')
            tap('Scan paper')
            time.sleep(5)
        back_to_the_library()
        tap('Create PDF')
        tap('Scan paper')
        go_through_the_scanner()
    else:
        go_through_photos(seen == 'camera')
    find('Total due', APP, 120)
    picture('paper')
    tap('Save$', APP)
    save_here()
    find('Saved', APP)
    kept = shell("ls /sdcard/Download | grep 'Riverside Boat Repair 20'")
    print(f'  Saved as {kept}')
    expect(kept.endswith('.pdf') and size_of(kept) > 10_000, 'What was scanned is not among the files')
    tap('Search in document')
    write('skiff')
    find('1 of 1')
    # Whatever came of that, the file picker still opens. Google Play services may be updating itself by now, and then
    # Android 17 starts every app afresh that had one of its windows open.
    for last in (False, True):
        start()
        tap('Create PDF')
        if last or look_for('Combine files'):
            break
        time.sleep(30)
    tap('Combine files')
    find_app(FILES)
    back()
    find('Create PDF', APP)


def back_to_the_library():
    for _ in range(6):
        # The page for photos has a button "Create PDF" too.
        if look_for('Open PDF', APP, 2):
            return
        hint = look_for('Got it$', seconds=0)
        hint.tap() if hint else back()


def go_through_photos(has_camera):
    """What the camera app sees here is a pattern. So the letter that lies askew on a table comes from the pictures."""
    if has_camera:
        for _ in range(8):
            if look_for('Shutter', CAMERA, 3):
                break
            # What a camera asks when it is used for the first time.
            hint = look_for(r'(?i)(next|allow|while using the app|ok|got it|no thanks)\b', seconds=0)
            hint.tap() if hint else time.sleep(2)
        tap('Shutter', CAMERA)
        tap('(Done|OK)$', CAMERA, 40)
        find('Page 1 of 1', APP, 60)
        picture('photo')
        tap('Add pictures', APP)
    else:
        tap('Choose photos', APP)
    choose('paper.jpg')
    if has_camera:
        find('Page 2 of 2', APP, 60)
        tap('Page 1(, check this page)?$', APP)
        tap('Remove$', APP)
        find('Page 1 removed', APP)
    find('Page 1 of 1', APP, 60)
    time.sleep(10)
    picture('photos')
    tap('Create PDF$', APP)


def go_through_the_scanner():
    """With a photo of a letter that lies askew on a table, because the test device has no camera."""
    if hint := look_for('Got it$', seconds=4):
        hint.tap()
    tap('Import from gallery', GOOGLE, 60)
    tap('Photo taken on')
    tap(r'(Done|Add)( \(1\))?$')
    for _ in range(8):
        time.sleep(3)
        picture('scanned')
        if look_for(r'Creating PDF|Recogni|Total due', APP, 1):
            break
        tap(r'(Apply|Next)$', GOOGLE, 40)


def saving():
    """A copy in a place of its own, and then changes to that copy, straight back to where it is."""
    open_pdf('report', 'saving.pdf')
    tap('More$')
    tap('Save a copy')
    save_here()
    find(r'Saved\. ".*" is now open')
    picture('saved')
    before = size_of('saving (copy).pdf')
    expect(before > 10_000, f'The copy has {before} bytes')
    tap('More$')
    tap('Tools')
    tap('Page numbers')
    tap('Add$', APP)
    tap('Save$')
    find('Saved')
    after = size_of('saving (copy).pdf')
    expect(after > 10_000 and after != before, f'The copy went from {before} to {after} bytes')


def opening():
    """From the picker, under a new name, and again from the list."""
    start()
    tap('Open PDF')
    choose('saving (copy).pdf')
    find('More$', APP)
    back()
    tap(r'More for saving \(copy\)')
    tap('Rename')
    shell('input keyevent --longpress DEL')  # All of the old name is selected.
    write('Renamed')
    tap('Rename$')
    find('Renamed')
    time.sleep(2)
    expect(size_of('Renamed.pdf') > 0, 'The file kept its old name')
    tap('Renamed')
    find('More$', APP)


def sharing():
    open_pdf('report', 'sharing.pdf')
    tap('More$')
    tap('Share')
    # The share sheet names the file, which is what the other app gets to see.
    if version() >= 29:
        find(r'sharing\.pdf', '(?!app\\.paddlefish)')
    else:
        find_app('android')
    picture('share')
    back()
    find('More$', APP)


def printing():
    open_pdf('report', 'printing.pdf')
    tap('More$')
    tap('Print')
    find_app(r'com\.android\.printspooler', 30)
    time.sleep(5)
    picture('print')
    expect(not look_for('.*could not be', seconds=0), 'Android could not read the document')
    back()
    find('More$', APP, 30)


def pictures():
    """Several files, into a folder."""
    open_pdf('report', 'pictures.pdf')
    tap('More$')
    tap('Tools')
    tap('Save as pictures')
    tap('All pages')
    tap('Save', APP, 60)
    find_app(FILES)
    use = '(?i)(use this folder|select)$'
    here = look_for(use, FILES, 5)
    if version() < 29:
        go_to_downloads()
    if version() < 29 or not here or not here.enabled:
        # Android keeps apps out of whole storages and of Downloads.
        if version() < 29:
            tap('More options', FILES)
        tap('(?i)create new folder|new folder', FILES)
        write('Made')
        tap('(?i)ok$', FILES)
        time.sleep(3)
    tap(use, FILES)
    # Old Androids don't ask. Waiting for it there would take longer than the app's message stays.
    if version() >= 29 and (allow := look_for('(?i)allow$', FILES, 5)):
        allow.tap()
    find(r'\d+ files saved in "')
    picture('pictures')
    made = shell('ls /sdcard/Made /sdcard/Download/Made 2>/dev/null').split('\n')
    print(f'  In the new folder: {made}')
    expect(any('.jpg' in name for name in made), 'There are no pictures in the new folder')


def reading():
    """Reading a scan, by each way there is to it."""
    open_pdf('scan', 'searching.pdf')
    tap('Search in document')
    write('Riverside')
    tap('Recognize text')
    find('1 of 1', seconds=90)
    time.sleep(2)
    picture('searched')
    expect(not look_for('Recognize text', seconds=0), 'It still offers to read what it has just read')

    open_pdf('scan', 'tools.pdf', over_changes=True)
    tap('More$')
    tap('Tools')
    tap('Recognize text')
    find('Text recognized on 1 page', seconds=90)
    if not look_for('Search in document', APP, 2):
        tap('More$')  # A phone's bar has no room for it next to Save.
    tap('Search in document')
    write('Riverside')
    find('1 of 1')

    open_pdf('scan', 'holding.pdf', over_changes=True)
    time.sleep(2)
    x, y = first_letters()
    shell(f'input swipe {x} {y} {x} {y} 1200')
    tap('Copy$')
    if version() < 33:
        find('Copied')
    else:
        # Newer Androids show what was copied themselves, over our words. By the time that has settled, they are gone.
        print(f"  Android shows the copy: {'lipboardOverlay' in shell('dumpsys window windows')}")
        find('Contents', APP)
    picture('held')


def locked():
    open_pdf_soon = put('locked', 'locked.pdf')
    shell(f'am start -W -a android.intent.action.VIEW -t application/pdf --grant-read-uri-permission -d {open_pdf_soon} '
          f'-n {APP}/.MainActivity')
    find('Password required')
    write('lake')
    tap('Open$')
    find('Incorrect password')
    write('river')
    tap('Open$')
    find('More$', APP)


def refused():
    """Another app that hands over a document, but not the permission to read it."""
    start()
    address = put('report', 'refused.pdf')
    shell(f'am start -W -a android.intent.action.SEND -t application/pdf --eu android.intent.extra.STREAM {address} '
          f'-n {APP}/.MainActivity')
    find('Permission to open this file has expired')


def combining():
    """Two files picked at once, which Android hands over in another way than one."""
    # Named so that they stand side by side at the top of any list, however long.
    put('report', '1-first.pdf')
    put('letter', '1-second.pdf')
    start()
    tap('Create PDF')
    tap('Combine files')
    find_file('1-first.pdf').hold()
    time.sleep(1)
    choose('1-second.pdf')
    tap('(?i)(select|open)$', FILES)
    find('1-first', APP)
    find('1-second', APP)
    picture('combining')
    tap(r'Create PDF$', APP)
    find('More$', APP, 40)


def closed_in_the_background():
    """A document is tapped in another app after Android has closed this one."""
    open_pdf('report', 'before.pdf')
    shell('input keyevent HOME')
    close_in_the_background()
    open_pdf('letter', 'after.pdf')
    picture('reopened')


def closed_while_opening():
    put('report', 'waiting.pdf')
    start()
    tap('Open PDF')
    find_app(FILES)
    close_in_the_background()
    choose('waiting.pdf')
    find('More$', APP, 40)


def closed_while_saving():
    open_pdf('report', 'closed.pdf')
    tap('More$')
    tap('Save a copy')
    find_app(FILES)
    close_in_the_background()
    save_here()
    find('More$', APP, 40)
    size = size_of('closed (copy).pdf')
    expect(size > 10_000, f'The copy has {size} bytes')


def links():
    start()
    tap('Settings')
    tap('Help$')
    tap('Open$', APP)
    for _ in range(20):
        # The browser may have questions of its own first.
        if any(t.app and t.app not in (APP, 'com.android.systemui') for t in screen()):
            break
        time.sleep(1)
    else:
        raise Failed('No browser opened')
    picture('link')


def turning():
    """On its side and back, in the dark."""
    open_pdf('report', 'turning.pdf')
    shell('settings put system accelerometer_rotation 0')
    shell('settings put system user_rotation 1')
    shell('cmd uimode night yes')
    time.sleep(3)
    picture('sideways')
    find('More$', APP)
    shell('settings put system user_rotation 0')
    shell('cmd uimode night no')
    time.sleep(3)
    find('More$', APP)


JOURNEYS = [
    starts, scanning, saving, opening, sharing, printing, pictures, reading, locked, combining, refused,
    closed_in_the_background, closed_while_opening, closed_while_saving, links, turning,
]


def install():
    """The app as Google Play would send it if its parts are here (see build.yml), or else the APK people download."""
    parts = [str(p) for p in sorted((ROOT / 'build/parts').glob('*.apk'))]
    if parts:
        print('In parts:', ', '.join(Path(p).stem for p in parts))
        command = ['adb', 'install-multiple', *parts]
    else:
        command = ['adb', 'install', str(ROOT / 'build/app/outputs/flutter-apk/app-x86_64-release.apk')]
    # A device that has just started may drop its connection once more, and what is being installed with it.
    for _ in range(5):
        adb('wait-for-device')
        done = subprocess.run(command, capture_output=True, text=True, timeout=300)
        print(done.stdout.strip(), done.stderr.strip(), flush=True)
        if 'Success' in done.stdout:
            return
        time.sleep(10)
    sys.exit("The app can't be installed.")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    wanted = sys.argv[1:]
    adb('uninstall', APP)
    install()
    calm_down()
    adb('logcat', '-c')
    with (OUT / 'android.log').open('wb') as log:
        listener = subprocess.Popen(['adb', 'logcat'], stdout=log)
        wrong = []
        for journey in JOURNEYS:
            name = journey.__name__
            if wanted and name not in wanted:
                continue
            print(f'{name}', flush=True)
            began = time.time()
            try:
                journey()
                expect(process(), 'The app ended')
                print(f'  good, after {time.time() - began:.0f} s')
            except Exception as e:  # The others can still say something.
                wrong.append(f'{name}: {type(e).__name__}, {e}')
                print(f'  WRONG: {e}')
                picture(f'wrong-{name}')
                for thing in screen():
                    if thing.words:
                        print(f'    {thing.app}: {thing.words}')
                shell(f'pm clear {APP}')  # So that the next one starts with nothing in its way.
            sys.stdout.flush()
        time.sleep(2)
        listener.terminate()
    said = (OUT / 'android.log').read_text(errors='replace').split('\n')
    # In a release build Flutter reports its own errors as nothing but information.
    bad = re.compile(rf'FATAL EXCEPTION|ANR in {APP}| E (flutter|Paddlefish|MethodChannel)\b| I flutter *: #0 ')
    for i, line in enumerate(said):
        # That there is no scanner, or no camera, is no fault of the app, which says so.
        before = next((l for l in reversed(said[:i]) if ' I flutter' in l), '') if bad.search(line) else ''
        if bad.search(line) and NO_SCANNER not in before and NO_CAMERA not in before:
            wrong.append(line)
            print('\n'.join(said[max(0, i - 3):i + 25]))
    print('\n'.join(line for line in said if re.search(r' W Paddlefish| I flutter *: (?!#|\[IMPORTANT|PdfDocument )', line)))
    sys.exit('\n'.join(['', 'What went wrong:', *wrong]) if wrong else 0)


if __name__ == '__main__':
    main()
