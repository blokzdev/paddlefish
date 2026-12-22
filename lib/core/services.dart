import 'package:flutter/widgets.dart';

import '../engine/engine.dart';
import 'files.dart';
import 'folders.dart';
import 'library.dart';
import 'settings.dart';
import 'text_reader.dart';

/// Everything a screen may need, created once at start-up.
class Services {
  Services({
    required this.files,
    required this.folders,
    required this.settings,
    required this.library,
    required this.engine,
    this.reader = const TextReader(),
  });

  final Files files;
  final Folders folders;
  final Settings settings;
  final Library library;
  final Engine engine;
  final TextReader reader;

  /// Set by an open document. Answers whether it is fine to leave, after offering to save.
  Future<bool> Function()? leaveGuard;

  Future<bool> mayLeave() async => await leaveGuard?.call() ?? true;
}

class ServicesScope extends InheritedWidget {
  const ServicesScope({super.key, required this.services, required super.child});
  final Services services;

  @override
  bool updateShouldNotify(ServicesScope old) => services != old.services;
}

extension ServicesOf on BuildContext {
  Services get services => getInheritedWidgetOfExactType<ServicesScope>()!.services;
}
