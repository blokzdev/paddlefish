import 'package:flutter/foundation.dart';

/// Whether people here usually have a keyboard, so that shortcuts are worth a mention.
bool get hasKeyboard => defaultTargetPlatform != TargetPlatform.android;

/// A tip that also teaches the shortcut.
String withKeys(String tip, String keys) => hasKeyboard ? '$tip ($keys)' : tip;
