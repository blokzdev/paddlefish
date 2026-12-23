import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'scenes.dart';

/// `tool/site/pictures.sh` runs this.
void main() {
  scene('reading', size: desktop, (s) async {
    await s.open('guide', 'Slow rivers');
    await s.stage.tapText('Contents');
    await s.stage.settle(900);
    await s.key(LogicalKeyboardKey.digit0);
    await s.shot('desktop_read');
  });

  scene('marking up', size: desktop, (s) async {
    await s.open('letter', 'Boat quote');
    final at = await s.places(['Thank you', 'The patch', 'Replace']);
    await s.stage.tapText('Mark up');
    await s.stage.tapText('Highlight');
    final patch = at['The patch']!;
    await s.draw([patch.topLeft + const Offset(2, 8), patch.topLeft + Offset(patch.width * 0.84, 8)]);
    await s.stage.tapText('Draw');
    await s.circle(at['Replace']!.inflate(12));
    await s.shot('desktop_mark');
  });

  scene('filling in', size: desktop, (s) async {
    await s.open('signup', 'Autumn river trip');
    await s.stage.tapText('Fill & sign');
    await s.stage.tapText('Fields');
    for (final answer in ['Maya Lindqvist', '(415) 555-0132', 'maya.lindqvist@example.com', '04/12/1986']) {
      await s.stage.type(answer);
      await s.stage.tapTip('Next field');
    }
    await s.shot('desktop_fill');
  });

  scene('editing', size: desktop, (s) async {
    await s.open('letter', 'Boat quote');
    final at = await s.places(['The patch']);
    await s.stage.tapText('Edit');
    await s.stage.settle(1200);
    await s.tester.tapAt(at['The patch']!.center, kind: PointerDeviceKind.mouse);
    await s.stage.settle(900);
    await s.shot('desktop_edit');
  });

  scene('redacting', size: desktop, (s) async {
    await s.open('rental', 'Rental application');
    await s.redact();
    await s.stage.tapText('Find');
    await s.stage.waitFor(find.textContaining('Email addresses'));
    await s.stage.settle(900);
    await s.shot('desktop_find');
    await s.stage.tap(find.textContaining(RegExp(r'^Mark \d+ places$')));
    await s.shot('desktop_marked');
    await s.stage.tapText('Redact');
    await s.stage.settle(2500);
    await s.shot('desktop_redact');
  });

  scene('organizing', size: desktop, (s) async {
    await s.open('guide', 'Slow rivers');
    await s.stage.tapTip('More');
    await s.stage.tapText('Organize pages');
    await s.stage.settle(1200);
    await s.shot('desktop_pages');
  });
}
