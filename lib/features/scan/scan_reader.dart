/// Making the words on scanned pages into text that can be searched, copied and redacted.
library;

import 'package:collection/collection.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart' show PdfDocument;

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../viewer/viewer_model.dart';

/// Reads every page of [document] that is only a picture of text, or those among [pages]. Null if the user stops it.
Future<({List<int> scans, List<PageReading> readings})?> readScans(
  Services services,
  PdfDocument document,
  Progress progress, {
  Set<int>? pages,
}) async {
  final scans = <int>[], readings = <PageReading>[], count = document.pages.length;
  for (var n = 1; n <= count; n++) {
    if (progress.isStopped) return null;
    if (pages != null && !pages.contains(n)) continue;
    progress.value = count > 1 ? 'Reading page $n of $count' : 'Reading the page';
    if (!await services.engine.looksScanned(document, n)) continue;
    scans.add(n);
    final reading = await readScan(services, document, n, isStopped: () => progress.isStopped);
    if (reading.words.isNotEmpty) readings.add(reading);
  }
  return progress.isStopped ? null : (scans: scans, readings: readings);
}

/// Reads page [n], turning it if it clearly lies on its side or upside down.
Future<PageReading> readScan(Services services, PdfDocument document, int n, {bool Function()? isStopped}) async {
  PageReading? best;
  var most = 0.0;
  for (final turns in const [0, 1, 3, 2]) {
    if (best != null && (isStopped?.call() ?? false)) break;
    final picture = await services.engine.drawForReading(document, n, turns: turns);
    final reading = PageReading(picture, await services.reader.read(picture));
    final (:letters, :share) = _sense(reading);
    final sense = letters * share, isClear = letters > 40 && share > 0.6 || letters > 15 && share > 0.9;
    // A blurred page has some letters whichever way it is turned. Then it stays as it is.
    if (best == null || isClear && sense > most * 1.3) (best, most) = (reading, sense);
    if (letters > 40 && share > 0.8) break;
  }
  return best!;
}

final _word = RegExp(r"^\p{P}*(\p{Lu}?\p{Ll}{2,}|\p{Lu}{3,}|\p{Lo}+)(['’-]\p{L}+)*\p{P}*$", unicode: true);
final _letter = RegExp(r'\p{L}', unicode: true);
final _long = RegExp(r'\p{L}{4}|\p{Lo}{2}', unicode: true);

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

/// What readers make of stains, pictures and smudges.
final _nonsense = RegExp(r'[\[\]{}<>«»|\\_^~=*]|^[^\p{L}\p{N}&+–-]+$', unicode: true);

/// What a scan could be called: the largest line near the top of [reading], if it looks like a title.
String? titleOf(PageReading reading) {
  // A name of misread letters is worse than none.
  if (_sense(reading).share < 0.6) return null;
  String? best;
  var size = 0.0;
  for (final line in reading.words.splitBetween((a, b) => a.line != b.line)) {
    final text = line.map((w) => w.text).join(' '), letters = _letter.allMatches(text).length;
    final sensible = line.where(
      (w) => _word.hasMatch(w.text) || RegExp(r'^\p{P}*\d+\p{P}*$', unicode: true).hasMatch(w.text),
    );
    if (letters < 5 || line.length > 7 || text.length > 60 || sensible.length < line.length * 0.7) continue;
    if (line.any((w) => _nonsense.hasMatch(w.text)) || !sensible.any((w) => _long.hasMatch(w.text))) continue;
    if (line.first.corners[1] > reading.height * 0.45) continue;
    final high = [for (final w in line) w.corners[7] - w.corners[1]].average;
    // A line has to stand out from the one before it to be more of a title.
    if (high > size * 1.15) (best, size) = (text, high);
  }
  return best == null ? null : Files.cleanName(best).replaceAll(RegExp(r'^[\s.,;-]+|[\s.,;-]+$'), '');
}

/// Makes the scans in the open document searchable. True if there is new text in it afterwards.
Future<bool> makeSearchable(BuildContext context, ViewerModel viewer) async {
  if (!await viewer.finishTyping() || !context.mounted) return false;
  viewer.markup.select(null);
  final services = context.services, session = viewer.session;
  final outcome = await attemptInSteps(context, 'Reading the text', (progress) async {
    final seen = await progress.unlessStopped(readScans(services, session.document, progress));
    if (seen == null) return null;
    final (:scans, :readings) = seen;
    var pages = 0;
    if (readings.isNotEmpty) {
      progress.value = 'Adding what was found';
      pages = (await session.addReadings(readings)).pages;
    }
    final blank = <int>[];
    for (final n in scans) {
      if (await services.engine.looksScanned(session.document, n)) blank.add(n);
    }
    viewer.reader.leaveBlank(blank);
    return (scans: scans, pages: pages, blank: blank);
  });
  if (outcome == null || !context.mounted) return false;
  final (:scans, :pages, :blank) = outcome;
  final unread = switch (blank) {
    [] => '',
    [final only] => ' No words could be made out on page $only.',
    _ => ' No words could be made out on ${blank.length} others.',
  };
  say(context, switch (pages) {
    0 when scans.isEmpty => 'There are no scans here. All the text can already be searched.',
    0 => 'No words could be made out on the scanned pages.',
    1 => 'One page can now be searched, copied and redacted.$unread',
    _ => '$pages pages can now be searched, copied and redacted.$unread',
  });
  return pages > 0;
}
