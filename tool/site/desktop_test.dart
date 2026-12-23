import 'package:flutter/services.dart';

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
}
