import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paddlefish/core/settings.dart';
import 'package:paddlefish/engine/engine.dart';
import 'package:paddlefish/features/fill/signatures.dart';
import 'package:pdfrx/pdfrx.dart' show PdfRectExt;

import 'stage.dart';

const folded = Size(368, 864), unfolded = Size(832, 864), onItsSide = Size(852, 393);

/// Folding, turning and resizing in the middle of something. What someone is busy with has to stay before them.
void main() {
  LiveTestWidgetsFlutterBinding().framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;
  const android = TargetPlatformVariant({TargetPlatform.android});

  /// Like [Stage.resize], with a keyboard of [keyboard] on the screen afterwards.
  Future<void> resize(Stage stage, Size size, {double keyboard = 0}) async {
    stage.tester.view.viewInsets = FakeViewPadding(bottom: keyboard * stage.tester.view.devicePixelRatio);
    await stage.resize(size);
  }

  /// Where [area] of [page] is on the screen.
  Rect placeOf(WidgetTester tester, int page, PdfRect area) {
    final pdf = viewerOf(tester).pdf;
    final box = area.toRectInDocument(page: pdf.pages[page - 1], pageRect: pdf.layout.pageLayouts[page - 1]);
    return Rect.fromPoints(pdf.documentToGlobal(box.topLeft)!, pdf.documentToGlobal(box.bottomRight)!);
  }

  /// What no bar and no keyboard lies on.
  Rect clear(WidgetTester tester) {
    final ratio = tester.view.devicePixelRatio;
    final view = Offset.zero & tester.view.physicalSize / ratio;
    final dock = find.text('Annotate').hitTestable();
    final bottom = tester.view.viewInsets.bottom > 0
        ? view.bottom - tester.view.viewInsets.bottom / ratio
        : dock.evaluate().isEmpty
        ? view.bottom
        : tester.getRect(dock).top;
    return Rect.fromLTRB(view.left, tester.view.padding.top / ratio, view.right, bottom);
  }

  void expectInside(Rect inner, Rect outer, String reason) => expect(
    outer.inflate(1).contains(inner.topLeft) && outer.inflate(1).contains(inner.bottomRight),
    isTrue,
    reason: '$reason: $inner is not in $outer',
  );

  testWidgets('typing goes on in the same field', (tester) async {
    final stage = await Stage.open(tester, size: folded);
    await stage.openDocument(stage.fixture('form', as: 'Volunteer form'));
    await stage.tapText('Fill & sign');
    await stage.tapText('Next field');
    await resize(stage, folded, keyboard: 290);
    await stage.type('Zoë');
    final form = viewerOf(tester).form, name = form.current!;
    for (final (what, size, keyboard) in [
      ('unfolded', unfolded, 290.0),
      ('folded', folded, 290.0),
      ('on its side', onItsSide, 190.0),
      ('upright', folded, 290.0),
    ]) {
      await resize(stage, size, keyboard: keyboard);
      await stage.shot('resizing/typing $what');
      expect(form.current?.name, name.name, reason: what);
      expect(form.isTyping, isTrue, reason: what);
      final free = clear(tester), bar = tester.getRect(Stage.tip('Next field'));
      expectInside(
        placeOf(tester, name.page, name.rect),
        Rect.fromLTRB(free.left, free.top, free.right, bar.top),
        what,
      );
      await stage.type('Zoë, $what');
    }
    await resize(stage, folded);
    await stage.tapText('Done');
    expect(viewerOf(tester).session.fields.firstWhere((f) => f.name == 'name').value, 'Zoë, upright');
  }, variant: android);

  testWidgets('one page at a time shows every field on the way through a form', (tester) async {
    final stage = await Stage.open(tester, size: unfolded);
    stage.services.settings.layout = PageLayout.single;
    await stage.openDocument(stage.fixture('claim', as: 'Claim'));
    await stage.tapText('Fill & sign');
    await stage.tapText('Next field');
    final form = viewerOf(tester).form, seen = <String>{};
    for (var i = 0; i < 40 && seen.add('${form.current?.name} ${form.current?.index}'); i++) {
      final field = form.current!;
      if (form.isTyping) await resize(stage, unfolded, keyboard: 290);
      final bar = tester.getRect(Stage.tip('Next field'));
      final free = clear(tester);
      expectInside(
        placeOf(tester, field.page, field.rect),
        Rect.fromLTRB(free.left, free.top, free.right, bar.top),
        field.name,
      );
      await resize(stage, unfolded);
      await stage.tapTip('Next field');
    }
    expect(seen.length, greaterThan(5));
  }, variant: android);

  testWidgets('a mark, a found word and picked words stay in sight', (tester) async {
    final stage = await Stage.open(tester, size: unfolded);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    final viewer = viewerOf(tester);

    Future<void> through(String what, int page, PdfRect Function() area) async {
      for (final size in [folded, onItsSide, unfolded, folded, unfolded]) {
        await stage.resize(size);
        await stage.shot('resizing/$what ${size.width.round()}');
        expectInside(placeOf(tester, page, area()), clear(tester), '$what at ${size.width}');
      }
    }

    await stage.tapTip('Search in document');
    await stage.type('gravel');
    await stage.settle(1200);
    final found = viewer.search.place!;
    await through('found', found.page, () => found.area);
    await stage.tapTip('Close search');

    const rect = PdfRect(400, 140, 560, 90);
    await viewer.markup.add(const Markup(id: 'low', type: MarkupType.rectangle, page: 3, rect: rect), pick: true);
    viewer.moves.goTo(3);
    await stage.settle();
    viewer.moves.show(3, rect);
    await stage.settle();
    await through('mark', 3, () => rect);
  }, variant: android);

  testWidgets('lists move beside the pages once there is room', (tester) async {
    final stage = await Stage.open(tester, size: folded);
    await stage.openDocument(stage.fixture('report', as: 'Riverside survey report'));
    final viewer = viewerOf(tester);
    await stage.tapText('Contents');
    expect(viewer.panel, isFalse);
    await stage.resize(const Size(900, 864));
    await stage.shot('resizing/contents beside the pages');
    expect(viewer.panel, isTrue);
    expect(find.text('Chapters').hitTestable(), findsOne);
    expect(find.text('Annotate').hitTestable(), findsOne);
    await stage.resize(folded);
    expect(find.text('Chapters').hitTestable(), findsNothing);
  }, variant: android);

  testWidgets('a small dialog keeps its field and what went wrong above the keyboard', (tester) async {
    final stage = await Stage.open(tester, size: onItsSide);
    stage.files.nextPick = [stage.fixture('locked', as: 'Locked')];
    await stage.tapText('Open PDF');
    await stage.waitFor(find.byType(TextField));
    await resize(stage, onItsSide, keyboard: 190);
    await stage.shot('resizing/password');
    expectInside(tester.getRect(find.byType(TextField)), clear(tester), 'the field');
    await stage.type('wrong');
    await stage.tapText('Open');
    await stage.settle(1000);
    await stage.shot('resizing/password wrong');
    expectInside(tester.getRect(find.byType(TextField)), clear(tester), 'the field and what is wrong');
    expect(find.text('Open').hitTestable(), findsOneWidget);
  }, variant: android);

  testWidgets('a signature that is being drawn stays whole', (tester) async {
    final stage = await Stage.open(tester, size: unfolded);
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await stage.tapText('Fill & sign');
    await stage.tapText('Sign');
    Rect pad() => tester.getRect(find.bySemanticsLabel('Signature pad'));
    Future<void> draw(double from, double to) async {
      final p = pad(), finger = await tester.startGesture(p.centerLeft + Offset(p.width * from, 0));
      for (var i = 1; i <= 12; i++) {
        final x = from + (to - from) * i / 12;
        await finger.moveTo(p.centerLeft + Offset(p.width * x, i.isEven ? 25 : -25));
        await tester.pump(const Duration(milliseconds: 16));
      }
      await finger.up();
      await stage.settle(200);
    }

    await draw(0.05, 0.9);
    await stage.shot('resizing/sign unfolded');
    await stage.resize(folded);
    await stage.shot('resizing/sign folded');
    // A dot at the end, drawn on the small pad.
    await draw(0.92, 0.96);
    await stage.resize(unfolded);
    await stage.shot('resizing/sign unfolded again');
    await stage.tapText('Use signature');
    final drawn = SignatureShelf(stage.services.folders).all.single;
    expect(drawn.strokes, hasLength(2));
    // As wide as both together, and in the same order from left to right.
    expect(drawn.strokes.first.last.dx, inInclusiveRange(0.85, 0.99));
    expect(drawn.strokes.last.first.dx, greaterThan(drawn.strokes.first.last.dx));
  }, variant: android);

  testWidgets('a message fits the screen again after folding', (tester) async {
    final stage = await Stage.open(tester, size: unfolded);
    await stage.openDocument(stage.fixture('letter', as: 'Boat quote'));
    await viewerOf(tester).markup
        .add(const Markup(id: 'one', type: MarkupType.rectangle, page: 1, rect: PdfRect(100, 500, 200, 400)));
    await stage.settle(300);
    await stage.tapText('Save');
    await stage.waitFor(find.text('Keep original'));
    for (final size in [folded, onItsSide, unfolded]) {
      await stage.resize(size);
      await stage.shot('resizing/message ${size.width.round()}');
      final box = tester.getRect(find.ancestor(of: find.text('Keep original'), matching: find.byType(Material)).at(1));
      expect(box.left, greaterThanOrEqualTo(8), reason: '$size');
      expect(box.right, lessThanOrEqualTo(size.width - 8), reason: '$size');
      expect(box.width, lessThanOrEqualTo(600), reason: '$size');
      expect(find.text('Keep original').hitTestable(), findsOneWidget, reason: '$size');
      expect(find.text('Annotate').hitTestable(), findsOneWidget, reason: '$size');
    }
  }, variant: android);
}
