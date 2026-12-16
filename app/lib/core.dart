import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart' show Color;

import 'community.dart';
import 'reply.dart';

DynamicLibrary _lib() {
  if (Platform.isAndroid || Platform.isLinux) return DynamicLibrary.open('libhush_core.so');
  if (Platform.isWindows) return DynamicLibrary.open('hush_core.dll');
  return DynamicLibrary.process(); // iOS / macOS: statically linked
}

typedef _P = Pointer<Utf8>;

class _N {
  static final l = _lib();
  static final free = l.lookupFunction<Void Function(_P), void Function(_P)>('hush_free');
  static final derive = l.lookupFunction<_P Function(_P, _P, _P), _P Function(_P, _P, _P)>('hush_derive');
  static final open = l.lookupFunction<_P Function(_P, _P, Uint16, Int32, Int32, _P), _P Function(_P, _P, int, int, int, _P)>('hush_open');
  static final close = l.lookupFunction<Void Function(), void Function()>('hush_close');
  static final version = l.lookupFunction<Uint64 Function(), int Function()>('hush_version');
  static final snapshot = l.lookupFunction<_P Function(), _P Function()>('hush_snapshot');
  static final submit = l.lookupFunction<Void Function(_P), void Function(_P)>('hush_submit');
  static final select = l.lookupFunction<Void Function(Uint32), void Function(int)>('hush_select');
  static final pinSet = l.lookupFunction<_P Function(_P, _P, _P), _P Function(_P, _P, _P)>('hush_pin_set');
  static final duressSet = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_duress_set');
  static final pinUnlock = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_pin_unlock');
  static final media = l.lookupFunction<_P Function(_P), _P Function(_P)>('hush_media');
  static final lockSet = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_lock_set');
  static final lockCheck = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_lock_check');
  static final backup = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_backup');
  static final restore = l.lookupFunction<_P Function(_P, _P), _P Function(_P, _P)>('hush_restore');
}

/// Call a C function that takes strings, return its decoded JSON, free memory.
Map<String, dynamic> _json(_P Function(List<_P>) f, List<String> args) {
  final a = args.map((s) => s.toNativeUtf8()).toList();
  try {
    final r = f(a);
    final s = r.toDartString();
    _N.free(r);
    return jsonDecode(s) as Map<String, dynamic>;
  } finally {
    for (final p in a) {
      malloc.free(p);
    }
  }
}

Map<String, dynamic> _derive(List<String> a) => _json((p) => _N.derive(p[0], p[1], p[2]), a);

Map<String, dynamic> _open(List<Object> a) {
  final home = (a[0] as String).toNativeUtf8();
  final pass = (a[1] as String).toNativeUtf8();
  final addr = (a[5] as String).toNativeUtf8();
  try {
    final r = _N.open(home, pass, a[2] as int, a[3] as int, a[4] as int, addr);
    final s = r.toDartString();
    _N.free(r);
    return jsonDecode(s) as Map<String, dynamic>;
  } finally {
    malloc.free(home);
    malloc.free(pass);
    malloc.free(addr);
  }
}

Uint8List? _media(String hash) {
  final a = hash.toNativeUtf8();
  try {
    final r = _N.media(a);
    final s = r.toDartString();
    _N.free(r);
    final m = jsonDecode(s) as Map<String, dynamic>;
    return m['ok'] == true ? base64Decode(m['b64'] as String) : null;
  } finally {
    malloc.free(a);
  }
}

class Native {
  /// Decrypted profile picture / banner / effect by hash (off the UI isolate).
  static Future<Uint8List?> media(String hash) => Isolate.run(() => _media(hash));
  static Future<Map<String, dynamic>> lockSet(String home, String pw) =>
      Isolate.run(() => _json((p) => _N.lockSet(p[0], p[1]), [home, pw]));
  static Future<Map<String, dynamic>> backup(String home, String out) =>
      Isolate.run(() => _json((p) => _N.backup(p[0], p[1]), [home, out]));
  static Future<Map<String, dynamic>> restore(String file, String home) =>
      Isolate.run(() => _json((p) => _N.restore(p[0], p[1]), [file, home]));
  static Future<Map<String, dynamic>> lockCheck(String home, String pw) =>
      Isolate.run(() => _json((p) => _N.lockCheck(p[0], p[1]), [home, pw]));
  /// Heavy (Argon2id) calls run off the UI isolate.
  static Future<Map<String, dynamic>> derive(String email, String pw, String keyfile) =>
      Isolate.run(() => _derive([email, pw, keyfile]));

