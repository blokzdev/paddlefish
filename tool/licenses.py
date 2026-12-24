#!/usr/bin/env python3
"""Gathers the licenses of what the app carries besides Dart packages, whose licenses Flutter adds by itself.

    flutter build apk --release   # says which libraries go in
    python3 tool/licenses.py

Run it whenever PDFium or a library in android/app/build.gradle.kts gets a new version; test/licenses_test.dart notices.
Writes assets/licenses/pdfium.gz and android.gz: {"of": what they belong to, "texts": [[names], license]...}.
"""
import collections, gzip, hashlib, io, json, re, sys, tarfile, urllib.parse, urllib.request, zipfile
from pathlib import Path

ROOT = Path(__file__).parent.parent
CACHE = Path.home() / '.gradle/caches/modules-2/files-2.1'


def write(name, of, texts):
    """Every license once, with the names of all it is for."""
    names, first = collections.defaultdict(set), {}
    for who, text in texts:
        plain = re.sub(r'\s+', ' ', text).strip()
        if plain:
            names[plain].add(who)
            first.setdefault(plain, text.replace('\r\n', '\n').strip('\n'))
    found = sorted(([sorted(who, key=str.lower), first[plain]] for plain, who in names.items()), key=lambda t: t[0][0].lower())
    data = json.dumps({'of': of, 'texts': found}, ensure_ascii=False).encode()
    path = ROOT / f'assets/licenses/{name}.gz'
    path.write_bytes(gzip.compress(data, 9, mtime=0))
    print(f'{path.name}: {len(found)} licenses, {path.stat().st_size // 1024} KB')


def pdfium():
    """From the archive that the build itself takes PDFium from."""
    packages = json.loads((ROOT / '.dart_tool/package_config.json').read_text())['packages']
    home = next(p['rootUri'] for p in packages if p['name'] == 'pdfium_dart')
    source = (Path(urllib.parse.urlparse(home).path) / 'lib/src/pdfium_archive_integrity.dart').read_text()
    release = re.search(r"pdfiumRelease = '([^']+)'", source)[1]
    archive = 'pdfium-android-arm64.tgz'
    right = re.search(rf"'{archive}':\s*'(\w+)'", source)[1]
    address = f'https://github.com/bblanchon/pdfium-binaries/releases/download/{release}/{archive}'
    data = urllib.request.urlopen(address, timeout=60).read()
    if hashlib.sha256(data).hexdigest() != right:
        sys.exit(f'{archive} is not the file it should be.')
    called = {
        'agg23': 'Anti-Grain Geometry', 'cpu_features': 'cpu_features', 'freetype': 'FreeType', 'harfbuzz': 'HarfBuzz',
        'icu': 'ICU', 'lcms': 'Little CMS', 'libjpeg_turbo': 'libjpeg-turbo', 'libopenjpeg': 'OpenJPEG',
        'pdfium': 'PDFium', 'abseil': 'Abseil', 'dragonbox-Apache2-LLVM': 'Dragonbox', 'dragonbox-Boost': 'Dragonbox',
    }
    with tarfile.open(fileobj=io.BytesIO(data)) as tar:
        write('pdfium', release, [
            (called.get(Path(m.name).stem, Path(m.name).stem), tar.extractfile(m).read().decode('utf-8', 'replace'))
            for m in tar if m.isfile() and re.match(r'(\./)?licenses/', m.name)
        ])


def android():
    """Google puts the licenses of what is in its libraries beside the code. The rest names its license."""
    said = ROOT / 'build/app/outputs/sdk-dependencies/release/sdkDependencies.txt'
    if not said.exists():
        sys.exit('Run flutter build apk --release first.')
    libraries = sorted(set(re.findall(r'groupId: "([^"]+)"\s+artifactId: "([^"]+)"[^}]*?version: "([^"]+)"', said.read_text())))
    texts, apache = [], None
    for group, name, version in libraries:
        for aar in (CACHE / group / name / version).glob('*/*.aar'):
            with zipfile.ZipFile(aar) as z:
                if 'third_party_licenses.json' not in z.namelist():
                    continue
                every = z.read('third_party_licenses.txt')
                for who, at in json.loads(z.read('third_party_licenses.json')).items():
                    text = every[at['start']:at['start'] + at['length']].decode('utf-8', 'replace')
                    texts.append((re.sub(r' \(\d+\)$', '', who), text))
                    if apache is None and text.strip().startswith('Apache License') and 'APPENDIX' in text:
                        apache = text
    for group, name, version in libraries:
        poms = list((CACHE / group / name / version).glob('*/*.pom'))
        named = ' '.join(re.findall(r'<license>\s*<name>(.*?)</name>', poms[0].read_text(encoding='utf-8'), re.S)) if poms else ''
        if 'Apache' in named:
            texts.append((f'{group}:{name}', apache))
        elif group.startswith(('com.google.android', 'com.google.mlkit', 'io.flutter')):
            pass  # Google's own terms, which are for those who build apps, and Flutter, which brings its license along.
        elif (group, name) == ('androidx.datastore', 'datastore-preferences-external-protobuf'):
            texts.append((f'{group}:{name}', next(t for who, t in texts if who == 'Protocol Buffers')))
        elif (group, name) == ('com.google.guava', 'listenablefuture'):
            texts.append((f'{group}:{name}', apache))
        else:
            sys.exit(f'Look up the license of {group}:{name}:{version} ({named or "none named"}).')
    write('android', [':'.join(l) for l in libraries if l[0] != 'io.flutter'], texts)


pdfium()
android()
