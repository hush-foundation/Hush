import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'account.dart';
import 'core.dart';
import 'notify.dart';
import 'reply.dart';

// Permission bits (see docs/COMMUNITY_PROTOCOL.md)
const pView = 1, pSend = 2, pManageMsg = 4, pPin = 8, pKick = 16, pBan = 32, pTimeout = 64, pChannels = 128, pRoles = 256, pCommunity = 512, pAdmin = 1024, pMentionAll = 2048, pSched = 4096, pApprove = 8192, pEmbed = 16384;

/// Names for the permission switches in the role editor.
const permNames = <(int, String, String)>[
  (pView, 'View channels', 'See channels and read messages'),
  (pSend, 'Send messages', 'Write in channels'),
  (pEmbed, 'Link previews', 'Attach link cards to messages'),
  (pMentionAll, 'Mention everyone', 'Use @everyone'),
  (pSched, 'Schedule messages', 'Send messages at a later time'),
  (pManageMsg, 'Manage messages', 'Delete other people\'s messages'),
  (pPin, 'Pin messages', ''),
  (pTimeout, 'Time out members', 'Stop someone from writing for a while'),
  (pKick, 'Kick members', ''),
  (pBan, 'Ban members', ''),
  (pApprove, 'Approve new members', 'Accept or decline join requests'),
  (pChannels, 'Manage channels', 'Create, change and delete channels and categories'),
  (pRoles, 'Manage roles', 'Create roles and give them to members'),
  (pCommunity, 'Manage community', 'Name, rules, questions, screenshot blocker'),
  (pAdmin, 'Administrator', 'Everything except giving away ownership'),
];

int _int(dynamic v, [int d = 0]) => v is num ? v.toInt() : d;
String _str(dynamic v, [String d = '']) => v is String ? v : d;
bool _bool(dynamic v) => v == true;
List _list(dynamic v) => v is List ? v : const [];

class CRole {
  CRole(this.id, this.name, this.color, this.perms, this.pos, this.hoist);
  final String id, name;
  final int color, perms, pos;
  final bool hoist;
  static CRole? from(dynamic j) => j is Map && _str(j['id']).isNotEmpty ? CRole(_str(j['id']), _str(j['name']), _int(j['color']), _int(j['perms']), _int(j['pos']), _bool(j['hoist'])) : null;
}

class CCat {
  CCat(this.id, this.name, this.pos);
  final String id, name;
  final int pos;
  static CCat? from(dynamic j) => j is Map && _str(j['id']).isNotEmpty ? CCat(_str(j['id']), _str(j['name']), _int(j['pos'])) : null;
}

class CChan {
  CChan(this.id, this.name, this.type, this.cat, this.pos, this.topic, this.slow, this.readonly, this.my, this.last);
  final String id, name, type, topic;
  final String? cat;
  final int pos, slow, my, last;
  final bool readonly;
  bool get forum => type == 'forum';
  bool get announce => type == 'announce';
  String get glyph => forum ? '▤' : (announce ? '📣' : '#');
  static CChan? from(dynamic j) {
    if (j is! Map || _str(j['id']).isEmpty) return null;
    final t = _str(j['type'], 'text');
    return CChan(_str(j['id']), _str(j['name']), const ['text', 'announce', 'forum'].contains(t) ? t : 'text', j['cat'] is String ? j['cat'] as String : null, _int(j['pos']), _str(j['topic']), _int(j['slow']), _bool(j['readonly']), _int(j['my'], pView | pSend), _int(j['last']));
  }
}

class CMember {
  CMember(this.pk, this.name, this.nick, this.roles, this.timeout, this.online, this.joined);
  final String pk, name, nick;
  final List<String> roles;
  final int timeout, joined;
  final bool online;
  String get shown => nick.isNotEmpty ? nick : name;
  bool get timedOut => timeout > DateTime.now().millisecondsSinceEpoch ~/ 1000;
  static CMember? from(dynamic j) {
    if (j is! Map || _str(j['pk']).length != 64) return null;
    return CMember(_str(j['pk']), _str(j['name'], 'member'), _str(j['nick']), [for (final r in _list(j['roles'])) if (r is String) r], _int(j['timeout']), _bool(j['online']), _int(j['joined']));
  }
}

