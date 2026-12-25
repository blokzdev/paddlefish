import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:collection/collection.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/files.dart';
import '../../core/services.dart';
import '../../engine/engine.dart';
import '../../ui/feedback.dart';
import '../../ui/prose.dart';
import '../../ui/sheet.dart';
import '../../ui/takes_focus.dart';
import '../../ui/tokens.dart';
import '../markup/markup_painter.dart';
import '../markup/style_options.dart';
import '../markup/tools.dart';
import '../viewer/page_spot.dart';
import '../viewer/viewer_model.dart';
import 'signatures.dart';

/// Picks a signature or makes one, then puts it [into] a field, or in the reader's hand to go where they tap.
Future<void> sign(BuildContext context, ViewerModel viewer, {PdfField? into}) async {
  final form = viewer.form;
  viewer.markup.take(null);
  final signature = await showSheet<Signature>(context, width: 480, builder: (_) => _SignatureSheet(form.pad));
  if (signature == null) return;
  form.pad.clear();
  form.signature = signature;
  into == null ? viewer.markup.take(MarkTool.sign, quietly: true) : await signField(viewer, into);
}

/// Puts the signature in hand on the page, standing on the line that was tapped, and picks it to be moved.
Future<void> signAt(ViewerModel viewer, PageSpot spot, Offset at) async {
  final form = viewer.form, signature = form.signature!, wide = signature.aspect;
  // As tall as the last one, or about as people write.
  final last = form.lastSigned == null ? null : viewer.session.mark(form.lastSigned!);
  final tall = last == null ? min(150 / wide, 40.0) : spot.box(last.rect).height / spot.zoom;
  final h = min(tall * spot.zoom, spot.rect.width * 0.8 / wide);
  final box = Rect.fromCenter(center: at - Offset(0, h * 0.35), width: h * wide, height: h);
  final mark = signature.markIn(spot.keepIn(box), spot, author: viewer.settings.author);
  form.lastSigned = mark.id;
  viewer.markup.take(null);
  await viewer.markup.add(mark, label: 'Sign', pick: true);
}

/// Puts the signature in hand in the middle of what can be seen, from where the arrow keys can move it.
Future<void> signInView(ViewerModel viewer) async {
  final spot = PageSpot.of(viewer.pdf, viewer.moves.largest), seen = viewer.pdf.visibleRect;
  if (spot == null) return;
  final window = Rect.fromPoints(
    viewer.pdf.documentToLocal(seen.topLeft),
    viewer.pdf.documentToLocal(seen.bottomRight),
  );
  await signAt(viewer, spot, spot.rect.intersect(window).center);
}

/// Puts the signature in hand in [field], in place of any already there.
Future<void> signField(ViewerModel viewer, PdfField field) async {
  final form = viewer.form, signature = form.signature!, spot = PageSpot.of(viewer.pdf, field.page);
  viewer.markup.take(null);
  if (spot == null) return;
  final room = spot.box(field.rect), zoom = spot.zoom;
  // Some fields are hardly taller than a line of print. A signature may rise above those, as it does on paper.
  final h = min(room.height.clamp(20 * zoom, 70 * zoom), room.width / signature.aspect), w = h * signature.aspect;
  final box = Rect.fromLTWH(
    room.left + min(4 * zoom, (room.width - w) / 2),
    h > room.height ? room.bottom - h : room.center.dy - h / 2,
    w,
    h,
  );
  await viewer.markup.add(
    signature.markIn(spot.keepIn(box), spot, author: viewer.settings.author),
    label: 'Sign',
    instead: form.signatureIn(field),
  );
}

class _SignatureSheet extends StatefulWidget {
  const _SignatureSheet(this.pad);

  /// What is drawn so far. It stays when the sheet slips away by accident.
  final SignaturePad pad;

  @override
  State<_SignatureSheet> createState() => _SignatureSheetState();
}

enum _Way { draw, type, picture }

class _SignatureSheetState extends State<_SignatureSheet> {
  late final _shelf = SignatureShelf(context.services.folders);
  late bool _making = _shelf.all.isEmpty || widget.pad.strokes.isNotEmpty;
  bool _keep = true;
  _Way _way = _Way.draw;
  int _color = signatureInks.first;

