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
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.fromLTRB(Gap.xl, Gap.xl, Gap.xl, Gap.s),
      child: Semantics(
        header: true,
        child: Text(text, style: context.text.labelMedium!.copyWith(color: context.colors.primary)),
      ),
    );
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
                    options: const {ThemeMode.system: 'Match device', ThemeMode.light: 'Light', ThemeMode.dark: 'Dark'},
                    value: settings.theme,
                    onChanged: (v) => settings.theme = v,
                  ),
                ),
                heading('Documents'),
                ListTile(
                  contentPadding: inset,
                  title: const Text('Name on your comments'),
                  subtitle: Text(settings.author.isEmpty ? 'None. Marks are anonymous.' : settings.author),
                  onTap: () async {
                    final name = await askText(
                      context,
                      title: 'Name on your comments',
                      body: 'Anyone you send a marked-up PDF to can see this. Leave it empty to stay anonymous.',
                      hint: 'Your name',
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
                    title: const Text('Keep the screen on while reading'),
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
                  title: const Text('Your documents stay on this device'),
                  subtitle: const Text('What Paddlefish keeps, and what it never sees'),
                  onTap: () => Navigator.push(context, PolicyPage.privacy()),
                ),
                ListTile(
                  contentPadding: inset,
                  enabled: library.entries.isNotEmpty,
                  title: const Text('Clear the document list'),
                  subtitle: const Text('Forgets recents, stars and bookmarks. Your files stay where they are.'),
                  onTap: () async {
                    final sure = await confirm(
                      context,
                      title: 'Clear the document list?',
                      body: 'Recents, stars, bookmarks and covers are forgotten. Your files stay where they are.',
                      action: 'Clear',
                    );
                    if (sure) library.clear();
                  },
                ),
                heading('About'),
                ListTile(
                  contentPadding: inset,
                  title: const Text('Help and new versions'),
                  subtitle: const Text('On our website, in your browser'),
                  onTap: () => openLink(context, Uri.https('www.paddlefish.app', '/help')),
                ),
                ListTile(
                  contentPadding: inset,
                  title: const Text('Write to us'),
                  subtitle: const Text(_address),
                  onTap: () => openLink(context, Uri(scheme: 'mailto', path: _address)),
                ),
                ListTile(
                  contentPadding: inset,
                  title: const Text('Terms of use'),
                  subtitle: const Text('What you may do, and what we answer for'),
                  onTap: () => Navigator.push(context, PolicyPage.terms()),
                ),
                ListTile(
                  contentPadding: inset,
                  leading: const PaddlefishMark(size: 40),
                  title: const Text('Paddlefish by Blokz Development Co.'),
                  subtitle: const Text('Version 1.0.2. With the licenses of parts made by others'),
                  onTap: () => showLicensePage(
                    context: context,
                    applicationName: 'Paddlefish',
                    applicationIcon: const Padding(padding: EdgeInsets.all(Gap.m), child: PaddlefishMark(size: 64)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
