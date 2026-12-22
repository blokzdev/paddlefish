import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import '../markup/markup_dock.dart';
import '../markup/markup_painter.dart';
import '../viewer/page_spot.dart';
import '../viewer/viewer_model.dart';
import 'signatures.dart';

/// Picks a signature or makes one, then puts it [into] a field, or on the page ready to be moved.
Future<void> sign(BuildContext context, ViewerModel viewer, {PdfField? into}) async {
  viewer.markup.take(null);
  final signature = await showModalBottomSheet<Signature>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const _SignatureSheet(),
  );
  if (signature == null) return;
  final PageSpot spot;
  final Rect box;
  if (into != null) {
    final there = PageSpot.of(viewer.pdf, into.page);
    if (there == null) return;
    final room = there.box(into.rect);
    final w = min(room.width, room.height * signature.aspect);
    (spot, box) = (there, Rect.fromCenter(center: room.center, width: w, height: w / signature.aspect));
  } else {
    // About as big as people write, however tall or wide the signature is.
    final landing = landingPlace(viewer, signature.aspect, min(170, 70 * signature.aspect));
    if (landing == null) return;
    (spot, box) = landing;
  }
  await viewer.markup.add(signature.markIn(box, spot, author: viewer.settings.author), label: 'Sign', pick: true);
}

class _SignatureSheet extends StatefulWidget {
  const _SignatureSheet();

  @override
  State<_SignatureSheet> createState() => _SignatureSheetState();
}

enum _Way { draw, type, picture }

class _SignatureSheetState extends State<_SignatureSheet> {
  late final _shelf = SignatureShelf(context.services.folders);
  late bool _making = _shelf.all.isEmpty;
  bool _keep = true;
  _Way _way = _Way.draw;
  int _color = _inks.first;

  static const _inks = [0x14213D, 0x1B2A30, 0x1D3FA8];

  final _strokes = <List<Offset>>[];
  final _name = TextEditingController();
  int _hand = 0;
  ({Uint8List png, Size size})? _picture;
  bool _busy = false;
  String? _problem;

  static const _hands = ['Dancing Script', 'Mrs Saint Delafield', 'Homemade Apple', 'Caveat'];

  /// Pen width on the pad, in pixels.
  static const _pen = 3.0;

  @override
  void dispose() {
    _shelf.dispose();
    _name.dispose();
    super.dispose();
  }

  bool get _ready => switch (_way) {
    _Way.draw => _strokes.isNotEmpty,
    _Way.type => _name.text.trim().isNotEmpty,
    _Way.picture => _picture != null,
  };

  Future<void> _use() async {
    final made = await attempt(context, () async {
      final signature = switch (_way) {
        _Way.draw => Signature.drawn(_strokes, pen: _pen, color: _color),
        _Way.type => await _typed(),
        _Way.picture => Signature.picture(_picture!.png, _picture!.size),
      };
      if (signature != null && _keep) _shelf.add(signature);
      return signature;
    });
    if (!mounted) return;
    if (made == null) return setState(() => _problem = 'That was too small to use. Try again.');
    Navigator.pop(context, made);
  }

  /// Draws the typed name large and trims it to its ink.
  Future<Signature?> _typed() async {
    const height = 260.0;
    final words = _words(_hands[_hand], height * 0.5, _name.text.trim(), _color);
    // Script letters lean out of their boxes, so leave room all round.
    final size = Size(words.width + height, height);
    final recorder = ui.PictureRecorder();
    words
      ..paint(Canvas(recorder), Offset(height / 2, (height - words.height) / 2))
      ..dispose();
    final picture = recorder.endRecording();
    final image = await picture.toImage(size.width.round(), size.height.round());
    picture.dispose();
    final trimmed = await trimToInk(image);
    image.dispose();
    return trimmed == null ? null : Signature.picture(trimmed.png, trimmed.size);
  }

  static TextPainter _words(String family, double size, String text, int color) => TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(fontFamily: family, fontSize: size, color: Color(0xFF000000 | color), height: 1.4),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();

