import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../audio_mode.dart' show isIOS, onPhone;

/// iOS delivers external key presses even when the touch keyboard stays closed.
bool get supportsKeyboardShortcuts => !onPhone || isIOS;

/// The iPad shortcut bar can stay visible below a field with a physical keyboard attached.
const keyboardBarLimit = 150.0;

/// Let the text field handle Shift+Return and input method confirmation. With the full
/// iOS keyboard up, Return still adds a line and Command+Return sends explicitly.
bool sendsMessage(BuildContext context, KeyEvent event, TextEditingValue value) {
  if (!supportsKeyboardShortcuts || event is! KeyDownEvent || event.synthesized) return false;
  if (event.logicalKey != LogicalKeyboardKey.enter && event.logicalKey != LogicalKeyboardKey.numpadEnter) return false;
  if (value.composing.isValid && !value.composing.isCollapsed) return false;
  final keys = HardwareKeyboard.instance;
  if (keys.isShiftPressed) return false;
  if (!isIOS || keys.isMetaPressed) return true;
  final view = View.of(context);
  return view.viewInsets.bottom / view.devicePixelRatio <= keyboardBarLimit;
}
