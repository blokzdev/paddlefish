import 'package:material_ui/material_ui.dart';

import 'link.dart';
import 'tokens.dart';

/// Our own documents (docs/PRIVACY.md, docs/TERMS.md) as they are written: headings, paragraphs, lists, **bold** words, and
/// addresses that stand on a line of their own.
class Prose extends StatelessWidget {
  const Prose(this.text, {super.key});

  /// Without its title, which the page around it has.
  final String text;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: .start,
    children: [for (final part in _parts(text).where((p) => !p.startsWith('# '))) _Part(part)],
  );

  /// Headings, paragraphs and list items, each on one line.
  static Iterable<String> _parts(String text) => text
      .split(RegExp(r'\n\s*\n|\n(?=- )'))
      .map((p) => p.replaceAll(RegExp(r'\s+'), ' ').trim())
      .where((p) => p.isNotEmpty);
}

class _Part extends StatelessWidget {
  const _Part(this.text);
  final String text;

  static Uri? _addressIn(String text) {
    if (text.contains(' ')) return null;
    if (text.startsWith('https://')) return Uri.tryParse(text);
    return text.contains('@') ? Uri(scheme: 'mailto', path: text) : null;
  }

  @override
  Widget build(BuildContext context) {
    final style = context.text.bodyLarge!.copyWith(height: 1.5);
    if (text.startsWith('## ')) {
      return Semantics(
        header: true,
        child: Padding(
          padding: const EdgeInsets.only(top: Gap.xl, bottom: Gap.s),
          child: Text(text.substring(3), style: context.text.titleMedium),
        ),
      );
    }
    if (text.startsWith('- ')) {
      return Padding(
        padding: const EdgeInsets.only(bottom: Gap.s),
        child: Row(
          crossAxisAlignment: .start,
          children: [
            SizedBox(
              width: Gap.l,
              child: ExcludeSemantics(child: Text('•', style: style)),
            ),
            Expanded(child: _words(text.substring(2), style)),
          ],
        ),
      );
    }
    if (_addressIn(text) case final url?) {
      return TextButton(
        style: TextButton.styleFrom(padding: EdgeInsets.zero),
        onPressed: () => openLink(context, url),
        child: Text(text),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.m),
      child: _words(text, style),
    );
  }

  static Widget _words(String text, TextStyle style) => Text.rich(
    TextSpan(
      style: style,
      children: [
        for (final (i, words) in text.split('**').indexed)
          TextSpan(
            text: words,
            style: i.isOdd ? const TextStyle(fontWeight: FontWeight.w700) : null,
          ),
      ],
    ),
  );
}
