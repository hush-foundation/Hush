import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show Brightness, Color;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show MethodChannel;
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core.dart';
import 'notify.dart';
import 'profile.dart';
import 'theme.dart';

/// Local account state. There is no server: the "account" is an encrypted
/// vault on this device, unlocked by email + password (+ key file / PIN / biometrics).
class Account {
  static late Directory dir, tmp;
  static final locked = ValueNotifier<bool>(false);
  static late SharedPreferences prefs;
  static Map<String, dynamic> meta = {};
  static Hush? session;
  static String? master; // vault passphrase, in memory only while signed in
  static String? activeHome;
  static final _ss = const FlutterSecureStorage();
  static final _la = LocalAuthentication();
  static final theme = ValueNotifier<HushTheme>(themes.first);

  static bool get desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;

  static Future<void> init() async {
    dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    tmp = await getTemporaryDirectory();
    wipeFx();
    prefs = await SharedPreferences.getInstance();
    final tid = prefs.getString('theme');
    theme.value = tid == 'custom' ? customTheme() : themeById(tid);
    try {
      meta = jsonDecode(await File(p.join(dir.path, 'account.json')).readAsString()) as Map<String, dynamic>;
    } catch (_) {}
    // PINs made before the device-bound format cannot be trusted: drop them, the password still works
    if (meta['pin'] == true && meta['pinv'] != 2) {
      meta['pin'] = false;
      for (final f in ['pin.json', 'duress.json']) {
        try {
          File(p.join(dir.path, f)).deleteSync();
        } catch (_) {}
      }
      await saveMeta();
    }
  }

  static String get home => dir.path;
  static bool get exists => File(p.join(home, 'vault.bin')).existsSync();
  static bool get hasPin => meta['pin'] == true && meta['pinv'] == 2 && File(p.join(home, 'pin.json')).existsSync();
  static bool get hasBio => meta['bio'] == true;
  static bool get lockEnabled => meta['lock'] == true && File(p.join(home, 'lock.json')).existsSync();
  static bool get isDecoy => activeHome != null && activeHome != home;
  /// Ask for the lock password each time you leave and come back. Off by default (the lock then only applies when Hush starts).
  static bool get lockOnLeave => prefs.getBool('lockOnLeave') ?? false;
  /// Build link cards (through Tor) for links you send.
  static bool get linkPreviews => prefs.getBool('linkPrev') ?? true;
  static int get lockAfter => prefs.getInt('lockAfter') ?? 0; // seconds away before the app locks (0 = as soon as you leave)
  static bool get updateCheck => prefs.getBool('updateCheck') ?? true; // look for a new version on each start
  static bool get bg => prefs.getBool('bg') ?? true; // stay connected in the background (Android)
  static bool get fxOn => prefs.getBool('fx') ?? true; // play contacts' video effects
  static Directory get fxDir => Directory(p.join(tmp.path, 'hush_fx'));
  static bool get needsKeyfile => meta['keyfile'] == true;

  static Future<void> saveMeta() => File(p.join(home, 'account.json')).writeAsString(jsonEncode(meta));

  static Future<void> setTheme(HushTheme t) async {
    theme.value = t;
    await prefs.setString('theme', t.id);
  }

  // ---- your own theme (colour, light/dark, glass, corner roundness, font)
  static HushTheme customTheme() {
    Map<String, dynamic> j = {};
    try {
      j = jsonDecode(prefs.getString('ct') ?? '{}') as Map<String, dynamic>;
    } catch (_) {}
    final g = GlassKind.values[((j['glass'] as num?)?.toInt() ?? 0).clamp(0, GlassKind.values.length - 1)];
    return HushTheme(
      'custom',
      'Your theme',
      Color((j['seed'] as num?)?.toInt() ?? 0xFFFFB02E),
      j['dark'] == false ? Brightness.light : Brightness.dark,
      amoled: j['amoled'] == true,
      glass: g,
      group: g == GlassKind.none ? 'Classic' : (g == GlassKind.frosted ? 'Frosted glass' : 'Liquid glass'),
      radius: ((j['radius'] as num?)?.toDouble() ?? 16).clamp(4.0, 32.0),
      font: j['font'] as String?,
    );
  }

  static Future<void> saveCustomTheme({required int seed, required bool dark, required bool amoled, required int glass, required double radius, String? font}) async {
    await prefs.setString('ct', jsonEncode({'seed': seed, 'dark': dark, 'amoled': amoled, 'glass': glass, 'radius': radius, 'font': font}));
    await setTheme(customTheme());
  }

