/// Making the words on scanned pages into text that can be searched, copied and redacted.
library;

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../viewer/viewer_model.dart';

/// Reads every page of [document] that is only a picture of text, or those among [pages]. Null if the user stops it.
Future<({int scans, List<PageReading> readings})?> readScans(
  Services services,
  PdfDocument document,
  Progress progress, {
  Set<int>? pages,
}) async {
  final readings = <PageReading>[], count = document.pages.length;
  var scans = 0;
  for (var n = 1; n <= count; n++) {
    if (progress.isStopped) return null;
    if (pages != null && !pages.contains(n)) continue;
    progress.value = count > 1 ? 'Reading page $n of $count' : 'Reading the page';
    if (!await services.engine.looksScanned(document, n)) continue;
    scans++;
    final reading = await readScan(services, document, n);
    if (reading.words.isNotEmpty) readings.add(reading);
  }
  return (scans: scans, readings: readings);
}

/// Reads page [n], turning it if it lies on its side or upside down.
Future<PageReading> readScan(Services services, PdfDocument document, int n) async {
  PageReading? best;
  var most = 0.0;
  for (final turns in const [0, 1, 3, 2]) {
    final picture = await services.engine.drawForReading(document, n, turns: turns);
    final reading = PageReading(picture, await services.reader.read(picture));
    final (:letters, :share) = _sense(reading);
    final sense = letters * share;
    if (best == null || sense > most * 1.3) (best, most) = (reading, sense);
    if (letters > 40 && share > 0.8) break;
  }
  return best!;
}

final _word = RegExp(r"^\p{P}*(\p{Lu}?\p{Ll}{2,}|\p{Lu}{3,}|\p{Lo}+)(['’-]\p{L}+)*\p{P}*$", unicode: true);
final _letter = RegExp(r'\p{L}', unicode: true);

/// How much of a reading makes sense: the letters in it that belong to likely words, and their share of all letters.
/// Pages the wrong way up come out as sCrapS wi7h oDd [apitals, or as words that don't run across.
({int letters, double share}) _sense(PageReading reading) {
  var all = 0, good = 0;
  for (final SeenWord(:text, corners: c) in reading.words) {
    final letters = _letter.allMatches(text).length, across = c[2] - c[0];
    all += letters;
    final runsAcross = across > (c[3] - c[1]).abs() && (letters < 4 || across > (c[7] - c[1]).abs());
    if (runsAcross && _word.hasMatch(text)) good += letters;
  }
  return (letters: good, share: all == 0 ? 0 : good / all);
}

/// What a scan could be called: the largest line near the top of [reading], if it looks like a title.
String? titleOf(PageReading reading) {
  String? best;
  var size = 0.0;
  for (final line in reading.words.splitBetween((a, b) => a.line != b.line)) {
    final text = line.map((w) => w.text).join(' '), letters = _letter.allMatches(text).length;
    final sensible = line.where(
      (w) => _word.hasMatch(w.text) || RegExp(r'^\p{P}*\d+\p{P}*$', unicode: true).hasMatch(w.text),
    );
    if (letters < 5 || line.length > 7 || text.length > 60 || sensible.length < line.length * 0.7) continue;
    if (line.first.corners[1] > reading.height * 0.45) continue;
    final high = [for (final w in line) w.corners[7] - w.corners[1]].average;
    // A line has to stand out from the one before it to be more of a title.
    if (high > size * 1.15) (best, size) = (text, high);
  }
  final clean = best?.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return clean?.replaceAll(RegExp(r'^[\s.,;-]+|[\s.,;-]+$'), '');
}

/// Makes the scans in the open document searchable. True if there is new text in it afterwards.
Future<bool> makeSearchable(BuildContext context, ViewerModel viewer) async {
  if (!await viewer.finishTyping() || !context.mounted) return false;
  viewer.markup.select(null);
  final services = context.services, session = viewer.session;
  final outcome = await attemptInSteps(context, 'Reading the text', (progress) async {
    final seen = await readScans(services, session.document, progress);
    if (seen == null) return null;
    if (seen.readings.isEmpty) return (scans: seen.scans, pages: 0);
    progress.value = 'Adding what was found';
    final words = await session.addReadings(seen.readings);
    return (scans: seen.scans, pages: words == 0 ? 0 : seen.readings.length);
  });
  if (outcome == null || !context.mounted) return false;
  final (:scans, :pages) = outcome;
  say(context, switch (pages) {
    0 when scans == 0 => 'There are no scans here. All the text can already be searched.',
    0 => 'No words could be made out on the scanned pages.',
    1 => 'One page can now be searched, copied and redacted.',
    _ => '$pages pages can now be searched, copied and redacted.',
  });
  return pages > 0;
}
