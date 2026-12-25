import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paddlefish/core/settings.dart';

import 'stage.dart';

const folded = Size(368, 864), unfolded = Size(832, 864), onItsSide = Size(864, 368);

/// Folding, turning and resizing in the middle of things.
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const android = TargetPlatformVariant({TargetPlatform.android});

  /// How far down its page the line right below the bar is, from 0 to 1.
  double line(WidgetTester tester) {
    final viewer = viewerOf(tester), sheet = viewer.pdf.layout.pageLayouts[viewer.page - 1];
    final at = viewer.pdf.visibleRect.top + viewer.moves.covered.top / viewer.pdf.currentZoom;
    return (at - sheet.top) / sheet.height;
  }

  testWidgets('the line being read stays at the top, and the bars stay', (tester) async {
    final stage = await Stage.open(tester, size: folded);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    final viewer = viewerOf(tester);
    viewer.moves.goTo(4, down: 0.4);
    await stage.settle();
    final before = viewer.pdf.visibleRect, read = line(tester);
    expect(read, closeTo(0.4, 0.03));

    for (final size in [unfolded, onItsSide, unfolded]) {
      await stage.resize(size);
      expect(viewer.page, 4, reason: '$size');
      expect(line(tester), closeTo(read, 0.005), reason: '$size');
      expect(viewer.tucked, isFalse, reason: '$size');
      // As wide as the screen in each.
      expect(viewer.pdf.visibleRect.width, closeTo(viewer.pdf.layout.documentSize.width, 1), reason: '$size');
      expect(find.text('Annotate').hitTestable(), findsOneWidget, reason: '$size');
    }
    await stage.resize(folded);
    expect((viewer.pdf.visibleRect.topLeft - before.topLeft).distance, lessThan(1));
  }, variant: android);

  testWidgets('a spot looked at closely stays in the middle', (tester) async {
    final stage = await Stage.open(tester, size: folded);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    final viewer = viewerOf(tester), pdf = viewer.pdf;
    viewer.moves.goTo(3, down: 0.3);
    await stage.settle();
    final sheet = pdf.layout.pageLayouts[2];
    await viewer.moves.zoomAt(sheet.topLeft + Offset(sheet.width * 0.7, sheet.height * 0.5));
    await stage.settle();
    final before = pdf.visibleRect, clear = viewer.moves.covered;
    expect(before.width, lessThan(pdf.layout.documentSize.width * 0.9));
    Offset middle() => pdf.localToDocument(viewer.moves.covered.deflateRect(Offset.zero & pdf.viewSize).center);
    final spot = middle();

    await stage.resize(unfolded);
    expect((middle().dy - spot.dy).abs(), lessThan(1));
    expect(pdf.visibleRect.contains(spot), isTrue);
    await stage.resize(folded);
    expect(viewer.moves.covered, clear);
    expect((pdf.visibleRect.topLeft - before.topLeft).distance, lessThan(1));
    expect(viewer.page, 3);
  }, variant: android);

  testWidgets('pages shown whole stay whole', (tester) async {
    final stage = await Stage.open(tester, size: folded);
    stage.services.settings.layout = PageLayout.single;
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    final viewer = viewerOf(tester);
    viewer.moves.goTo(5);
    await stage.settle();
    for (final size in [unfolded, onItsSide, folded]) {
      await stage.resize(size);
      final sheet = viewer.pdf.layout.pageLayouts[4], seen = viewer.pdf.visibleRect;
      expect(viewer.page, 5, reason: '$size');
      expect(seen.inflate(1).contains(sheet.topLeft) && seen.inflate(1).contains(sheet.bottomRight), isTrue);
      expect(seen.center.dx, closeTo(sheet.center.dx, 1), reason: '$size');
    }
  }, variant: android);
}