  // ---- extra looks and comforts (this device only)
  static final look = ValueNotifier<int>(0);
  static double get textScale => (prefs.getDouble('textScale') ?? 1.0).clamp(.8, 1.4);
  static int get bubbleShape => prefs.getInt('bubble') ?? 0; // 0 round, 1 soft, 2 square
  static bool get showTimes => prefs.getBool('showTime') ?? true;
  static bool get enterSends => prefs.getBool('enterSends') ?? true; // desktop: Enter sends, Shift+Enter is a new line
  static bool get reduceMotion => prefs.getBool('reduceMotion') ?? false;
  static int get myBubble => prefs.getInt('myBubble') ?? 0; // your own bubble colour (0 = from the theme)
  static String get appIcon => prefs.getString('icon') ?? 'default';

  static Future<void> setLook(String key, Object v) async {
    if (v is bool) {
      await prefs.setBool(key, v);
    } else if (v is int) {
      await prefs.setInt(key, v);
    } else if (v is double) {
      await prefs.setDouble(key, v);
    } else if (v is String) {
      await prefs.setString(key, v);
    }
    look.value++;
  }

  static const _native = MethodChannel('app.hush/native');

  /// Android only: change the launcher icon. Returns an error text or null.
  static Future<String?> setAppIcon(String key) async {
    if (!Platform.isAndroid) return 'App icons can only be changed on Android.';
    try {
      await _native.invokeMethod<void>('setIcon', key);
      await setLook('icon', key);
      return null;
    } catch (e) {
      return 'Could not change the icon on this phone.';
    }
  }

  // ---- network settings (applied at next sign-in)
  static int get torMode => prefs.getInt('tor') ?? (Platform.isIOS ? 0 : 1); // 0 off, 1 built-in (bundled Arti), 2 external SOCKS
  static bool get host => prefs.getBool('host') ?? true; // publish an onion address so friends can reach you
  static int get socks => prefs.getInt('socks') ?? 9050;
  static int get port => prefs.getInt('port') ?? 7440;
  static bool get lan => prefs.getBool('lan') ?? false;
  static String get addr => prefs.getString('addr') ?? '';

  /// Open the vault and start the engine. Returns an error message or null.
  static Future<String?> start(String path, String pass) async {
    final tor = torMode == 0 ? 0 : (torMode == 1 ? (host ? 2 : 1) : socks);
    final r = await Native.open(home: path, pass: pass, port: port, tor: tor, lan: lan, addr: addr);
    if (r['ok'] != true) return (r['error'] ?? 'could not open vault').toString();
    session?.dispose();
    session = Hush(path, r['id'] as String);
    master = pass;
    activeHome = path;
    startBackupLoop();
    locked.value = false;
    if (bg) keepAlive(true);
    await rememberLogin();
    return null;
  }

  // ---- stay signed in: the vault passphrase is kept in the system's secure storage (Android Keystore, Windows
  // credential store, Linux keyring) so the app opens straight into your chats. Signing out removes it.
  static bool get stay => prefs.getBool('stay') ?? true;

  static Future<void> setStay(bool v) async {
    await prefs.setBool('stay', v);
    if (v) {
      await rememberLogin();
    } else {
      await forgetLogin();
    }
  }

  /// Save the current sign-in. Never for the decoy vault. Failures (no keyring on this system) are ignored: you simply sign in each time.
  static Future<void> rememberLogin() async {
    if (!stay || isDecoy || master == null) return;
    try {
      await _ss.write(key: 'hush.stay', value: master);
    } catch (_) {}
  }

  static Future<String?> savedLogin() async {
    if (!stay) return null;
    try {
      return await _ss.read(key: 'hush.stay');
    } catch (_) {
      return null;
    }
  }

  static Future<void> forgetLogin() async {
    try {
      await _ss.delete(key: 'hush.stay');
    } catch (_) {}
  }

  // ---- backup: everything in the file is already encrypted with your vault key

  /// Lets the person choose where to save a backup file. Returns an error text, or null when saved.
  static Future<String?> saveBackup() async {
    if (isDecoy) return 'Backups are not available here.';
    final tmpFile = File(p.join(tmp.path, 'Hush-backup.hbk'));
    try {
      final r = await Native.backup(activeHome ?? home, tmpFile.path);
      if (r['ok'] != true) return (r['error'] ?? 'backup failed').toString();
      final bytes = await tmpFile.readAsBytes();
      final uri = await Account.away(() => FilePicker.saveFile(dialogTitle: 'Save your Hush backup', fileName: 'Hush-backup.hbk', bytes: bytes));
      if (uri == null) return 'Backup was not saved.';
      try {
        final f = File(uri.toFilePath());
        if (!f.existsSync() || f.lengthSync() != bytes.length) await f.writeAsBytes(bytes);
      } catch (_) {}
      await prefs.setInt('lastBackup', DateTime.now().millisecondsSinceEpoch);
      return null;
    } catch (e) {
      return 'Backup failed: $e';
    } finally {
      try {
        tmpFile.deleteSync();
      } catch (_) {}
    }
  }

