import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/l10n.dart';
import '../../ui/prose.dart';
import '../../ui/scrolls_by_key.dart';
import '../../ui/tokens.dart';

/// The privacy policy or the terms of use, straight from the files that are also on the web, so that there is only one of
/// each. Nobody has to have seen them to open a PDF.
class PolicyPage extends StatefulWidget {
  const PolicyPage._(this.title, this.file);
  final String title, file;

  static Route<void> privacy() => _route(l10n.privacyPolicy, 'docs/PRIVACY.md');
  static Route<void> terms() => _route(l10n.termsOfUse, 'docs/TERMS.md');
  static Route<void> _route(String title, String file) => MaterialPageRoute(builder: (_) => PolicyPage._(title, file));

  @override
  State<PolicyPage> createState() => _PolicyPageState();
}

class _PolicyPageState extends State<PolicyPage> {
  late final _text = rootBundle.loadString(widget.file);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(widget.title)),
    body: FutureBuilder(
      future: _text,
      builder: (context, loaded) => SelectionArea(
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(Gap.xl, Gap.s, Gap.xl, Gap.xxl + MediaQuery.paddingOf(context).bottom),
          child: ScrollsByKey(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: SizedBox(width: double.infinity, child: Prose(loaded.data ?? '')),
              ),
            ),
          ),
        ),
      ),
    ),
  );
}