  static Future<Map<String, dynamic>> open({
    required String home,
    required String pass,
    int port = 7440,
    int tor = 0,
    bool lan = false,
    String addr = '',
  }) =>
      Isolate.run(() => _open([home, pass, port, tor, lan ? 1 : 0, addr]));

  static Future<Map<String, dynamic>> pinSet(String home, String pin, String pass) =>
      Isolate.run(() => _json((p) => _N.pinSet(p[0], p[1], p[2]), [home, pin, pass]));
  static Future<Map<String, dynamic>> duressSet(String home, String code) =>
      Isolate.run(() => _json((p) => _N.duressSet(p[0], p[1]), [home, code]));
  static Future<Map<String, dynamic>> pinUnlock(String home, String code) =>
      Isolate.run(() => _json((p) => _N.pinUnlock(p[0], p[1]), [home, code]));

  static void close() => _N.close();
}

// ------------------------------------------------------------------ models

/// A person's profile card as the engine reports it (media are hashes).
class Prof {
  const Prof({this.name = '', this.bio = '', this.color = 0, this.font = 0, this.fx = 0, this.av, this.bn, this.ef, this.wp, this.deco = 0, this.c2 = 0, this.ptheme = 0, this.card = 0});
  final String name, bio;
  final int color, font, fx, deco, c2, ptheme, card;
  final String? av, bn, ef, wp;
  Color? get accent => color == 0 ? null : Color(color);
  factory Prof.fromJson(dynamic j) {
    if (j is! Map) return const Prof();
    return Prof(
      name: j['name'] as String? ?? '',
      bio: j['bio'] as String? ?? '',
      color: (j['color'] as num?)?.toInt() ?? 0,
      font: (j['font'] as num?)?.toInt() ?? 0,
      fx: (j['fx'] as num?)?.toInt() ?? 0,
      av: j['av'] as String?,
      bn: j['bn'] as String?,
      ef: j['ef'] as String?,
      wp: j['wp'] as String?,
      deco: (j['deco'] as num?)?.toInt() ?? 0,
      c2: (j['c2'] as num?)?.toInt() ?? 0,
      ptheme: (j['ptheme'] as num?)?.toInt() ?? 0,
      card: (j['card'] as num?)?.toInt() ?? 0,
    );
  }
}

class Chat {
  Chat(this.i, this.title, this.kind, this.unread, this.online, this.last, this.pk, this.ttl, [this.gcolor = 0, this.gicon = 0, this.mute = 0, this.inc = 0, this.pres, this.gpic, this.key = '', this.ment = false]);

  /// The newest message mentions you.
  final bool ment;
  final int gcolor, gicon;

  /// Unix seconds until notifications are muted (0 = not muted).
  final int mute;

  /// Counts messages from others; a rise means something new arrived.
  final int inc;
  final Presence? pres;

  /// Hash of the group picture, if there is one.
  final String? gpic;
  final String key;
  bool get muted => mute > DateTime.now().millisecondsSinceEpoch ~/ 1000;
  final int i;
  final String title, kind, last, pk;
  final int unread, ttl;
  final bool online;
  bool get isHome => kind == 'home';
  String get name => title.replaceFirst(RegExp(r'^[@◆#]\s*'), '').split(' · ').first;
}

/// A picture, clip or sound that came with a message (already saved on this device).
class FileRef {
  const FileRef(this.path, this.name, this.kind, this.size);
  final String path, name, kind;
  final int size;
  bool get viewable => kind == 'image' || kind == 'video' || kind == 'audio';
  static FileRef? from(dynamic j) => j is Map ? FileRef(j['path'] as String? ?? '', j['name'] as String? ?? '', j['kind'] as String? ?? 'file', (j['size'] as num?)?.toInt() ?? 0) : null;
}

/// What a friend is doing right now.
class Presence {
  const Presence(this.status, this.kind, this.text, this.since);
  final int status, kind, since;
  final String text;
  static const none = Presence(0, 0, '', 0);
  static Presence? from(dynamic j) => j is Map ? Presence((j['status'] as num?)?.toInt() ?? 0, (j['kind'] as num?)?.toInt() ?? 0, j['text'] as String? ?? '', (j['since'] as num?)?.toInt() ?? 0) : null;
}

/// One of the devices that holds this account.
class Dev {
  const Dev(this.id, this.name, this.me, this.main, this.online);
  final String id, name;
  final bool me, main, online;
}

class Line {
  Line(this.ts, this.who, this.col, this.text, this.sys, [this.file, this.rep = 0, this.id = 0, this.by = '', this.pin = false, this.del = false]);

  /// Message id (0 = none), the writer's key (hex), pinned, deleted for everyone.
  final int id;
  final String by;
  final bool pin, del;

