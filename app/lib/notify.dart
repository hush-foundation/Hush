import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show MethodChannel;

import 'account.dart';
import 'core.dart';

/// Local notifications and the "away when I leave" status.
/// Nothing leaves the device: Hush stays connected (see "Stay connected") and raises the
/// notification itself. There is no Google or Apple push service involved.
class Notify with WidgetsBindingObserver {
  Notify._();
  static final _me = Notify._();
  static const _ch = MethodChannel('app.hush/native');

  static bool _fg = true;
  static bool _autoAwayActive = false;
  static final Map<String, int> _seen = {};
  static bool _primed = false;

  // ---- settings (this device only)
  /// Is Hush on screen right now?
  static bool get foreground => _fg;
  static bool get on => Account.prefs.getBool('nOn') ?? true;
  /// An @mention still notifies you in a chat you muted.
  static bool get mentionBypass => Account.prefs.getBool('nMention') ?? true;
  static bool get hide => Account.prefs.getBool('nHide') ?? false;
  static bool get sound => Account.prefs.getBool('nSound') ?? true;
  static int get vibe => Account.prefs.getInt('nVibe') ?? 1;
  static bool get autoAway => Account.prefs.getBool('autoAway') ?? true;

  static const vibes = ['Off', 'Short', 'Long', 'Double'];

  /// Per-chat overrides: sound on/off, vibration pattern.
  static ({bool sound, int vibe}) forChat(String key) {
    final raw = Account.prefs.getString('nt:$key');
    if (raw == null) return (sound: sound, vibe: vibe);
    final p = raw.split(',');
    return (sound: p.isNotEmpty ? p[0] == '1' : sound, vibe: p.length > 1 ? (int.tryParse(p[1]) ?? vibe).clamp(0, 3) : vibe);
  }

  static bool hasOverride(String key) => Account.prefs.containsKey('nt:$key');

  static Future<void> setChat(String key, {required bool sound, required int vibe}) => Account.prefs.setString('nt:$key', '${sound ? 1 : 0},$vibe');
  static Future<void> clearChat(String key) => Account.prefs.remove('nt:$key');

  static bool _inited = false;

  static void init() {
    if (_inited) return;
    _inited = true;
    WidgetsBinding.instance.addObserver(_me);
    Hush.onChange = _onChange;
    askPermission();
  }

  /// Android 13+ asks once; other systems need nothing.
  static Future<void> askPermission() async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod<void>('askNotif');
    } catch (_) {}
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    _fg = s == AppLifecycleState.resumed;
    final h = Account.session;
    if (h == null || Account.isDecoy || h.standby) return;
    if (!_fg && autoAway && h.myPres.status == 0 && !_autoAwayActive) {
      _autoAwayActive = true;
      h.setPresence(1, h.myPres.kind, h.myPres.text, since: h.myPres.since);
    } else if (_fg && _autoAwayActive) {
      _autoAwayActive = false;
      if (h.myPres.status == 1) h.setPresence(0, h.myPres.kind, h.myPres.text, since: h.myPres.since);
    }
  }

  static void _onChange(Hush h) {
    if (!_primed) {
      // first look: remember where everything is, tell nobody about old messages
      for (final c in h.chats) {
        _seen[c.key] = c.inc;
      }
      _primed = true;
      return;
    }
    for (final c in h.chats) {
      final before = _seen[c.key];
      _seen[c.key] = c.inc;
      if (before == null || c.inc <= before || c.isHome) continue;
      final loud = c.ment && mentionBypass;
      if (!on || Account.isDecoy || (c.muted && !loud) || c.key.isEmpty) continue;
      final open = _fg && h.cur == c.i;
      if (_fg && !open) {
        // the app is open on another chat: the unread badge is enough
        continue;
      }
      if (open) continue;
      final n = c.inc - before;
      final body = hide ? (c.ment ? 'Someone mentioned you' : (n == 1 ? 'New message' : '$n new messages')) : (c.ment ? 'Mentioned you: ${c.last}' : (n == 1 ? c.last : '$n new messages · ${c.last}'));
      final title = hide ? 'Hush' : c.name;
      final o = forChat(c.key);
      show(c.key, title, body, sound: o.sound, vibe: o.vibe);
    }
  }

  /// Forget everything when somebody signs out (so the next account starts clean).
  static void reset() {
    _seen.clear();
    _primed = false;
    _autoAwayActive = false;
  }

  static String _plain(String s, int max) {
    final t = s.replaceAll(RegExp(r'[\u0000-\u001f\u007f]'), ' ').trim();
    return t.length > max ? '${t.substring(0, max)}…' : t;
  }

  static Future<void> show(String key, String title, String body, {bool sound = true, int vibe = 1}) async {
    final t = _plain(title, 60), b = _plain(body, 160);
    try {
      if (Platform.isAndroid) {
        await _ch.invokeMethod<void>('notify', {'id': key.hashCode & 0x7fffffff, 'title': t, 'body': b, 'sound': sound, 'vibe': vibe, 'tag': key});
      } else if (Platform.isLinux) {
        // a plain argument list (no shell); "--" keeps a title that starts with "-" from being read as an option
        await Process.run('notify-send', ['-a', 'Hush', '-i', 'dialog-information', '--', t, b]);
      } else if (Platform.isWindows) {
        await Process.run(
          'powershell',
          [
            '-NoProfile',
            '-NonInteractive',
            '-WindowStyle',
            'Hidden',
            '-Command',
            r"""
[void][Windows.UI.Notifications.ToastNotificationManager, Windows.UI.Notifications, ContentType = WindowsRuntime]
[void][Windows.Data.Xml.Dom.XmlDocument, Windows.Data.Xml.Dom.XmlDocument, ContentType = WindowsRuntime]
$x = New-Object Windows.Data.Xml.Dom.XmlDocument
$t = [System.Security.SecurityElement]::Escape($env:HUSH_T)
$b = [System.Security.SecurityElement]::Escape($env:HUSH_B)
$x.LoadXml("<toast><visual><binding template='ToastGeneric'><text>$t</text><text>$b</text></binding></visual></toast>")
$n = [Windows.UI.Notifications.ToastNotification]::new($x)
[Windows.UI.Notifications.ToastNotificationManager]::CreateToastNotifier('{1AC14E77-02E7-4E5D-B744-2EB1AE5198B7}\WindowsPowerShell\v1.0\powershell.exe').Show($n)
""",
          ],
          environment: {'HUSH_T': t, 'HUSH_B': b},
        );
      }
    } catch (_) {
      // no notification service here: nothing to do
    }
  }

  /// A test notification from the settings page.
  static Future<void> test() => show('test', 'Hush', 'Notifications work.', sound: sound, vibe: vibe);
}

/// "Mute for…" choices, shared by the chat menu and the chat list.
const muteChoices = [
  (15, '15 minutes'),
  (60, '1 hour'),
  (480, '8 hours'),
  (1440, '24 hours'),
  (10080, '1 week'),
  (-1, 'Until I turn it back on'),
];

String muteLabel(int until) {
  if (until <= 0) return '';
  final d = DateTime.fromMillisecondsSinceEpoch(until * 1000);
  if (d.year >= 2099) return 'Muted';
  final two = (int v) => v.toString().padLeft(2, '0');
  final today = DateTime.now();
  final same = d.year == today.year && d.month == today.month && d.day == today.day;
  return 'Muted until ${two(d.hour)}:${two(d.minute)}${same ? '' : ' ${d.day}/${d.month}'}';
}
