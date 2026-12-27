import 'package:flutter/foundation.dart';

/// Whether the app is laid out for a desktop window (`DesktopShell`) instead
/// of a phone. The one place that decides it.
bool get usesDesktopLayout => defaultTargetPlatform == TargetPlatform.macOS;

/// What a message that names the device the app runs on takes as its
/// `device` (AGENTS.md, "Text the user sees").
String get thisDevice => usesDesktopLayout ? 'mac' : 'phone';