  /// How many extra times this same notice came in a row.
  final int rep;
  final int ts, col;
  final String who, text;
  final bool sys;
  final FileRef? file;
}

class Pin {
  const Pin(this.id, this.who, this.text);
  final int id;
  final String who, text;
}

/// One person in a group chat.
class GMember {
  GMember(this.pk, this.name, this.role, this.muted, this.online, this.friend);
  final String pk, name, role;
  final int muted; // unix seconds until, 0 = not timed out
  final bool online, friend;
  bool get isOwner => role == 'owner';
  bool get isAdmin => role == 'admin' || role == 'owner';
  bool get timedOut => muted > DateTime.now().millisecondsSinceEpoch ~/ 1000;
}

class Person {
  Person(this.pk, this.name);
  final String pk, name;
}

class Sched {
  Sched(this.id, this.text, this.at);
  final String id, text;
  final int at;
}

/// The group chat that is open right now.
class GroupInfo {
  GroupInfo(this.gid, this.name, this.about, this.color, this.icon, this.shots, this.owner, this.role, this.legacy, this.members, this.banned, [this.pic]);
  final String? pic;
  final String gid, name, about, owner, role;
  final int color, icon;
  final bool shots, legacy;
  final List<GMember> members;
  final List<Person> banned;
  bool get amOwner => role == 'owner';
  bool get amAdmin => role == 'owner' || role == 'admin';
  static GroupInfo? from(dynamic j) {
    if (j is! Map) return null;
    return GroupInfo(
      j['gid'] as String? ?? '',
      j['name'] as String? ?? '',
      j['about'] as String? ?? '',
      (j['color'] as num?)?.toInt() ?? 0,
      (j['icon'] as num?)?.toInt() ?? 0,
      j['shots'] as bool? ?? false,
      j['owner'] as String? ?? '',
      j['role'] as String? ?? 'member',
      j['legacy'] as bool? ?? false,
      [for (final m in (j['members'] as List? ?? [])) GMember(m['pk'], m['name'], m['role'], (m['muted'] as num?)?.toInt() ?? 0, m['online'] as bool? ?? false, m['friend'] as bool? ?? false)],
      [for (final b in (j['banned'] as List? ?? [])) Person(b['pk'], b['name'])],
      j['pic'] as String?,
    );
  }
}

class Contact {
  Contact(this.name, this.fp, this.pk, this.prof, [this.state = 0, this.pres]);
  final Presence? pres;
  final String name, fp, pk;
  final Prof prof;

  /// 0 friend, 1 saved (previewing), 2 friend request sent.
  final int state;
  bool get friend => state == 0;
}

/// A friend request somebody sent us.
class Req {
  Req(this.n, this.pk, this.fp, this.prof);
  final int n;
  final String pk, fp;
  final Prof prof;
}

/// Cleans up whatever a person pastes as an invite. Returns `id` or `id@host:port`, or null.
String? parseInvite(String raw) {
  var s = raw.trim().replaceAll(RegExp(r'\s+'), '');
  s = s.replaceFirst(RegExp(r'^(hush:(//)?)', caseSensitive: false), '');
  if (s.endsWith('@')) s = s.substring(0, s.length - 1);
  if (!RegExp(r'^[0-9a-fA-F]{64}(@[^@\s]+:\d{1,5})?$').hasMatch(s)) return null;
  final at = s.indexOf('@');
  return at < 0 ? s.toLowerCase() : s.substring(0, 64).toLowerCase() + s.substring(at);
}

/// Live view of the Rust engine. Polls a cheap counter; decodes only on change.
class Hush extends ChangeNotifier {
  Hush(this.home, this.id) {
    _timer = Timer.periodic(const Duration(milliseconds: 120), (_) => _tick());
    _tick();
    final tz = DateTime.now().timeZoneOffset.inMinutes;
    submit('/tz $tz');
  }

  final String home, id;
  Timer? _timer;
  int _ver = -1;
  int cur = 0;
  String header = '', fp = '', invite = '', addr = '', status = '';

  /// Port of the built-in Tor, 0 until it is running.
  int socks = 0;
  bool tor = false;

  /// off | starting | ready | failed: <why>
  String torState = 'off';
  /// Why the last picture/video upload was refused ('' = fine).
  String mediaErr = '';
  bool get torFailed => torState.startsWith('failed');
  String get torWhy => torFailed ? torState.substring(6).trim() : '';

  /// Try the built-in Tor again after it failed to start.
  void retryTor() => submit('/torretry');
  int tz = 0;
  List<Chat> chats = [];
  List<Line> lines = [];

