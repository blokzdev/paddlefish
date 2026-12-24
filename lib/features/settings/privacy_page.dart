import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../ui/link.dart';
import '../../ui/tokens.dart';

/// The privacy policy, straight from the file that is also on the web, so that there is only one.
class PrivacyPage extends StatefulWidget {
  const PrivacyPage({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const PrivacyPage());

  @override
  State<PrivacyPage> createState() => _PrivacyPageState();
}

class _PrivacyPageState extends State<PrivacyPage> {
  late final _text = rootBundle.loadString('docs/PRIVACY.md');

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Privacy policy')),
    body: FutureBuilder(
      future: _text,
      builder: (context, loaded) => SelectionArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: ListView(
              padding: EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, Gap.xxl + MediaQuery.paddingOf(context).bottom),
              // Without the title, which is above already.
              children: [for (final part in _parts(loaded.data ?? '').skip(1)) _Part(part)],
            ),
          ),
        ),
      ),
    ),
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
              child: Text('•', style: style),
            ),
            Expanded(child: Text(text.substring(2), style: style)),
          ],
        ),
      );
    }
    if (Uri.tryParse(text) case final url? when url.scheme == 'https') {
      return Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton(
          style: TextButton.styleFrom(padding: EdgeInsets.zero),
          onPressed: () => openLink(context, url),
          child: Text(text),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: Gap.m),
      child: Text(text, style: style),
    );
  }
}
