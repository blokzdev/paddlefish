import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/l10n.dart';

enum PageLayout {
  scroll,
  single,
  spread;

  String get label => switch (this) {
    scroll => l10n.continuous,
    single => l10n.singlePage,
    spread => l10n.twoPages,
  };
}

enum PageTone {
  paper,
  sepia,
  night;

  String get label => switch (this) {
    paper => l10n.white,
    sepia => l10n.sepia,
    night => l10n.dark,
  };
}

/// Choices that apply everywhere. Saved as soon as they change.
class Settings extends ChangeNotifier {
  Settings(this._prefs);
  final SharedPreferences _prefs;

  T _enum<T extends Enum>(String key, List<T> values) => values.asNameMap()[_prefs.getString(key)] ?? values.first;
  void _set(String key, Object value) {
    switch (value) {
      case final String v:
        _prefs.setString(key, v);
      case final double v:
        _prefs.setDouble(key, v);
      case final bool v:
        _prefs.setBool(key, v);
      case final int v:
        _prefs.setInt(key, v);
    }
    notifyListeners();
  }

  ThemeMode get theme => _enum('theme', ThemeMode.values);
  set theme(ThemeMode v) => _set('theme', v.name);

  /// One of the tags in [languages], or null for the device's own language.
  String? get language => _prefs.getString('language');
  set language(String? v) {
    if (v != null) return _set('language', v);
    _prefs.remove('language');
    notifyListeners();
  }

  PageLayout get layout => _enum('layout', PageLayout.values);
  set layout(PageLayout v) => _set('layout', v.name);

  /// Two pages side by side need room, or neither can be read. An unfolded phone has it, and a folded one doesn't.
  static bool hasRoomForTwo(double width) => width >= 560;

  /// How pages lie in a view this wide.
  PageLayout layoutIn(double width) =>
      layout == PageLayout.spread && !hasRoomForTwo(width) ? PageLayout.single : layout;

  PageTone get tone => _enum('tone', PageTone.values);
  set tone(PageTone v) => _set('tone', v.name);

  /// Name written on marks and comments. Empty by default, so nothing personal is added without asking.
  String get author => _prefs.getString('author') ?? '';
  set author(String v) => _set('author', v.trim());

  static const smallestReader = 14.0, largestReader = 34.0;

  // Early builds could save a whole number here, which `getDouble` refuses to read.
  double get readerSize => (_prefs.get('readerSize') as num?)?.toDouble() ?? 19;
  set readerSize(double v) => _set('readerSize', v.clamp(smallestReader, largestReader));

  bool get keepAwake => _prefs.getBool('keepAwake') ?? true;
  set keepAwake(bool v) => _set('keepAwake', v);

  /// Stamps the reader wrote, latest first.
  List<String> get stamps => _prefs.getStringList('stamps') ?? const [];
  void keepStamp(String words) =>
      _prefs.setStringList('stamps', [words, ...stamps.where((s) => s != words)].take(4).toList());

  /// True the first time it is asked about [hint], for things worth saying once.
  bool isNews(String hint) {
    if (_prefs.getBool('told.$hint') ?? false) return false;
    _prefs.setBool('told.$hint', true);
    return true;
  }

  /// Remembered style of a markup tool, as JSON.
  String? style(String tool) => _prefs.getString('style.$tool');
  void saveStyle(String tool, String json) => _prefs.setString('style.$tool', json);
}
