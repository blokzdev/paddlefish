import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:shared_preferences/shared_preferences.dart';

enum PageLayout {
  scroll('Scroll'),
  single('One page'),
  spread('Two pages');

  const PageLayout(this.label);
  final String label;
}

enum PageTone {
  paper('Paper'),
  sepia('Sepia'),
  night('Night');

  const PageTone(this.label);
  final String label;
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

  PageLayout get layout => _enum('layout', PageLayout.values);
  set layout(PageLayout v) => _set('layout', v.name);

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

  /// Remembered style of a markup tool, as JSON.
  String? style(String tool) => _prefs.getString('style.$tool');
  void saveStyle(String tool, String json) => _prefs.setString('style.$tool', json);
}
