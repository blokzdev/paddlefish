import 'package:material_ui/material_ui.dart';

/// A name that may be too long for its place. The end stays in sight, because that is where copies differ:
/// "Letter to the… (redacted)".
class FileName extends StatelessWidget {
  const FileName(this.name, {super.key, required this.style, this.maxLines = 1});
  final String name;
  final TextStyle style;
  final int maxLines;

  /// What the name ends in: notes in brackets or a short word. Without either, the last few letters have to do.
  static final _end = RegExp(r'(?:\s*\([^()]*\))+$|\s+\S{1,10}$');

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context), direction = Directionality.of(context);
    return LayoutBuilder(
      builder: (context, box) {
        bool fits(String words) {
          final text = TextPainter(
            text: TextSpan(text: words, style: style),
            textDirection: direction,
            textScaler: scaler,
            maxLines: maxLines,
          )..layout(maxWidth: box.maxWidth);
          final fits = !text.didExceedMaxLines;
          text.dispose();
          return fits;
        }

        return Text(
          fits(name) ? name : _shortened(fits) ?? name,
          semanticsLabel: name,
          maxLines: maxLines,
          overflow: TextOverflow.ellipsis,
          style: style,
        );
      },
    );
  }

  /// As much of the start as there is room for. Null if hardly any of it would be left.
  String? _shortened(bool Function(String words) fits) {
    final letters = name.characters.toList(), note = _end.firstMatch(name)?[0]?.characters.length ?? 0;
    final tail = note > 0 && note < 24 ? note : 6;
    if (letters.length <= tail) return null;
    final end = letters.sublist(letters.length - tail).join();
    String cut(int n) => '${letters.take(n).join().trimRight()}…$end';
    var low = 0, high = letters.length - tail;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      fits(cut(middle)) ? low = middle : high = middle - 1;
    }
    return low < 3 ? null : cut(low);
  }
}