  Future<void> _pickPicture() async {
    setState(() => _problem = null);
    await attempt(context, () async {
      final services = context.services, sources = await services.files.pick(FileKind.image);
      if (sources.isEmpty) return;
      if (mounted) setState(() => _busy = true);
      try {
        final path = services.folders.workFile();
        await services.files.fetch(sources.first, path);
        final ink = await liftInk(await File(path).readAsBytes());
        if (!mounted) return;
        setState(() {
          _picture = ink;
          _problem = ink == null ? "No signature found. Use a clear photo of dark ink on plain paper." : null;
        });
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(Gap.xl, 0, Gap.xl, Gap.xl + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _making ? _maker(context) : _saved(context),
      ),
    ),
  );

  List<Widget> _saved(BuildContext context) => [
    Text('Sign', style: context.text.titleLarge),
    const SizedBox(height: Gap.l),
    for (final s in _shelf.all)
      Padding(
        padding: const EdgeInsets.only(bottom: Gap.m),
        child: Row(
          children: [
            Expanded(
              child: Semantics(
                button: true,
                label: 'Use this signature',
                child: _Paper(
                  onTap: () => Navigator.pop(context, s),
                  child: Padding(
                    padding: const EdgeInsets.all(Gap.m),
                    child: SizedBox(
                      height: 56,
                      child: Center(
                        child: AspectRatio(
                          aspectRatio: s.aspect,
                          child: s.image != null
                              ? Image.memory(s.image!, fit: BoxFit.contain)
                              : CustomPaint(painter: _SignaturePainter(s)),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: 'Delete signature',
              onPressed: () => _delete(s),
              icon: const Icon(Icons.delete_outline_rounded),
            ),
          ],
        ),
      ),
    TextButton.icon(
      onPressed: () => setState(() => _making = true),
      icon: const Icon(Icons.add_rounded),
      label: const Text('New signature or initials'),
    ),
  ];

  Future<void> _delete(Signature s) async {
    final sure = await confirm(
      context,
      title: 'Delete this signature?',
      body: 'Documents you already signed keep theirs.',
      action: 'Delete',
    );
    if (!sure || !mounted) return;
    await attempt(context, () async => _shelf.remove(s));
    if (mounted) setState(() => _making = _shelf.all.isEmpty);
  }

  List<Widget> _maker(BuildContext context) => [
    Row(
      children: [
        if (_shelf.all.isNotEmpty)
          IconButton(
            tooltip: 'Back to saved signatures',
            onPressed: () => setState(() => _making = false),
            icon: const Icon(Icons.arrow_back_rounded),
          ),
        Expanded(child: Text('Your signature', style: context.text.titleLarge)),
      ],
    ),
    const SizedBox(height: Gap.m),
    Segments(
      options: const {_Way.draw: 'Draw', _Way.type: 'Type', _Way.picture: 'Picture'},
      value: _way,
      onChanged: (v) => setState(() {
        _way = v;
        _problem = null;
      }),
    ),
    const SizedBox(height: Gap.m),
    ...switch (_way) {
      _Way.draw => _drawing(context),
      _Way.type => _typing(context),
      _Way.picture => _photographing(context),
    },
    if (_problem != null)
      Padding(
        padding: const EdgeInsets.only(top: Gap.s),
        child: Text(_problem!, style: context.text.bodyMedium!.copyWith(color: context.colors.error)),
      ),
    const SizedBox(height: Gap.s),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: _keep,
      onChanged: (v) => setState(() => _keep = v),
      title: const Text('Keep for next time'),
      subtitle: const Text('Stored only on this device'),
    ),
    const SizedBox(height: Gap.s),
    Align(
      alignment: Alignment.centerRight,
      child: FilledButton(onPressed: _ready ? _use : null, child: const Text('Use signature')),
    ),
  ];

  List<Widget> _drawing(BuildContext context) => [
    SizedBox(
      height: 190,
      child: _Paper(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Something to write on, a little above the bottom.
            Positioned(left: 24, right: 24, bottom: 48, child: Container(height: 1, color: const Color(0xFFC9D3D6))),
            if (_strokes.isEmpty)
              const Positioned(
                left: 24,
                bottom: 20,
                child: ExcludeSemantics(
                  child: Text('Sign above the line', style: TextStyle(color: Color(0xFF66777D), fontSize: 13)),
                ),
              ),
            Semantics(
              label: 'Signature pad',
              child: _Pad(
                strokes: _strokes,
                color: _color,
                pen: _pen,
                onChanged: () => setState(() => _problem = null),
              ),
            ),
          ],
        ),
      ),
    ),
    const SizedBox(height: Gap.xs),
    Row(
      children: [
        _inkRow(context),
        const Spacer(),
        TextButton(
          onPressed: _strokes.isEmpty ? null : () => setState(_strokes.removeLast),
          child: const Text('Undo stroke'),
        ),
        TextButton(onPressed: _strokes.isEmpty ? null : () => setState(_strokes.clear), child: const Text('Clear')),
      ],
    ),
  ];

  List<Widget> _typing(BuildContext context) => [
    TextField(
      controller: _name,
      autofocus: true,
      textCapitalization: TextCapitalization.words,
      inputFormatters: const [],
      maxLength: 40,
      decoration: const InputDecoration(hintText: 'Your name or initials', counterText: ''),
      onChanged: (_) => setState(() => _problem = null),
    ),
    const SizedBox(height: Gap.m),
    for (final (i, family) in _hands.indexed)
      Padding(
        padding: const EdgeInsets.only(bottom: Gap.s),
        child: Semantics(
          button: true,
          selected: i == _hand,
          label: 'Style ${i + 1}',
          excludeSemantics: true,
          child: _Paper(
            selected: i == _hand,
            onTap: () => setState(() => _hand = i),
            child: SizedBox(
              height: 60,
              child: Center(
                child: FittedBox(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Gap.xl),
                    child: Text(
                      _name.text.trim().isEmpty ? 'Your name' : _name.text.trim(),
                      style: TextStyle(
                        fontFamily: family,
                        fontSize: 34,
                        height: 1.4,
                        color: Color(0xFF000000 | _color).withValues(alpha: _name.text.trim().isEmpty ? 0.4 : 1),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    Align(alignment: Alignment.centerLeft, child: _inkRow(context)),
  ];

  List<Widget> _photographing(BuildContext context) => [
    SizedBox(
      height: 190,
      child: _Paper(
        child: _busy
            ? const Center(child: CircularProgressIndicator(semanticsLabel: 'Finding your signature'))
            : _picture == null
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(Gap.xl),
                  child: Text(
                    'Sign plain paper, take a photo, and Paddlefish lifts the ink off the page.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF45555B)),
                  ),
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(Gap.l),
                child: Image.memory(_picture!.png, semanticLabel: 'Your signature'),
              ),
      ),
    ),
    const SizedBox(height: Gap.xs),
    TextButton.icon(
      onPressed: _busy ? null : _pickPicture,
      icon: const Icon(Icons.image_outlined),
      label: Text(_picture == null ? 'Choose a picture' : 'Choose another picture'),
    ),
  ];

  Widget _inkRow(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final (c, name) in const [(0x14213D, 'Navy'), (0x1B2A30, 'Black'), (0x1D3FA8, 'Blue')])
        Semantics(
          button: true,
          selected: c == _color,
          label: '$name ink',
          child: InkResponse(
            radius: 24,
            onTap: () => setState(() => _color = c),
            child: SizedBox.square(
              dimension: 44,
              child: Center(
                child: Container(
                  width: c == _color ? 30 : 24,
                  height: c == _color ? 30 : 24,
                  decoration: BoxDecoration(
                    color: Color(0xFF000000 | c),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: c == _color ? context.palette.roe : context.palette.hairline,
                      width: c == _color ? 3 : 1,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
    ],
  );
}

/// White whatever the theme, because that's what the signature will land on.
class _Paper extends StatelessWidget {
  const _Paper({required this.child, this.onTap, this.selected = false});
  final Widget child;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(Corner.m),
      side: BorderSide(color: selected ? context.palette.roe : context.palette.hairline, width: selected ? 2 : 1),
    ),
    child: onTap == null ? child : InkWell(onTap: onTap, child: child),
  );
}

/// Takes ink. Wins every touch, or the sheet would slide away mid-signature.
class _Pad extends StatefulWidget {
  const _Pad({required this.strokes, required this.color, required this.pen, required this.onChanged});
  final List<List<Offset>> strokes;
  final int color;
  final double pen;
  final VoidCallback onChanged;

  @override
  State<_Pad> createState() => _PadState();
}

class _PadState extends State<_Pad> {
  int? _pointer;

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (e) {
      if (_pointer != null) return;
      _pointer = e.pointer;
      widget.strokes.add([e.localPosition]);
      widget.onChanged();
    },
    onPointerMove: (e) {
      if (e.pointer != _pointer || widget.strokes.isEmpty) return;
      final last = widget.strokes.last;
      if ((last.last - e.localPosition).distance < 1.2) return;
      last.add(e.localPosition);
      widget.onChanged();
    },
    onPointerUp: (e) => _pointer = e.pointer == _pointer ? null : _pointer,
    onPointerCancel: (e) => _pointer = e.pointer == _pointer ? null : _pointer,
    child: RawGestureDetector(
      behavior: HitTestBehavior.opaque,
      gestures: {
        EagerGestureRecognizer: GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
          EagerGestureRecognizer.new,
          (_) {},
        ),
      },
      child: CustomPaint(
        size: Size.infinite,
        painter: _InkPainter(widget.strokes, Color(0xFF000000 | widget.color), widget.pen),
      ),
    ),
  );
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.strokes, this.color, this.pen);
  final List<List<Offset>> strokes;
  final Color color;
  final double pen;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = pen
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final s in strokes) {
      canvas.drawPath(strokePath([for (final o in s) PdfPoint(o.dx, o.dy)], (p) => Offset(p.x, p.y)), paint);
    }
  }

  @override
  bool shouldRepaint(_InkPainter old) => true;
}

class _SignaturePainter extends CustomPainter {
  _SignaturePainter(this.signature);
  final Signature signature;

  @override
  void paint(Canvas canvas, Size size) => _InkPainter(
    [
      for (final s in signature.strokes) [for (final o in s) Offset(o.dx * size.width, o.dy * size.height)],
    ],
    Color(0xFF000000 | signature.color),
    signature.pen * size.width,
  ).paint(canvas, size);

  @override
  bool shouldRepaint(_SignaturePainter old) => old.signature != signature;
}
