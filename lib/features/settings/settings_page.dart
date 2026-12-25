import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../core/services.dart';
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
      appBar: AppBar(title: const Text('Settings')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListenableBuilder(
            listenable: Listenable.merge([settings, library]),
            builder: (context, _) => ListView(
              padding: EdgeInsets.only(bottom: Gap.xxl + MediaQuery.paddingOf(context).bottom),
              children: [
                heading('Appearance'),
                Padding(
                  padding: inset,
                  child: Segments(
                    options: const {ThemeMode.system: 'System', ThemeMode.light: 'Light', ThemeMode.dark: 'Dark'},
                    value: settings.theme,
                    onChanged: (v) => settings.theme = v,
                  ),
                ),
                heading('General'),
                ListTile(
                  contentPadding: inset,
                  title: const Text('Author name'),
                  subtitle: Text(settings.author.isEmpty ? 'Not set' : settings.author),
                  onTap: () async {
                    final name = await askText(
                      context,
                      title: 'Author name',
                      body: 'Saved with comments and other annotations. Visible to anyone who opens the PDF.',
                      hint: 'Name (optional)',
                      initial: settings.author,
                      action: 'Save',
                      allowEmpty: true,
                    );
                    if (name != null) settings.author = name;
                  },
                ),
                if (Platform.isAndroid)
                  SwitchListTile(
                    contentPadding: inset,
                    title: const Text('Keep screen on'),
                    value: settings.keepAwake,
                    onChanged: (v) => settings.keepAwake = v,
                  ),
                if (hasKeyboard)
                  ListTile(
                    contentPadding: inset,
                    title: const Text('Keyboard shortcuts'),
                    onTap: () => showShortcuts(context),
                  ),
                heading('Privacy'),
                ListTile(
                  contentPadding: inset,
                  enabled: library.entries.isNotEmpty,
                  title: const Text('Clear history'),
                  onTap: () async {
                    final sure = await confirm(
                      context,
                      title: 'Clear history?',
                      body: 'Recent documents, stars and bookmarks are removed. The files are not deleted.',
                      action: 'Clear',
                    );
                    if (sure) library.clear();
                  },
                ),
                ListTile(
                  contentPadding: inset,
                  title: const Text('Privacy policy'),
                  onTap: () => Navigator.push(context, PolicyPage.privacy()),
                ),
                heading('About'),
                ListTile(
                  contentPadding: inset,
                  title: const Text('Help'),
                  trailing: const Icon(Icons.open_in_new_rounded, size: 20),
                  onTap: () => openLink(context, Uri.https('www.paddlefish.app', '/help')),
                ),
                ListTile(
                  contentPadding: inset,
                  title: const Text('Contact support'),
                  subtitle: const Text(_address),
                  onTap: () => openLink(context, Uri(scheme: 'mailto', path: _address)),
                ),
                ListTile(
                  contentPadding: inset,
                  title: const Text('Terms of use'),
                  onTap: () => Navigator.push(context, PolicyPage.terms()),
                ),
                ListTile(
                  contentPadding: inset,
                  title: const Text('Third-party licenses'),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Paddlefish',
                    applicationIcon: const Padding(padding: EdgeInsets.all(Gap.m), child: PaddlefishMark(size: 64)),
                  ),
                ),
                const ListTile(contentPadding: inset, title: Text('Version'), subtitle: Text('1.1.0')),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
