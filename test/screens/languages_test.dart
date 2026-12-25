import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/l10n/l10n.dart';

import 'stage.dart';
import 'tour.dart';

/// Every main screen on a narrow phone in every language. All of the words have to fit.
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  final only = Platform.environment['LANGUAGE'];

  for (final language in languages.keys.where((l) => l != 'en' && (only == null || l == only))) {
    testWidgets(language, (tester) async {
      final problems = <String>[];
      for (final MapEntry(key: name, value: open) in screens.entries) {
        final stage = await Stage.open(tester, size: const Size(360, 780), language: language);
        await open(stage);
        await stage.shot('languages/$name/$language');
        expect(tester.takeException(), isNull, reason: '$language, $name');
        problems.addAll(outOfReach(tester, const Size(360, 780)).map((p) => '$name: $p'));
        problems.addAll(cutShort(tester).map((p) => '$name: cut short: $p'));
        await tester.pumpWidget(const SizedBox());
      }
      expect(problems, isEmpty);
    }, variant: const TargetPlatformVariant({TargetPlatform.android}));
  }
}
