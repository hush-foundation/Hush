import 'dart:ffi';
import 'dart:io';

import 'package:flutter/services.dart';

/// Asks the operating system not to show this window in screenshots and screen recordings.
/// Android uses FLAG_SECURE (through a small native helper), Windows excludes the window from capture.
/// Linux has no way to do this, so the switch is only advisory there.
/// Several screens can ask at once; the window stays protected until the last one lets go.
class ScreenGuard {
  static const _ch = MethodChannel('app.hush/native');
  static final _owners = <Object>{};
  static bool _on = false;

  /// Whether this platform can actually enforce it.
  static bool get supported => Platform.isAndroid || Platform.isWindows;

  static void want(Object owner, bool on) {
    if (on) {
      _owners.add(owner);
    } else {
      _owners.remove(owner);
    }
    _apply();
  }

  static void release(Object owner) => want(owner, false);

  static Future<void> _apply() async {
    final on = _owners.isNotEmpty;
    if (on == _on) return;
    _on = on;
    try {
      if (Platform.isAndroid) {
        await _ch.invokeMethod<void>('secure', on);
      } else if (Platform.isWindows) {
        _windows(on);
      }
    } catch (_) {}
  }

  static void _windows(bool on) {
    final user32 = DynamicLibrary.open('user32.dll');
    final active = user32.lookupFunction<IntPtr Function(), int Function()>('GetActiveWindow');
    final affinity = user32.lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>('SetWindowDisplayAffinity');
    final hwnd = active();
    if (hwnd == 0) return;
    if (!on) {
      affinity(hwnd, 0); // WDA_NONE
    } else if (affinity(hwnd, 0x11) == 0) {
      affinity(hwnd, 1); // older Windows: WDA_MONITOR (shows black)
    }
  }
}
