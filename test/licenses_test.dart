import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/features/settings/licenses.dart';

/// The licenses in the app have to be those of the versions in the app. If one of these fails, run tool/licenses.py.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map read(String name) =>
      jsonDecode(utf8.decode(gzip.decode(File('assets/licenses/$name.gz').readAsBytesSync()))) as Map;

  test('they belong to the PDFium that the app is built with', () {
    final packages = (jsonDecode(File('.dart_tool/package_config.json').readAsStringSync()) as Map)['packages'] as List;
    final home = packages.firstWhere((p) => (p as Map)['name'] == 'pdfium_dart') as Map;
    final source = File.fromUri(Uri.parse('${home['rootUri']}/lib/src/pdfium_archive_integrity.dart'))
        .readAsStringSync();
    expect(source, contains("pdfiumRelease = '${read('pdfium')['of']}'"));
  });

  test('they belong to the libraries of the Android app', () {
    final gradle = File('android/app/build.gradle.kts').readAsStringSync();
    final wanted = RegExp(r'implementation\("([^"]+)"\)').allMatches(gradle).map((m) => m[1]);
    expect(wanted, isNotEmpty);
    expect(read('android')['of'], containsAll(wanted));
  });

  test('the list has all of them', () async {
    registerLicenses();
    final entries = await LicenseRegistry.licenses.toList();
    Iterable<LicenseEntry> of(String package) => entries.where((e) => e.packages.contains(package));
    expect(of('PDFium').map((e) => e.paragraphs.first.text), containsAll(['PDFium', 'FreeType', 'ICU', 'OpenJPEG']));
    expect(of('Android libraries and Google ML Kit').length, greaterThan(100));
    expect(of('Homemade Apple'), hasLength(1));
    expect(of('DocAligner'), hasLength(1));
  });
}