  late final _strokes = widget.pad.strokes;
  final _name = TextEditingController(), _chosen = GlobalKey();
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
    if (made == null) return setState(() => _problem = 'The signature is too small. Try again.');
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
  Widget build(BuildContext context) => SheetBody(
    title: _making ? 'Signature' : 'Sign',
    trailing: !_making
        ? null
        : Row(
            mainAxisSize: .min,
            children: [
              if (_shelf.all.isNotEmpty)
                TextButton(onPressed: () => setState(() => _making = false), child: const Text('Show saved')),
              IconButton(
                tooltip: 'About signatures',
                onPressed: () => _explain(context),
                icon: const Icon(Icons.info_outline_rounded),
              ),
            ],
          ),
    footer: !_making
        ? null
        : _Footer(keep: _keep, onKeep: (v) => setState(() => _keep = v), onUse: _ready ? _use : null),
    children: _making ? _maker(context) : _saved(context),
  );

  static Future<void> _explain(BuildContext context) => showSheet<void>(
    context,
    builder: (context) => const SheetBody(
      title: 'About signatures',
      children: [
        Prose(
          'A picture of the signature is placed on the page. This is sufficient for many documents.\n\n'
          'It is not a certified digital signature, which proves who signed and that nothing has changed since. Some '
          'documents require one, or a signature in ink, or a witness.\n\n'
          'If in doubt, ask the recipient.',
        ),
      ],
    ),
  );