class CMsg {
  CMsg({required this.id, required this.ch, this.thread, required this.from, required this.name, required this.ts, required this.text, this.replyId, this.replyWho, this.replyText, this.embed, this.fwd, this.pin = false, this.post = false, this.title = '', this.tags = const [], this.replies = 0, this.del = false, this.edited = false});
  final String id, ch, from, name, text, title;
  final String? thread, replyId, replyWho, replyText, fwd;
  final int ts, replies;
  final Embed? embed;
  final bool pin, post, del, edited;
  final List<String> tags;

  CMsg copy({bool? pin, bool? del, int? replies}) => CMsg(id: id, ch: ch, thread: thread, from: from, name: name, ts: ts, text: del == true ? '' : text, replyId: replyId, replyWho: replyWho, replyText: replyText, embed: embed, fwd: fwd, pin: pin ?? this.pin, post: post, title: title, tags: tags, replies: replies ?? this.replies, del: del ?? this.del, edited: edited);

  static CMsg? from_(dynamic j) {
    if (j is! Map || _str(j['id']).isEmpty || _str(j['ch']).isEmpty) return null;
    final r = j['reply'];
    String clip(String s, int n) => s.length > n ? '${s.substring(0, n)}…' : s;
    return CMsg(
      id: _str(j['id']),
      ch: _str(j['ch']),
      thread: j['thread'] is String ? j['thread'] as String : null,
      from: _str(j['from']),
      name: clip(cleanText(_str(j['name'], 'member')), 32),
      ts: _int(j['ts']),
      text: cleanText(_str(j['text'])).length > 4000 ? cleanText(_str(j['text'])).substring(0, 4000) : cleanText(_str(j['text'])),
      replyId: r is Map ? _str(r['id']) : null,
      replyWho: r is Map ? clip(cleanText(_str(r['who'])), 32) : null,
      replyText: r is Map ? clip(cleanText(_str(r['text'])), 90) : null,
      embed: Embed.from(j['embed']),
      fwd: j['fwd'] is String && (j['fwd'] as String).isNotEmpty ? clip(cleanText(j['fwd'] as String), 32) : null,
      pin: _bool(j['pin']),
      post: _bool(j['post']),
      title: clip(cleanText(_str(j['title'])), 120),
      tags: [for (final t in _list(j['tags']).take(6)) if (t is String) clip(cleanText(t), 20)],
      replies: _int(j['replies']),
      del: _bool(j['del']),
      edited: _bool(j['edited']),
    );
  }
}

class COpt {
  COpt(this.id, this.label, this.roles);
  final String id, label;
  final List<String> roles;
  Map<String, Object?> toJson() => {'id': id, 'label': label, if (roles.isNotEmpty) 'roles': roles};
}

class CQuestion {
  CQuestion(this.id, this.text, this.kind, this.required, this.options);
  final String id, text, kind; // text | choice | multi
  final bool required;
  final List<COpt> options;
  Map<String, Object?> toJson() => {'id': id, 'text': text, 'kind': kind, 'required': required, 'options': [for (final o in options) o.toJson()]};
  static CQuestion? from(dynamic j) {
    if (j is! Map || _str(j['id']).isEmpty) return null;
    final k = _str(j['kind'], 'text');
    return CQuestion(_str(j['id']), _str(j['text']), const ['text', 'choice', 'multi'].contains(k) ? k : 'text', _bool(j['required']), [
      for (final o in _list(j['options']).take(40))
        if (o is Map && _str(o['id']).isNotEmpty) COpt(_str(o['id']), _str(o['label']), [for (final r in _list(o['roles'])) if (r is String) r]),
    ]);
  }
}

class JoinReq {
  JoinReq(this.pk, this.name, this.ts, this.answers);
  final String pk, name;
  final int ts;
  final List<(String, String)> answers;
}

class SchedMsg {
  SchedMsg(this.id, this.ch, this.at, this.text);
  final String id, ch, text;
  final int at;
}

