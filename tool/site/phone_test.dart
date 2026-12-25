import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:paddlefish/app.dart';
import 'package:pdfrx_engine/pdfrx_engine.dart';

import '../../test/engine/support.dart';
import '../../test/screens/stage.dart' show StageReader;
import 'scenes.dart';

/// `tool/site/pictures.sh` runs this.
void main() {
  scene('reading', (s) async {
    await s.open('guide', 'Slow rivers');
    await s.shot('phone_read');
    await s.stage.tapTip('View');
    await s.shot('phone_view');
  });

  scene('marking up', (s) async {
    await s.open('letter', 'Boat quote');
    final at = await s.places(['Thank you', r'$1,055', 'The patch']);
    await s.stage.tapText('Annotate');
    await s.stage.tapText('Highlight');
    final patch = at['The patch']!;
    await s.draw([patch.topLeft + const Offset(2, 5), patch.topLeft + Offset(patch.width * 0.84, 5)]);
    await s.stage.tapText('Draw');
    await s.circle(at[r'$1,055']!.inflate(9));
    await s.shot('phone_mark');
  });

  scene('signing', (s) async {
    await s.open('signup', 'Autumn river trip');
    await s.stage.tapText('Fill & sign');
    await s.stage.tapText('Next field');
    for (final answer in ['Maya Lindqvist', '(415) 555-0132', 'maya.lindqvist@example.com', '04/12/1986', '2']) {
      await s.stage.type(answer);
      await s.stage.tapTip('Next field');
    }
    await s.stage.tapText('Done');
    await s.stage.tapText('Sign');
    await s.stage.tapText('Type');
    await s.stage.type('Maya Lindqvist');
    await s.shot('phone_signature');
    await s.stage.tapText('Use signature');
    final page = s.tester.getSize(find.byType(PaddlefishApp));
    await s.tester.tapAt(Offset(page.width * 0.5, page.height * 0.585));
    await s.stage.settle();
    await s.shot('phone_sign');
  });

  scene('editing', (s) async {
    await s.open('letter', 'Boat quote');
    final at = await s.places(['Thank you']);
    await s.stage.tapText('Edit');
    await s.stage.settle(1200);
    await s.tester.tapAt(at['Thank you']!.center);
    await s.stage.settle();
    await s.shot('phone_edit');
  });

  scene('redacting', (s) async {
    await s.open('rental', 'Rental application');
    await s.redact();
    await s.stage.tapText('Find');
    await s.stage.waitFor(find.textContaining('Email addresses'));
    await s.shot('phone_find');
    await s.stage.tap(find.textContaining(RegExp(r'^Mark \d+ places$')));
    await s.stage.tapText('Redact');
    await s.stage.settle(2500);
    await s.shot('phone_redact');
  });

  late PdfDocument paper;
  scene(
    'scanning',
    reader: () async {
      await startEngine();
      return StageReader(paper = await PdfDocument.openFile('tool/store/documents/recipe.pdf'));
    },
    (s) async {
      await s.stage.openDocument(
        File(await scanOf(paper, 1)).copySync('${s.stage.root.path}/Aunt Vera’s cake.pdf').path,
      );
      await s.stage.tapTip('Search in document');
      await s.stage.type('butter');
      await s.stage.waitFor(find.text('Recognize text'));
      await s.stage.tapText('Recognize text');
      await s.stage.waitFor(find.textContaining('1 of'));
      await s.stage.settle(4500);
      await s.shot('phone_scan');
    },
  );

  scene('organizing', (s) async {
    await s.open('guide', 'Slow rivers');
    await s.stage.tapTip('More');
    await s.stage.tapText('Organize pages');
    await s.stage.settle(900);
    await s.shot('phone_pages');
  });

  scene('combining', (s) async {
    final card = '${s.stage.root.path}/Aunt Vera’s cake.jpg';
    await startEngine();
    final recipe = await PdfDocument.openFile('tool/store/documents/recipe.pdf');
    File(card).writeAsBytesSync(img.encodeJpg(await snap(recipe, 1, 'recipe-card', scale: 2)));
    s.stage.files.nextPick = [card, s.document('letter', 'Boat quote'), s.document('guide', 'Slow rivers')];
    await s.stage.tapText('Create PDF');
    await s.stage.tapText('Combine files');
    await s.stage.waitFor(find.text('Add PDFs or pictures'));
    await s.stage.settle(900);
    await s.shot('phone_combine');
  });

  scene('numbering', (s) async {
    await s.open('guide', 'Slow rivers');
    await s.stage.tapTip('More');
    await s.stage.tapText('Tools');
    await s.stage.tapText('Page numbers');
    await s.stage.settle(900);
    await s.shot('phone_numbers');
  });
}