  // ---- automatic backup copy: refreshed every 30 seconds, but only when something changed
  static Timer? _bk;
  static String _bkSig = '';
  static bool _bkBusy = false;
  static bool get autoBackupOn => prefs.getBool('autoBackup') ?? true;

  /// Where the automatic copy is kept, in words.
  static String get autoBackupWhere => desktop ? 'Documents/Hush/Hush-backup.hbk' : 'Downloads/Hush/Hush-backup.hbk';
  static int get lastBackup => prefs.getInt('lastBackup') ?? 0;

  /// Cheap fingerprint of your data on disk, so unchanged data is not packed again.
  static String _sig() {
    try {
      final h = activeHome ?? home;
      final sb = StringBuffer();
      for (final n in ['vault.bin', 'history.bin']) {
        final f = File(p.join(h, n));
        if (f.existsSync()) sb.write('$n${f.lengthSync()}${f.lastModifiedSync().millisecondsSinceEpoch};');
      }
      final md = Directory(p.join(h, 'media'));
      if (md.existsSync()) sb.write('m${md.listSync().length}');
      return sb.toString();
    } catch (_) {
      return '';
    }
  }

  static void startBackupLoop() {
    _bk?.cancel();
    _bkSig = '';
    if (isDecoy) return;
    _bk = Timer.periodic(const Duration(seconds: 30), (_) => autoBackup());
    autoBackup();
  }

  static void stopBackupLoop() {
    _bk?.cancel();
    _bk = null;
  }

  /// Write the backup copy now (desktop: Documents/Hush, Android: Downloads/Hush). Returns an error text or null.
  static Future<String?> autoBackup({bool force = false}) async {
    if (isDecoy || !autoBackupOn || _bkBusy || !(desktop || Platform.isAndroid)) return null;
    _bkBusy = true;
    try {
      final sig = _sig();
      if (!force && sig == _bkSig) return null;
      if (desktop) {
        final docs = await getApplicationDocumentsDirectory();
        final d = Directory(p.join(docs.path, 'Hush'));
        await d.create(recursive: true);
        final r = await Native.backup(activeHome ?? home, p.join(d.path, 'Hush-backup.hbk'));
        if (r['ok'] != true) return (r['error'] ?? 'backup failed').toString();
      } else {
        final f = File(p.join(tmp.path, 'Hush-autobackup.hbk'));
        try {
          final r = await Native.backup(activeHome ?? home, f.path);
          if (r['ok'] != true) return (r['error'] ?? 'backup failed').toString();
          await _native.invokeMethod<String>('saveBackup', f.path);
        } finally {
          try {
            f.deleteSync();
          } catch (_) {}
        }
      }
      _bkSig = sig;
      await prefs.setInt('lastBackup', DateTime.now().millisecondsSinceEpoch);
      return null;
    } catch (e) {
      return 'Backup failed: $e';
    } finally {
      _bkBusy = false;
    }
  }

  /// Put a backup file back on this (empty) device. Sign in with the same email and password afterwards.
  static Future<String?> restoreBackup(String file) async {
    final r = await Native.restore(file, home);
    if (r['ok'] != true) return (r['error'] ?? 'restore failed').toString();
    try {
      meta = jsonDecode(await File(p.join(home, 'account.json')).readAsString()) as Map<String, dynamic>;
    } catch (_) {
      meta = {};
    }
    meta['pin'] = false; // the PIN and fingerprint belong to the old device; set them up again
    meta['bio'] = false;
    meta['lock'] = false;
    await saveMeta();
    return null;
  }

  static void signOut() {
    forgetLogin();
    Notify.reset();
    stopBackupLoop();
    autoBackup(force: true);
    keepAlive(false);
    locked.value = false;
    wipeFx();
    session?.shutdown();
    session = null;
    master = null;
    activeHome = null;
  }

  /// Decrypted video effects live here only while signed in.
  static void wipeFx() {
    try {
      fxDir.deleteSync(recursive: true);
    } catch (_) {}
    MediaCache.clear();
  }

  // Picking a file or using the fingerprint sensor sends Hush to the background for a moment.
  // That must not lock the app, so those calls are wrapped in [away].
  static int _ext = 0;
  static DateTime _extUntil = DateTime.fromMillisecondsSinceEpoch(0);
  static bool get isAway => _ext > 0 || DateTime.now().isBefore(_extUntil);

  static Future<T> away<T>(Future<T> Function() f) async {
    _ext++;
    try {
      return await f();
    } finally {
      _ext--;
      _extUntil = DateTime.now().add(const Duration(seconds: 2));
    }
  }

  static void lockNow() {
    if (session != null && lockEnabled) locked.value = true;
  }

