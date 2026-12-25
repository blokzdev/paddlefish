import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// The licenses of what others made, for the page that Flutter fills with those of the Dart packages. Fonts, the
/// network that finds paper, PDFium and Android's libraries don't come as such packages. See tool/licenses.py.
void registerLicenses() => LicenseRegistry.addLicense(() async* {
  yield LicenseEntryWithLineBreaks(const [
    'Bricolage Grotesque',
    'Instrument Sans',
    'Caveat',
    'Dancing Script',
    'Mrs Saint Delafield',
    'Arimo',
    'Tinos',
    'Cousine',
    'Noto Sans',
    'Noto Serif',
  ], await rootBundle.loadString('assets/fonts/OFL.txt'));
  yield LicenseEntryWithLineBreaks(const [
    'Homemade Apple',
  ], await rootBundle.loadString('assets/fonts/HomemadeApple-LICENSE.txt'));
  yield LicenseEntryWithLineBreaks(const ['DocAligner'], await rootBundle.loadString('assets/paper/LICENSE.txt'));
  yield* _packed('PDFium', 'pdfium');
  if (defaultTargetPlatform == TargetPlatform.android) yield* _packed('Android libraries and Google ML Kit', 'android');
});

/// All under one name, each text after the parts that it is for.
Stream<LicenseEntry> _packed(String package, String file) async* {
  final packed = await rootBundle.load('assets/licenses/$file.gz');
  final data = jsonDecode(utf8.decode(gzip.decode(Uint8List.sublistView(packed)))) as Map;
  for (final [List parts, String text] in data['texts'] as List) {
    yield LicenseEntryWithLineBreaks([package], '${parts.join(', ')}\n\n$text');
  }
}