  /// Pinned messages of the open chat (newest first).
  List<Pin> pins = [];
  List<Contact> contacts = [];
  List<Req> requests = [];
  GroupInfo? group;
  List<Sched> sched = [];
  List<Person> blocked = [], ignored = [];
  bool autoMedia = true;

  /// What I show my friends.
  Presence myPres = Presence.none;

  /// Your own key (hex); the first 8 characters identify you in @mentions.
  String myPkHex = '';

  /// True on a linked device that is not the main one: it mirrors, but does not chat.
  bool standby = false;

  /// The engine replaced the account (device linked or removed); the app must sign in again.
  bool restart = false;
  String devId = '';
  List<Dev> devs = [];
  String pairCode = '', pairState = '';
  int pairExp = 0;

  /// Called after every change from the engine (notifications hook in here).
  static void Function(Hush h)? onChange;

  /// Community servers (Discord-style spaces run by someone with a server).
  late final ComHub com = ComHub(this);

  /// My own public key (the part of the invite before the @).
  String get myId => invite.length >= 64 ? invite.substring(0, 64) : '';
  Prof me = const Prof();

  void _tick() {
    final v = _N.version();
    if (v == _ver) return;
    _ver = v;
    final p = _N.snapshot();
    final s = p.toDartString();
    _N.free(p);
    final m = jsonDecode(s) as Map<String, dynamic>;
    if (m.isEmpty) return;
    cur = m['cur'] as int;
    header = m['header'] as String;
    fp = m['fp'] as String;
    invite = m['invite'] as String;
    addr = m['addr'] as String;
    status = m['status'] as String;
    socks = (m['socks'] as num?)?.toInt() ?? 0;
    tor = m['tor'] as bool;
    torState = (m['torState'] as String?) ?? 'off';
    mediaErr = (m['merr'] as String?) ?? '';
    tz = m['tz'] as int;
    chats = [
      for (final c in m['convos'] as List)
        Chat(c['i'], c['title'], c['kind'], c['unread'], c['online'], plainPreview(c['last'] as String? ?? ''), c['pk'] ?? '', c['ttl'] ?? 0, (c['gcolor'] as num?)?.toInt() ?? 0, (c['gicon'] as num?)?.toInt() ?? 0,
            (c['mute'] as num?)?.toInt() ?? 0, (c['inc'] as num?)?.toInt() ?? 0, Presence.from(c['pres']), c['gpic'] as String?, c['key'] as String? ?? '', mentionsMe(c['last'] as String? ?? '', m['myPk'] as String? ?? ''))
    ];
    lines = [
      for (final l in m['lines'] as List) Line(l['ts'], l['who'], l['col'], l['text'], l['sys'], FileRef.from(l['file']), (l['rep'] as num?)?.toInt() ?? 0, (l['id'] as num?)?.toInt() ?? 0, (l['by'] as String?) ?? '', l['pin'] == true, l['del'] == true)
    ];
    pins = [for (final p in (m['pins'] as List? ?? [])) Pin((p['id'] as num).toInt(), (p['who'] as String?) ?? '', (p['text'] as String?) ?? '')];
    group = GroupInfo.from(m['group']);
    sched = [for (final s in (m['sched'] as List? ?? [])) Sched(s['id'] as String, s['text'] as String, (s['at'] as num).toInt())];
    blocked = [for (final b in (m['blocked'] as List? ?? [])) Person(b['pk'], b['name'])];
    ignored = [for (final b in (m['ignored'] as List? ?? [])) Person(b['pk'], b['name'])];
    autoMedia = m['autoMedia'] as bool? ?? true;
    contacts = [for (final c in m['contacts'] as List) Contact(c['name'], c['fp'], c['pk'] ?? '', Prof.fromJson(c['profile']), c['state'] ?? 0, Presence.from(c['pres']))];
    myPres = Presence.from(m['myPres']) ?? Presence.none;
    myPkHex = (m['myPk'] as String?) ?? '';
    com.ingest(m['coms'] as List?, m['comEv'] as List?);
    standby = m['standby'] as bool? ?? false;
    restart = m['restart'] as bool? ?? false;
    devId = m['devId'] as String? ?? '';
    devs = [for (final d in (m['devs'] as List? ?? [])) Dev(d['id'], d['name'], d['me'] as bool? ?? false, d['main'] as bool? ?? false, d['online'] as bool? ?? false)];
    final pr = m['pair'] as Map? ?? const {};
    pairCode = pr['code'] as String? ?? '';
    pairExp = (pr['exp'] as num?)?.toInt() ?? 0;
    pairState = pr['state'] as String? ?? '';
    requests = [for (final r in (m['requests'] as List? ?? [])) Req(r['n'], r['pk'], r['fp'], Prof.fromJson(r['profile']))];
    me = Prof.fromJson(m['me']);
    onChange?.call(this);
    notifyListeners();
  }

