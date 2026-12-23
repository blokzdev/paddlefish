import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/app.dart';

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
    await s.stage.tapText('Mark up');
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
    await s.stage.tapText('Fields');
    for (final answer in ['Maya Lindqvist', '(415) 555-0132', 'maya.lindqvist@example.com', '04/12/1986', '2']) {
      await s.stage.type(answer);
      await s.stage.tapTip('Next field');
    }
    await s.stage.tapText('Done');
    await s.shot('phone_fill');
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

  scene('organizing', (s) async {
    await s.open('guide', 'Slow rivers');
    await s.stage.tapTip('More');
    await s.stage.tapText('Organize pages');
    await s.stage.settle(900);
    await s.shot('phone_pages');
  });

  scene('the documents', (s) async {
    for (final (name, title) in [
      ('form', 'Volunteer form'),
      ('rental', 'Rental application'),
      ('letter', 'Boat quote'),
      ('guide', 'Slow rivers'),
    ]) {
      await s.open(name, title);
      await s.stage.tapTip('Back');
      await s.stage.settle();
    }
    await s.shot('phone_home');
  });
}