  List<Widget> _saved(BuildContext context) => [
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
      title: 'Delete signature?',
      body: 'Signed documents are not affected.',
      action: 'Delete',
    );
    if (!sure || !mounted) return;
    await attempt(context, () async => _shelf.remove(s));
    if (mounted) setState(() => _making = _shelf.all.isEmpty);
  }

  List<Widget> _maker(BuildContext context) => [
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
              child: _Pad(pad: widget.pad, color: _color, pen: _pen, onChanged: () => setState(() => _problem = null)),
            ),
          ],
        ),
      ),
    ),
    const SizedBox(height: Gap.xs),
    Row(
      children: [
        _inks(),
        const Spacer(),
        IconButton(
          tooltip: 'Undo stroke',
          onPressed: _strokes.isEmpty ? null : () => setState(_strokes.removeLast),
          icon: const Icon(Icons.undo_rounded),
        ),
        IconButton(
          tooltip: 'Clear',
          onPressed: _strokes.isEmpty ? null : () => setState(_strokes.clear),
          icon: const Icon(Icons.delete_outline_rounded),
        ),
      ],
    ),
  ];

  List<Widget> _typing(BuildContext context) => [
    TakesFocus(
      builder: (focus) => TextField(
        controller: _name,
        focusNode: focus,
        textCapitalization: TextCapitalization.words,
        maxLength: 40,
        onSubmitted: (_) => _ready ? unawaited(_use()) : null,
        decoration: const InputDecoration(hintText: 'Name or initials', counterText: ''),
        onChanged: (_) {
          setState(() => _problem = null);
          // Above a keyboard there may be room for the name and one signature. Nobody should have to type blind.
          WidgetsBinding.instance.addPostFrameCallback((_) {
            final chosen = _chosen.currentContext;
            if (chosen != null) unawaited(Scrollable.ensureVisible(chosen, alignmentPolicy: .keepVisibleAtEnd));
          });
        },
      ),
    ),
    const SizedBox(height: Gap.m),
    for (final row in _hands.indexed.slices(2))
      Padding(
        padding: const EdgeInsets.only(bottom: Gap.s),
        child: Row(
          spacing: Gap.s,
          children: [
            for (final (i, family) in row) Expanded(key: i == _hand ? _chosen : null, child: _style(i, family)),
          ],
        ),
      ),
    Align(alignment: Alignment.centerLeft, child: _inks()),
  ];

  Widget _style(int i, String family) => Semantics(
    button: true,
    selected: i == _hand,
    label: 'Style ${i + 1}',
    excludeSemantics: true,
    child: _Paper(
      selected: i == _hand,
      onTap: () => setState(() => _hand = i),
      child: SizedBox(
        height: 64,
        child: Center(
          child: FittedBox(
            child: Padding(
              // Some of these reach well above and below their line.
              padding: const EdgeInsets.symmetric(horizontal: Gap.xl, vertical: Gap.m),
              child: Text(
                _name.text.trim().isEmpty ? 'Name' : _name.text.trim(),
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
  );

  List<Widget> _photographing(BuildContext context) => [
    SizedBox(
      height: 190,
      child: _Paper(
        child: _busy
            ? const Center(child: CircularProgressIndicator(semanticsLabel: 'Finding the signature'))
            : _picture == null
            ? const Center(
                child: Padding(
                  padding: EdgeInsets.all(Gap.xl),
                  child: Text(
                    'Sign on plain paper and take a photo. The background is removed.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Color(0xFF45555B)),
                  ),
                ),
              )
            : Padding(
                padding: const EdgeInsets.all(Gap.l),
                child: Image.memory(_picture!.png, semanticLabel: 'Signature'),
              ),
      ),
    ),
    const SizedBox(height: Gap.xs),
    TextButton.icon(
      onPressed: _busy ? null : _pickPicture,
      icon: const Icon(Icons.image_outlined),
      label: Text(_picture == null ? 'Choose picture' : 'Choose another picture'),
    ),
  ];

  Widget _inks() => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      for (final c in signatureInks)
        InkSwatch(color: c, selected: c == _color, onTap: () => setState(() => _color = c)),
    ],
  );
}

/// The choice to save the signature is beside the button, as a keyboard would cover it further up.
class _Footer extends StatelessWidget {
  const _Footer({required this.keep, required this.onKeep, required this.onUse});
  final bool keep;
  final ValueChanged<bool> onKeep;
  final VoidCallback? onUse;

  @override
  Widget build(BuildContext context) => FooterRow(
    aside: Tooltip(
      message: 'Save this signature on this device',
      child: MergeSemantics(
        child: InkWell(
          borderRadius: BorderRadius.circular(Corner.m),
          onTap: () => onKeep(!keep),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              ExcludeFocus(
                child: Checkbox(value: keep, onChanged: (v) => onKeep(v!)),
              ),
              const Padding(
                padding: EdgeInsets.only(right: Gap.l),
                child: Text('Save'),
              ),
            ],
          ),
        ),
      ),
    ),
    child: FilledButton(
      onPressed: onUse,
      child: const Text('Use signature', textAlign: TextAlign.center),
    ),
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
  const _Pad({required this.pad, required this.color, required this.pen, required this.onChanged});
  final SignaturePad pad;
  final int color;
  final double pen;
  final VoidCallback onChanged;

  @override
  State<_Pad> createState() => _PadState();
}

class _PadState extends State<_Pad> {
  int? _pointer;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => _paper(widget.pad.strokes, box.maxWidth, widget.pad.scaleFor(box.maxWidth)),
  );

  /// Shown smaller when the pad has become too narrow for what is on it.
  Widget _paper(List<List<Offset>> strokes, double width, double scale) => Listener(
    onPointerDown: (e) {
      if (_pointer != null) return;
      _pointer = e.pointer;
      widget.pad.begin(e.localPosition, width);
      widget.onChanged();
    },
    onPointerMove: (e) {
      if (e.pointer != _pointer || strokes.isEmpty) return;
      final last = strokes.last, at = e.localPosition / scale;
      if ((last.last - at).distance < 1.2) return;
      last.add(at);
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
        painter: _InkPainter(strokes, Color(0xFF000000 | widget.color), widget.pen, scale),
      ),
    ),
  );
}

class _InkPainter extends CustomPainter {
  _InkPainter(this.strokes, this.color, this.pen, [this.scale = 1]);
  final List<List<Offset>> strokes;
  final Color color;
  final double pen, scale;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = pen
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.scale(scale);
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
