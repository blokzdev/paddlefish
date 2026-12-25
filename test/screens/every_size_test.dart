import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'stage.dart';
import 'tour.dart';

const sizes = {
  'phone': phone,
  'small phone': Size(320, 568),
  'phone on its side': Size(852, 393),
  'small phone on its side': Size(640, 360),
  'half a phone': Size(393, 420),
  'folded': Size(368, 864),
  'unfolded': Size(832, 864),
  '7-inch tablet': Size(600, 960),
  '7-inch tablet on its side': Size(960, 600),
  'tablet': Size(834, 1112),
  '10-inch tablet': desktop,
  'half a Chromebook': Size(683, 720),
};

/// Opens each main screen once and changes the size of the device around it. Nothing may overflow, and no button may
/// end up where a finger can't get to it.
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  for (final MapEntry(key: name, value: open) in screens.entries) {
    testWidgets(name, (tester) async {
      final stage = await Stage.open(tester);
      await open(stage);
      expect(await unclear(tester), isEmpty, reason: '$name, read aloud');
      for (final MapEntry(key: device, value: size) in [...sizes.entries, sizes.entries.first]) {
        await stage.resize(size);
        await stage.shot('sizes/$name/$device');
        expect(tester.takeException(), isNull, reason: '$name, $device');
        expect(outOfReach(tester, size), isEmpty, reason: '$name, $device');
      }
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));

    // What was opened on a phone stays as it opened. Where there is room it opens as a card, beside what asked for it.
    for (final device in ['7-inch tablet', 'small phone on its side']) {
      testWidgets('$name, opened on a $device', (tester) async {
        final size = sizes[device]!, stage = await Stage.open(tester, size: size);
        await open(stage);
        await stage.shot('sizes/$name/opened on a $device');
        expect(tester.takeException(), isNull);
        expect(outOfReach(tester, size), isEmpty);
      }, variant: const TargetPlatformVariant({TargetPlatform.android}));
    }
  }
}