/// One community server and everything the app currently knows about it. The server is the source of truth;
/// nothing here is stored on the device except the server's address and name.
class Community {
  Community(this.pk, this.addr, this.name);
  final String pk;
  String addr, name;

  bool linkUp = false, helloSent = false;

  /// connecting | guest | pending | member | banned
  String phase = 'connecting';
  String reason = '', lastErr = '';
  String about = '', rules = '', icon = '', owner = '';
  int color = 0, memberCount = 0;
  bool shots = false;
  String joinMode = 'open';
  List<CQuestion> joinQ = [], postQ = [];
  bool postDone = true;

  List<CRole> roles = [];
  List<CCat> cats = [];
  List<CChan> channels = [];
  final Map<String, CMember> members = {};
  List<String> myRoles = [];
  int perms = 0, myTimeout = 0;
  String myPk = '';

  final Map<String, List<CMsg>> msgs = {};
  final Map<String, bool> more = {};
  final Map<String, int> unread = {};
  List<JoinReq> reqs = [];
  List<SchedMsg> sched = [];
  List<(String, String, String)> bans = [];

  /// The channel that is open on screen (no unread count for it).
  String? open;

  bool get isOwner => owner.isNotEmpty && owner == myPk;
  bool can(int bit) => isOwner || perms & pAdmin != 0 || perms & bit != 0;
  bool canIn(CChan c, int bit) => isOwner || perms & pAdmin != 0 || c.my & pAdmin != 0 || c.my & bit != 0;
  bool get canModerate => can(pKick) || can(pBan) || can(pTimeout);
  bool get canManage => can(pCommunity) || can(pChannels) || can(pRoles) || can(pApprove) || can(pBan) || can(pManageMsg);
  bool get timedOut => myTimeout > DateTime.now().millisecondsSinceEpoch ~/ 1000;
  int get unreadTotal => unread.values.fold(0, (a, b) => a + b);

  CChan? chan(String? id) => id == null ? null : channels.cast<CChan?>().firstWhere((c) => c!.id == id, orElse: () => null);
  CRole? role(String id) => roles.cast<CRole?>().firstWhere((r) => r!.id == id, orElse: () => null);
  String key(String ch, [String? thread]) => thread == null ? ch : '$ch#$thread';

  /// Roles of a member, highest first.
  List<CRole> rolesOf(CMember m) {
    final r = [for (final id in m.roles) if (role(id) != null) role(id)!];
    r.sort((a, b) => b.pos.compareTo(a.pos));
    return r;
  }

  int topPos(String pk) {
    if (pk == owner) return 1 << 30;
    final m = members[pk];
    if (m == null) return -1;
    final r = rolesOf(m);
    return r.isEmpty ? 0 : r.first.pos;
  }

  /// Can I act (kick, ban, time out, change roles) on this person?
  bool outranks(String target) => target != myPk && target != owner && (isOwner || topPos(myPk) > topPos(target));

  int? roleColor(CMember m) {
    for (final r in rolesOf(m)) {
      if (r.color != 0) return r.color;
    }
    return null;
  }
}

/// Reads the messages from all communities and sends requests. Lives inside [Hush].
class ComHub extends ChangeNotifier {
  ComHub(this.h);
  final Hush h;
  final List<Community> list = [];
  int _seen = 0, _rid = 0;
  final _wait = <String, Completer<Map<String, dynamic>>>{};

  Community? find(String pk) => list.cast<Community?>().firstWhere((c) => c!.pk == pk, orElse: () => null);

  int get unreadTotal => list.fold(0, (a, c) => a + (Account.prefs.getBool('cm:${c.pk}') == true ? 0 : c.unreadTotal));

  bool muted(String pk) => Account.prefs.getBool('cm:$pk') ?? false;
  Future<void> setMuted(String pk, bool v) async {
    await Account.prefs.setBool('cm:$pk', v);
    notifyListeners();
  }

  // ---- talking to the engine

  bool send(Community c, Map<String, Object?> j) {
    final s = jsonEncode(j);
    if (s.length > 58000 || !c.linkUp) return false;
    h.submit('/com_send ${c.pk} $s');
    return true;
  }

