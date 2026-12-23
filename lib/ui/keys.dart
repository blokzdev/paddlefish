import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether people here usually have a keyboard, so that shortcuts are worth a mention.
bool get hasKeyboard => standInKeyboard ?? defaultTargetPlatform != TargetPlatform.android;

/// Set only by `tool/try`, where a computer plays a phone.
@visibleForTesting
bool? standInKeyboard;

/// Whether a click now is meant to add to what is picked.
bool get addsToPicks => HardwareKeyboard.instance.isShiftPressed || HardwareKeyboard.instance.isControlPressed;

/// A tip that also teaches the shortcut.
String withKeys(String tip, String keys) => hasKeyboard ? '$tip ($keys)' : tip;