  void submit(String line) {
    final p = line.toNativeUtf8();
    _N.submit(p);
    malloc.free(p);
    _tick();
  }

  Contact? contactByName(String n) {
    for (final c in contacts) {
      if (c.name == n) return c;
    }
    return null;
  }

  Contact? contactByPk(String pk) {
    for (final c in contacts) {
      if (c.pk == pk) return c;
    }
    return null;
  }

  /// Profile text. Pass only what changed.
  void saveProfile({String? name, String? bio, int? color, int? font, int? fx, int? deco, int? c2, int? ptheme, int? card}) {
    final m = <String, Object>{
      if (name != null) 'name': name,
      if (bio != null) 'bio': bio,
      if (color != null) 'color': color,
      if (font != null) 'font': font,
      if (fx != null) 'fx': fx,
      if (deco != null) 'deco': deco,
      if (c2 != null) 'c2': c2,
      if (ptheme != null) 'ptheme': ptheme,
      if (card != null) 'card': card,
    };
    submit('/pset ${jsonEncode(m)}');
  }

  // ---- people
  void block(String pk) => submit('/block $pk');
  void unblock(String pk) => submit('/unblock $pk');
  void ignore(String pk) => submit('/ignore $pk');
  void unignore(String pk) => submit('/unignore $pk');
  void unfriend(String pk) => submit('/unfriend $pk');

  // ---- groups
  void leaveGroup() => submit('/gleave');
  void groupSet(String field, String value) => submit('/gset $field $value');
  void kick(String pk) => submit('/gkick $pk');
  void ban(String pk) => submit('/gban $pk');
  void unban(String pk) => submit('/gunban $pk');
  void timeout(String pk, int minutes) => submit('/gtimeout $pk $minutes');
  void setAdmin(String pk, bool on) => submit('/gadmin $pk ${on ? 'on' : 'off'}');
  void giveOwner(String pk) => submit('/gowner $pk');
  void setShots(bool on) => submit('/gshots ${on ? 'on' : 'off'}');
  void schedule(DateTime at, String text) => submit('/schedule ${at.millisecondsSinceEpoch ~/ 1000} $text');
  void unschedule(String id) => submit('/unschedule $id');
  void setAutoMedia(bool on) => submit('/automedia ${on ? 'on' : 'off'}');

  /// Group picture (still or animated). null removes it.
  void groupPic(String? path) => submit('/gpic ${path ?? '-'}');

  // ---- mute
  /// minutes: 0 = unmute, -1 = until I unmute.
  /// Delete a message for everyone (only if you wrote it, or you moderate the chat).
  void deleteMsg(int id) => submit('/ctl ${jsonEncode({'c': 'del', 't': id})}');

  void pinMsg(int id, bool on) => submit('/ctl ${jsonEncode({'c': 'pin', 't': id, 'on': on})}');

  /// Remove a message from this device only.
  void removeLocal(int id) => submit('/lrm $id');

  /// Send a copy of [text] (already encoded) to another chat.
  void forward(int chatIndex, String text) => submit('/fwd $chatIndex $text');

  void mute(int chatIndex, int minutes) => submit('/mute $chatIndex ${minutes < 0 ? 'forever' : minutes}');

  // ---- what I'm doing
  void setPresence(int status, int kind, String text, {bool timer = false, int? since}) {
    final s = since ?? (timer ? DateTime.now().millisecondsSinceEpoch ~/ 1000 : 0);
    submit('/presence $status $kind $s ${text.replaceAll('\n', ' ').trim()}');
  }

  // ---- linked devices
  void pairNew() => submit('/pair_new');
  void pairCancel() => submit('/pair_cancel');
  void pairJoin(String code) => submit('/pair_join ${code.replaceAll(RegExp(r'\s+'), '')}');
  void devRemove() => submit('/dev_remove');
  void devName(String n) => submit('/dev_name $n');
  void takeover({bool force = false}) => submit(force ? '/takeover force' : '/takeover');

  /// slot: av (picture), bn (banner), ef (video effect), wp (wallpaper). null path clears it.
  void setMedia(String slot, String? path) => submit('/pmedia $slot ${path ?? '-'}');

  /// Auto-delete timer for a chat (0 = keep forever).
  void setTtl(int chatIndex, int secs) {
    select(chatIndex);
    submit('/ttl $secs');
  }

  void select(int i) {
    _N.select(i);
    _tick();
  }

  void shutdown() {
    _timer?.cancel();
    _N.close();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}