  /// Send a request and wait for its `ok` / `err`.
  Future<Map<String, dynamic>> ask(Community c, Map<String, Object?> j) {
    final rid = 'r${++_rid}';
    final done = Completer<Map<String, dynamic>>();
    if (!send(c, {...j, 'rid': rid})) {
      return Future.value({'op': 'err', 'text': 'Not connected to the community. Wait for Tor and try again.'});
    }
    _wait[rid] = done;
    return done.future.timeout(const Duration(seconds: 40), onTimeout: () {
      _wait.remove(rid);
      return {'op': 'err', 'text': 'The community did not answer in time.'};
    });
  }

  void add(String invite) => h.submit('/com_add ${invite.trim()}');
  void remove(String pk) {
    h.submit('/com_rm $pk');
    list.removeWhere((c) => c.pk == pk);
    notifyListeners();
  }

  void reconnect(Community c) => h.submit('/com_add ${c.pk}@${c.addr} ${c.name}');

  // ---- from the engine's snapshot

  void ingest(List? coms, List? events) {
    var changed = false;
    final seen = <String>{};
    for (final j in coms ?? const []) {
      if (j is! Map) continue;
      final pk = _str(j['pk']);
      seen.add(pk);
      var c = find(pk);
      if (c == null) {
        c = Community(pk, _str(j['addr']), _str(j['name'], 'Community'));
        list.add(c);
        changed = true;
      }
      if (c.addr != _str(j['addr'])) c.addr = _str(j['addr']);
      final up = _bool(j['up']);
      if (up != c.linkUp) {
        c.linkUp = up;
        changed = true;
        if (!up) {
          c.helloSent = false;
          if (c.phase != 'banned') c.phase = 'connecting';
        }
      }
      if (up && !c.helloSent) {
        c.helloSent = true;
        send(c, {'op': 'hello', 'v': 1, 'name': h.me.name.isEmpty ? 'member' : h.me.name});
      }
      c.myPk = h.myId;
    }
    if (list.length != seen.length || list.any((c) => !seen.contains(c.pk))) {
      list.removeWhere((c) => !seen.contains(c.pk));
      changed = true;
    }
    var top = _seen;
    for (final e in events ?? const []) {
      if (e is! Map) continue;
      final s = _int(e['s']);
      if (s <= _seen) continue;
      top = s > top ? s : top;
      final c = find(_str(e['pk']));
      if (c == null) continue;
      try {
        final d = jsonDecode(_str(e['j']));
        if (d is Map<String, dynamic>) {
          _handle(c, d);
          changed = true;
        }
      } catch (_) {}
    }
    if (top > _seen) {
      _seen = top;
      h.submit('/com_ack $top');
    }
    if (changed) notifyListeners();
  }

  // ---- one document from a server

