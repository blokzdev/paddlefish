import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/core/folders.dart';
import 'package:paddlefish/features/scan/paper_draft.dart';
import 'package:path/path.dart' as p;

void main() {
  late Folders folders;
  setUp(() {
    final root = Directory.systemTemp.createTempSync('drafts');
    addTearDown(() => root.deleteSync(recursive: true));
    folders = Folders('${root.path}/data', '${root.path}/temp');
  });

  Sheet photograph(PaperDraft draft, {String? name}) =>
      Sheet((File(draft.photoFile())..writeAsStringSync('photo')).path, name: name);

  test('what was done with the photos is there after the app was closed', () {
    final draft = PaperDraft(folders);
    final [first, second, third] = [
      for (final name in [null, 'IMG_2.jpg', null]) photograph(draft, name: name),
    ];
    draft.arrange([first, second, third]);
    draft
      ..arrange([third, second])
      ..keep();
    const corners = [Point(0.1, 0.2), Point(0.9, 0.2), Point(0.8, 0.9), Point(0.1, 0.9)];
    third
      ..corners = corners
      ..isSettled = true
      ..turns = 3;
    second.isClean = false;
    draft.keep();

    final kept = PaperDraft.left(folders).single;
    expect(
      [for (final s in kept.sheets) s.photo],
      [third.photo, second.photo],
      reason: 'in their order, without the first',
    );
    expect(kept.sheets.first.corners, corners);
    expect((kept.sheets.first.isSettled, kept.sheets.first.turns, kept.sheets.first.isClean), (true, 3, true));
    expect((kept.sheets.last.name, kept.sheets.last.isClean, kept.sheets.last.corners), ('IMG_2.jpg', false, null));
    expect(kept.photoFile(), isNot(anyOf(first.photo, second.photo, third.photo)));

    // The one that was removed can come back, and then stays.
    kept
      ..arrange([Sheet(first.photo), ...kept.sheets])
      ..keep();
    expect(PaperDraft.left(folders).single.sheets, hasLength(3));
  });

  test('a photo that the app was closed on is there too, even without a note', () {
    final draft = PaperDraft(folders);
    draft
      ..arrange([photograph(draft)])
      ..keep();
    final late = photograph(draft);
    expect(PaperDraft.left(folders).single.sheets.last.photo, late.photo);
    final note = File(p.join(p.dirname(late.photo), 'pages.json'));
    for (final broken in [
      '{"sheets": [{"pho',
      '[]',
      '{"sheets": [{"photo": "0000.jpg", "corners": [[1, 2], [], 3, 4]}]}',
    ]) {
      note.writeAsStringSync(broken);
      expect(PaperDraft.left(folders).single.sheets, hasLength(2), reason: broken);
    }
  });

  test('photos for one PDF are not mixed with those for another, and go for good', () {
    final [one, other] = [PaperDraft(folders), PaperDraft(folders)];
    for (final draft in [one, other]) {
      draft
        ..arrange([photograph(draft)])
        ..keep();
    }
    final left = PaperDraft.left(folders);
    expect([for (final d in left) d.sheets.length], [1, 1]);
    left.first.drop();
    expect(PaperDraft.left(folders).single.sheets.single.photo, left.last.sheets.single.photo);

    // Nothing is left to go on with once every photo was removed.
    left.last
      ..arrange([])
      ..keep();
    expect(PaperDraft.left(folders), isEmpty);
    expect(Directory(folders.photos).listSync(), isEmpty);
  });
}
