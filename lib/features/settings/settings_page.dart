import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/services.dart';
import '../../core/settings.dart';
import '../../l10n/l10n.dart';
import '../../ui/feedback.dart';
import '../../ui/keys.dart';
import '../../ui/link.dart';
import '../../ui/mark.dart';
import '../../ui/sheet.dart';
import '../../ui/tokens.dart';
import 'policy_page.dart';
import 'shortcuts_sheet.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  static Route<void> route() => MaterialPageRoute(builder: (_) => const SettingsPage());

  static const _address = 'hello@paddlefish.app';

  @override
  Widget build(BuildContext context) {
    final settings = context.services.settings, library = context.services.library;
    Widget heading(String text) =>
        Padding(padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xl, Gap.xl, Gap.s), child: GroupTitle(text));
    const inset = EdgeInsets.symmetric(horizontal: Gap.xl);
    return Scaffold(
      appBar: AppBar(title: Text(l10n.settings)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListenableBuilder(
            listenable: Listenable.merge([settings, library]),
            builder: (context, _) => ListView(
              padding: EdgeInsets.only(bottom: Gap.xxl + MediaQuery.paddingOf(context).bottom),
              children: [
                heading(l10n.appearance),
                Padding(
                  padding: inset,
                  child: Segments(
                    options: {ThemeMode.system: l10n.system, ThemeMode.light: l10n.light, ThemeMode.dark: l10n.dark},
                    value: settings.theme,
                    onChanged: (v) => settings.theme = v,
                  ),
                ),
                heading(l10n.general),
                Builder(
                  builder: (row) => ListTile(
                    contentPadding: inset,
                    title: Text(l10n.language),
                    subtitle: Text(languages[settings.language] ?? l10n.systemDefault),
                    onTap: () => _pickLanguage(context, settings, from: row.place),
                  ),
                ),
                ListTile(
                  contentPadding: inset,
                  title: Text(l10n.authorName),
                  subtitle: Text(settings.author.isEmpty ? l10n.notSet : settings.author),
                  onTap: () async {
                    final name = await askText(
                      context,
                      title: l10n.authorName,
                      body: l10n.savedWithCommentsOtherAnnotations,
                      hint: l10n.nameOptional,
                      initial: settings.author,
                      action: l10n.save,
                      allowEmpty: true,
                    );
                    if (name != null) settings.author = name;
                  },
                ),
                if (Platform.isAndroid)
                  SwitchListTile(
                    contentPadding: inset,
                    title: Text(l10n.keepScreenOn),
                    value: settings.keepAwake,
                    onChanged: (v) => settings.keepAwake = v,
                  ),
                if (hasKeyboard)
                  ListTile(
                    contentPadding: inset,
                    title: Text(l10n.keyboardShortcuts),
                    onTap: () => showShortcuts(context),
                  ),
                heading(l10n.privacy),
                ListTile(
                  contentPadding: inset,
                  enabled: library.entries.isNotEmpty,
                  title: Text(l10n.clearHistory),
                  onTap: () async {
                    final sure = await confirm(
                      context,
                      title: l10n.clearHistoryQuestion,
                      body: l10n.recentDocumentsStarsBookmarksRemoved,
                      action: l10n.clear,
                    );
                    if (sure) library.clear();
                  },
                ),
                ListTile(
                  contentPadding: inset,
                  title: Text(l10n.privacyPolicy),
                  onTap: () => Navigator.push(context, PolicyPage.privacy()),
                ),
                heading(l10n.about),
                ListTile(
                  contentPadding: inset,
                  title: Text(l10n.help),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 20),
                  onTap: () => openLink(context, Uri.https('www.paddlefish.app', '/help')),
                ),
                ListTile(
                  contentPadding: inset,
                  title: Text(l10n.contactSupport),
                  subtitle: const Text(_address),
                  onTap: () => openLink(context, Uri(scheme: 'mailto', path: _address)),
                ),
                ListTile(
                  contentPadding: inset,
                  title: Text(l10n.termsOfUse),
                  onTap: () => Navigator.push(context, PolicyPage.terms()),
                ),
                ListTile(
                  contentPadding: inset,
                  title: Text(l10n.thirdPartyLicenses),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Paddlefish',
                    applicationIcon: const Padding(padding: EdgeInsets.all(Gap.m), child: PaddlefishMark(size: 64)),
                  ),
                ),
                ListTile(contentPadding: inset, title: Text(l10n.version), subtitle: const Text('1.2.0')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<void> _pickLanguage(BuildContext context, Settings settings, {Rect? from}) async {
  const system = '';
  final now = settings.language ?? system;
  final picked = await showChoices<String>(
    context,
    from: from,
    title: l10n.language,
    choices: [
      for (final MapEntry(key: tag, value: name) in {system: l10n.systemDefault, ...languages}.entries)
        SheetChoice(tag, tag == now ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded, name),
    ],
  );
  if (picked != null) settings.language = picked == system ? null : picked;
}