  void _handle(Community c, Map<String, dynamic> d) {
    final op = _str(d['op']);
    final rid = _str(d['rid']);
    if (rid.isNotEmpty && (op == 'ok' || op == 'err')) _wait.remove(rid)?.complete(d);
    switch (op) {
      case '_fail':
        c.lastErr = _str(d['why']);
      case 'welcome':
        _card(c, d);
        final st = _str(_map(d['you'])['state'], 'guest');
        _setState(c, st, _str(_map(d['you'])['reason']));
        if (st == 'member') send(c, {'op': 'sync'});
      case 'sync':
        _card(c, d);
        _sync(c, d);
      case 'you':
        final y = d;
        final was = c.phase;
        if (y['roles'] is List) c.myRoles = [for (final r in _list(y['roles'])) if (r is String) r];
        if (y['perms'] != null) c.perms = _int(y['perms']);
        if (y['timeout'] != null) c.myTimeout = _int(y['timeout']);
        _setState(c, _str(y['state'], c.phase), _str(y['reason']));
        if (c.phase == 'member' && was != 'member') send(c, {'op': 'sync'});
        if (c.phase == 'guest' && was == 'member') {
          c.msgs.clear();
          c.members.clear();
          c.channels = [];
        }
      case 'msg':
        final m = CMsg.from_(d['m']);
        if (m != null) _add(c, m);
      case 'history':
        final ch = _str(d['ch']);
        final th = d['thread'] is String ? d['thread'] as String : null;
        final k = c.key(ch, th);
        final got = [for (final j in _list(d['msgs'])) if (CMsg.from_(j) != null) CMsg.from_(j)!];
        final cur = c.msgs[k] ?? [];
        final ids = cur.map((m) => m.id).toSet();
        final merged = [...got.where((m) => !ids.contains(m.id)), ...cur];
        merged.sort((a, b) => a.ts != b.ts ? a.ts.compareTo(b.ts) : a.id.compareTo(b.id));
        c.msgs[k] = merged.length > 600 ? merged.sublist(merged.length - 600) : merged;
        c.more[k] = _bool(d['more']);
      case 'msg_del':
        _mapMsg(c, _str(d['ch']), _str(d['id']), (m) => m.copy(del: true));
      case 'msg_pin':
        _mapMsg(c, _str(d['ch']), _str(d['id']), (m) => m.copy(pin: _bool(d['on'])));
      case 'member':
        final m = CMember.from(d['m']);
        if (m != null) c.members[m.pk] = m;
        if (m != null && m.pk == c.myPk) {
          c.myRoles = m.roles;
          c.myTimeout = m.timeout;
        }
      case 'member_del':
        c.members.remove(_str(d['pk']));
      case 'role':
        final r = CRole.from(d['r']);
        if (r != null) c.roles = [...c.roles.where((x) => x.id != r.id), r];
      case 'role_del':
        c.roles = c.roles.where((r) => r.id != _str(d['id'])).toList();
      case 'channel':
        final ch = CChan.from(d['c']);
        if (ch != null) c.channels = [...c.channels.where((x) => x.id != ch.id), ch];
      case 'channel_del':
        c.channels = c.channels.where((x) => x.id != _str(d['id'])).toList();
        c.msgs.removeWhere((k, _) => k == _str(d['id']) || k.startsWith('${_str(d['id'])}#'));
      case 'cat':
        final ct = CCat.from(d['c']);
        if (ct != null) c.cats = [...c.cats.where((x) => x.id != ct.id), ct];
      case 'cat_del':
        c.cats = c.cats.where((x) => x.id != _str(d['id'])).toList();
      case 'community':
        _card(c, d);
      case 'reqs':
        c.reqs = [
          for (final r in _list(d['list']))
            if (r is Map && _str(r['pk']).length == 64) JoinReq(_str(r['pk']), _str(r['name'], 'member'), _int(r['ts']), [for (final a in _list(r['answers'])) if (a is Map) (_str(a['q']), _str(a['a']))]),
        ];
      case 'sched':
        c.sched = [for (final s in _list(d['list'])) if (s is Map && _str(s['id']).isNotEmpty) SchedMsg(_str(s['id']), _str(s['ch']), _int(s['at']), _str(s['text']))];
      case 'bans':
        c.bans = [for (final b in _list(d['list'])) if (b is Map && _str(b['pk']).length == 64) (_str(b['pk']), _str(b['name'], 'member'), _str(b['reason']))];
      case 'err':
        if (rid.isEmpty) c.lastErr = _str(d['text']);
    }
  }

  Map _map(dynamic v) => v is Map ? v : const {};

  void _setState(Community c, String st, String reason) {
    c.phase = const ['guest', 'pending', 'member', 'banned'].contains(st) ? st : 'guest';
    c.reason = reason;
  }

  void _card(Community c, Map d) {
    if (d['name'] != null) {
      final n = _str(d['name']);
      if (n.isNotEmpty && n != c.name) {
        c.name = n.length > 40 ? n.substring(0, 40) : n;
        h.submit('/com_name ${c.pk} ${c.name}');
      }
    }
    if (d['about'] != null) c.about = _str(d['about']);
    if (d['rules'] != null) c.rules = _str(d['rules']);
    if (d['icon'] != null) c.icon = String.fromCharCodes(_str(d['icon']).runes.take(2));
    if (d['color'] != null) c.color = _int(d['color']);
    if (d['owner'] != null) c.owner = _str(d['owner']);
    if (d['members'] != null) c.memberCount = _int(d['members']);
    if (d['shots'] != null) c.shots = _bool(d['shots']);
    final j = d['join'];
    if (j is Map) {
      final m = _str(j['mode'], 'open');
      c.joinMode = const ['open', 'questions', 'approval'].contains(m) ? m : 'open';
      c.joinQ = [for (final q in _list(j['questions']).take(25)) if (CQuestion.from(q) != null) CQuestion.from(q)!];
    }
    final p = d['post'];
    if (p is Map) {
      c.postQ = [for (final q in _list(p['questions']).take(25)) if (CQuestion.from(q) != null) CQuestion.from(q)!];
      if (p['done'] != null) c.postDone = _bool(p['done']);
    }
  }

