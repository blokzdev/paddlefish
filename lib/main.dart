import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdfrx/pdfrx.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app.dart';
import 'core/files.dart';
import 'core/folders.dart';
import 'core/library.dart';
import 'core/services.dart';
import 'core/settings.dart';
import 'engine/engine.dart';
import 'features/settings/settings_page.dart';
import 'ui/feedback.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  DesktopFiles.arguments = arguments;
  if (kReleaseMode) ErrorWidget.builder = (_) => const Broken();
  SettingsPage.registerLicenses();
  pdfrxFlutterInitialize();
  final folders = await Folders.locate();
  final services = Services(
    files: Files.create(),
    folders: folders,
    settings: Settings(await SharedPreferences.getInstance()),
    library: Library(folders),
    engine: Engine(await folders.unpackFonts()),
  );
  runApp(PaddlefishApp(services: services));
  await folders.sweep();
  await services.library.sweepReceived();
}
