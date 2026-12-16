import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Asks the operating system not to show this window in screenshots and screen recordings.
///
/// * Android: FLAG_SECURE (also hides the app in the recent-apps list).
/// * Windows: the top-level window is excluded from capture. If that fails the guard says so and tries again.
/// * Linux (and anything else): no system can enforce it, so [supported] is false. The chat view then
///   hides itself whenever the window loses focus, which stops most screenshot tools but is NOT a guarantee.
///
/// Several screens can ask at once; the window stays protected until the last one lets go.
class ScreenGuard {
  static const _ch = MethodChannel('app.hush/native');
  static final _owners = <Object>{};
  static bool _on = false; // what the window is protected as right now (only set after it really worked)
  static bool _busy = false;

  /// True while a screen wants protection but the system refused it (the UI can warn).
  static bool failed = false;

  /// Whether this platform can really enforce it.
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
    if (_busy) return;
    _busy = true;
    try {
      // loop so that a change that arrives while we are working is not lost
      for (var i = 0; i < 4; i++) {
        final want = _owners.isNotEmpty;
        if (want == _on) {
          failed = false;
          break;
        }
        final ok = await _set(want);
        if (ok) {
          _on = want;
          failed = false;
        } else {
          failed = want; // not applied: the next call to want() tries again
          break;
        }
      }
    } finally {
      _busy = false;
    }
  }

  static Future<bool> _set(bool on) async {
    try {
      if (Platform.isAndroid) {
        return (await _ch.invokeMethod<bool>('secure', on)) ?? false;
      } else if (Platform.isWindows) {
        return _windows(on);
      }
    } catch (_) {}
    return false;
  }

  static bool _windows(bool on) {
    final user32 = DynamicLibrary.open('user32.dll');
    final kernel = DynamicLibrary.open('kernel32.dll');
    final getActive = user32.lookupFunction<IntPtr Function(), int Function()>('GetActiveWindow');
    final getFore = user32.lookupFunction<IntPtr Function(), int Function()>('GetForegroundWindow');
    final getRoot = user32.lookupFunction<IntPtr Function(IntPtr, Uint32), int Function(int, int)>('GetAncestor');
    final getPid = user32.lookupFunction<Uint32 Function(IntPtr, Pointer<Uint32>), int Function(int, Pointer<Uint32>)>('GetWindowThreadProcessId');
    final findWin = user32.lookupFunction<IntPtr Function(Pointer<Utf16>, Pointer<Utf16>), int Function(Pointer<Utf16>, Pointer<Utf16>)>('FindWindowW');
    final affinity = user32.lookupFunction<Int32 Function(IntPtr, Uint32), int Function(int, int)>('SetWindowDisplayAffinity');
    final myPid = kernel.lookupFunction<Uint32 Function(), int Function()>('GetCurrentProcessId')();

    // the top-level window of THIS process (the Flutter view itself is only a child window)
    var hwnd = getActive();
    if (hwnd == 0) {
      final f = getFore();
      if (f != 0) {
        final p = calloc<Uint32>();
        try {
          getPid(f, p);
          if (p.value == myPid) hwnd = f;
        } finally {
          calloc.free(p);
        }
      }
    }
    if (hwnd == 0) {
      final cls = 'FLUTTER_RUNNER_WIN32_WINDOW'.toNativeUtf16();
      try {
        hwnd = findWin(cls, nullptr);
      } finally {
        calloc.free(cls);
      }
    }
    if (hwnd == 0) return false;
    final root = getRoot(hwnd, 2); // GA_ROOT
    if (root != 0) hwnd = root;

    if (!on) return affinity(hwnd, 0) != 0; // WDA_NONE
    if (affinity(hwnd, 0x11) != 0) return true; // WDA_EXCLUDEFROMCAPTURE (Windows 10 2004 and newer)
    return affinity(hwnd, 1) != 0; // older Windows: WDA_MONITOR (captures show black)
  }
}

/// Where the system cannot block screenshots (Linux, or when the request failed) a protected chat hides itself
/// the moment the window loses focus and says plainly that it cannot be blocked here.
class ShotShield extends StatefulWidget {
  const ShotShield({super.key, required this.on, required this.child});
  final bool on;
  final Widget child;
  @override
  State<ShotShield> createState() => _ShotShieldState();
}

class _ShotShieldState extends State<ShotShield> with WidgetsBindingObserver {
  AppLifecycleState _s = AppLifecycleState.resumed;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (mounted) setState(() => _s = s);
  }

  @override
  Widget build(BuildContext context) {
    final weak = widget.on && (!ScreenGuard.supported || ScreenGuard.failed);
    if (!weak) return widget.child;
    final cs = Theme.of(context).colorScheme;
    final hide = _s != AppLifecycleState.resumed;
    return Stack(children: [
      Column(children: [
        Container(
          width: double.infinity,
          color: cs.errorContainer,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Text('Screenshots cannot be blocked on this device. The chat hides when you switch away.', style: TextStyle(color: cs.onErrorContainer, fontSize: 12)),
        ),
        Expanded(child: widget.child),
      ]),
      if (hide)
        Positioned.fill(
          child: ColoredBox(color: cs.surface, child: Center(child: Icon(Icons.visibility_off_outlined, size: 48, color: cs.onSurfaceVariant))),
        ),
    ]);
  }
}