  void _sync(Community c, Map d) {
    c.roles = [for (final r in _list(d['roles'])) if (CRole.from(r) != null) CRole.from(r)!];
    c.cats = [for (final r in _list(d['cats'])) if (CCat.from(r) != null) CCat.from(r)!];
    c.channels = [for (final r in _list(d['channels']).take(300)) if (CChan.from(r) != null) CChan.from(r)!];
    c.members
      ..clear()
      ..addEntries([for (final r in _list(d['members']).take(500)) if (CMember.from(r) != null) MapEntry(CMember.from(r)!.pk, CMember.from(r)!)]);
    final y = _map(d['you']);
    c.myRoles = [for (final r in _list(y['roles'])) if (r is String) r];
    c.perms = _int(y['perms']);
    c.myTimeout = _int(y['timeout']);
    if (c.phase != 'member') c.phase = 'member';
    final keep = c.open;
    if (keep != null && c.chan(keep) == null) c.open = null;
  }

  void _mapMsg(Community c, String ch, String id, CMsg Function(CMsg) f) {
    for (final e in c.msgs.entries) {
      if (!e.key.startsWith(ch)) continue;
      final i = e.value.indexWhere((m) => m.id == id);
      if (i >= 0) e.value[i] = f(e.value[i]);
    }
  }

  void _add(Community c, CMsg m) {
    final k = c.key(m.ch, m.thread);
    final l = c.msgs.putIfAbsent(k, () => []);
    if (l.any((x) => x.id == m.id)) return;
    l.add(m);
    l.sort((a, b) => a.ts != b.ts ? a.ts.compareTo(b.ts) : a.id.compareTo(b.id));
    if (l.length > 600) l.removeAt(0);
    if (m.thread != null) {
      _mapMsg(c, m.ch, m.thread!, (p) => p.copy(replies: p.replies + 1));
    }
    final mine = m.from == c.myPk;
    final ch = c.chan(m.ch);
    if (mine || ch == null) return;
    final looking = c.open == m.ch && Notify.foreground;
    if (looking) return;
    c.unread[m.ch] = (c.unread[m.ch] ?? 0) + 1;
    final mention = mentionsMe(m.text, c.myPk);
    if (Notify.foreground || Account.isDecoy || !Notify.on) return;
    if (muted(c.pk) && !(mention && Notify.mentionBypass)) return;
    final t = '${c.name} · ${ch.glyph}${ch.name}';
    final body = Notify.hide ? (mention ? 'Someone mentioned you' : 'New message') : '${m.name}: ${m.post ? m.title : plainPreview(m.text)}';
    Notify.show('com:${c.pk}:${m.ch}', t, mention ? 'Mentioned you · $body' : body);
  }

  // ---- things the screens do

  void openChannel(Community c, String ch, {String? thread}) {
    if (thread == null) {
      c.open = ch;
      c.unread.remove(ch);
    }
    final k = c.key(ch, thread);
    if ((c.msgs[k] ?? const []).isEmpty) {
      send(c, {'op': 'history', 'ch': ch, 'limit': 50, if (thread != null) 'thread': thread});
    }
    notifyListeners();
  }

  void older(Community c, String ch, {String? thread}) {
    final l = c.msgs[c.key(ch, thread)] ?? const [];
    if (l.isEmpty) return;
    send(c, {'op': 'history', 'ch': ch, 'before': l.first.id, 'limit': 50, if (thread != null) 'thread': thread});
  }
}
