import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../l10n/l10n.dart';

/// Whether people here usually have a keyboard, so that shortcuts are worth a mention.
bool get hasKeyboard => standInKeyboard ?? defaultTargetPlatform != TargetPlatform.android;

/// Set only by `tool/try`, where a computer plays a phone.
@visibleForTesting
bool? standInKeyboard;

/// How people here point at something, for hints that say so.
String get way => hasKeyboard ? 'click' : 'tap';

/// Whether a click now is meant to add to what is picked.
bool get addsToPicks => HardwareKeyboard.instance.isShiftPressed || HardwareKeyboard.instance.isControlPressed;

/// A tip that also teaches the shortcut.
String withKeys(String tip, String keys) => hasKeyboard ? '$tip (${keyNames(keys)})' : tip;

/// [keys] by the names they have on keyboards here: `Ctrl Shift S` is `Strg Umschalt S` in Germany.
String keyNames(String keys) => keys.replaceAllMapped(
  RegExp('[A-Za-z]{2,}'),
  (m) => switch (m[0]) {
    'Ctrl' => l10n.keyCtrl,
    'Shift' => l10n.keyShift,
    'Space' => l10n.keySpace,
    'Enter' => l10n.keyEnter,
    'Delete' => l10n.keyDelete,
    'Home' => l10n.keyHome,
    'End' => l10n.keyEnd,
    'PgDn' => l10n.keyPageDown,
    'PgUp' => l10n.keyPageUp,
    'Arrows' => l10n.keyArrows,
    'Click' => l10n.keyClick,
    final other => other!,
  },
);