  static void maybeLock(Duration away) {
    if (session != null && lockEnabled && lockOnLeave && away.inSeconds >= lockAfter) locked.value = true;
  }

  // ---- stay connected when you leave the app (Android foreground service)
  static Future<void> keepAlive(bool on) async {
    if (!Platform.isAndroid) return;
    try {
      if (!on) {
        await FlutterForegroundTask.stopService();
        return;
      }
      FlutterForegroundTask.init(
        androidNotificationOptions: AndroidNotificationOptions(
          channelId: 'hush_conn',
          channelName: 'Hush connection',
          channelDescription: 'Keeps Hush connected while you use other apps.',
          channelImportance: NotificationChannelImportance.LOW,
          priority: NotificationPriority.LOW,
        ),
        iosNotificationOptions: const IOSNotificationOptions(showNotification: false, playSound: false),
        foregroundTaskOptions: ForegroundTaskOptions(eventAction: ForegroundTaskEventAction.nothing(), allowWakeLock: true, allowWifiLock: true),
      );
      if (await FlutterForegroundTask.checkNotificationPermission() != NotificationPermission.granted) {
        await FlutterForegroundTask.requestNotificationPermission();
      }
      if (await FlutterForegroundTask.isRunningService) return;
      await FlutterForegroundTask.startService(serviceId: 411, notificationTitle: 'Hush is connected', notificationText: 'Tap to open');
    } catch (_) {}
  }

  static Future<void> batteryExemption() async {
    try {
      await FlutterForegroundTask.requestIgnoreBatteryOptimization();
    } catch (_) {}
  }

  // ---- PIN / duress code: mixed with a random secret kept in the device's secure storage,
  // so a copied vault folder alone cannot be brute-forced offline.
  static Future<String?> _bind(String code) async {
    try {
      var s = await _ss.read(key: 'hush.dev');
      if (s == null) {
        final r = Random.secure();
        s = List.generate(32, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
        await _ss.write(key: 'hush.dev', value: s);
      }
      return '$code\u0000$s';
    } catch (_) {
      return null;
    }
  }

  static const _noStore = 'Secure storage is unavailable on this device, so a PIN cannot be used safely.';

  /// Returns an error message or null.
  static Future<String?> setPin(String pin) async {
    if (master == null || isDecoy) return 'Not available here.';
    final m = await _bind(pin);
    if (m == null) return _noStore;
    final r = await Native.pinSet(activeHome ?? home, m, master!);
    if (r['ok'] != true) return r['error'].toString();
    meta['pin'] = true;
    meta['pinv'] = 2;
    await saveMeta();
    return null;
  }

  static Future<String?> setDuress(String code) async {
    if (isDecoy) return 'Not available here.';
    final m = await _bind(code);
    if (m == null) return _noStore;
    final r = await Native.duressSet(activeHome ?? home, m);
    return r['ok'] == true ? null : r['error'].toString();
  }

  static Future<Map<String, dynamic>> pinUnlock(String code) async {
    final m = await _bind(code);
    if (m == null) return {'ok': false, 'error': _noStore};
    return Native.pinUnlock(home, m);
  }

  // ---- app lock password
  static Future<String?> setLock(String pw) async {
    if (isDecoy) return 'Not available here.';
    final r = await Native.lockSet(home, pw);
    if (r['ok'] != true) return r['error'].toString();
    meta['lock'] = true;
    await saveMeta();
    return null;
  }

  static Future<void> clearLock() async {
    try {
      File(p.join(home, 'lock.json')).deleteSync();
    } catch (_) {}
    meta['lock'] = false;
    await saveMeta();
  }

  /// Biometric prompt only (nothing is read back).
  static Future<bool> bioAuth() async {
    try {
      return await Account.away(() => _la.authenticate(localizedReason: 'Unlock Hush'));
    } catch (_) {
      return false;
    }
  }

  // ---- biometrics / device passkey
  static Future<bool> bioAvailable() async {
    try {
      return await _la.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  static Future<bool> enableBio() async {
    if (master == null || isDecoy || !await bioAvailable()) return false;
    try {
      if (!await Account.away(() => _la.authenticate(localizedReason: 'Enable biometric unlock for Hush'))) return false;
      await _ss.write(key: 'hush.master', value: master);
      meta['bio'] = true;
      await saveMeta();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<void> disableBio() async {
    try {
      await _ss.delete(key: 'hush.master');
    } catch (_) {}
    meta['bio'] = false;
    await saveMeta();
  }

  static Future<String?> bioUnlock() async {
    try {
      if (!await Account.away(() => _la.authenticate(localizedReason: 'Unlock Hush'))) return null;
      return await _ss.read(key: 'hush.master');
    } catch (_) {
      return null;
    }
  }
}
