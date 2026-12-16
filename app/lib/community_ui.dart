import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'account.dart';
import 'community.dart';
import 'community_settings.dart';
import 'core.dart';
import 'embed.dart';
import 'guard.dart';
import 'home.dart';
import 'markdown.dart';
import 'msg_ui.dart';
import 'people.dart';
import 'reply.dart';
import 'skin.dart';
import 'theme.dart';
import 'widgets.dart';

// ---------------------------------------------------------------- small helpers

double _r(double d) => Skin.radius < 0 ? d : Skin.radius;
String _initial(String s) => s.trim().isEmpty ? '?' : String.fromCharCodes(s.trim().runes.take(1)).toUpperCase();
Color _col(int v, Color fb) => v == 0 ? fb : Color(v).withAlpha(255);
void _snack(BuildContext c, String s) => ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text(s)));

String _clock(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
  final n = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final t = '${two(d.hour)}:${two(d.minute)}';
  return d.year == n.year && d.month == n.month && d.day == n.day ? t : '${d.day}/${d.month} $t';
}

/// Send a request and show the server's refusal if there is one. True when it worked.
Future<bool> comDo(BuildContext context, Hush h, Community c, Map<String, Object?> j) async {
  final r = await h.com.ask(c, j);
  if (r['op'] == 'err') {
    if (context.mounted) _snack(context, (r['text'] is String && (r['text'] as String).isNotEmpty) ? r['text'] as String : 'The community refused that.');
    return false;
  }
  return true;
}

void openCommunity(BuildContext context, Hush h, String pk) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CommunityPage(h: h, pk: pk)));

/// "Join a community": paste an invite and open it.
Future<void> joinCommunity(BuildContext context, Hush h) async {
  final r = await askFields(context, 'Join a community', ['Invite'], ok: 'Join', paste: 0, note: 'Communities are run by someone with their own server. Paste the invite (hushcom:…). Unlike group chats, the server can read what is said in a community.');
  if (r == null || r.isEmpty || !context.mounted) return;
  final m = RegExp(r'^(?:hushcom:)?([0-9a-fA-F]{64})@(\S{3,200})$').firstMatch(r[0].trim());
  if (m == null) {
    _snack(context, 'That is not a community invite. It looks like hushcom:<key>@<address>.');
    return;
  }
  final pk = m[1]!.toLowerCase();
  h.com.add('$pk@${m[2]}');
  openCommunity(context, h, pk);
}

// ---------------------------------------------------------------- chat list section

class CommunitySection extends StatelessWidget {
  const CommunitySection({super.key, required this.h});
  final Hush h;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: h.com,
      builder: (context, _) {
        if (h.com.list.isEmpty) return const SizedBox.shrink();
        final cs = Theme.of(context).colorScheme;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 4), child: Text('COMMUNITIES', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.primary, letterSpacing: 1.2, fontWeight: FontWeight.w700))),
          for (final c in h.com.list)
            Reveal(
              child: ListTile(
                leading: CommunityIcon(c: c, size: 44),
                title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(switch (c.phase) {
                  'member' => '${c.memberCount} members',
                  'guest' => 'Tap to join',
                  'pending' => 'Waiting for approval',
                  'banned' => 'Banned',
                  _ => c.linkUp ? 'Connecting…' : 'Reaching the server through Tor…',
                }),
                trailing: c.unreadTotal > 0 && !h.com.muted(c.pk)
                    ? Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2), decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(12)), child: Text('${c.unreadTotal}', style: TextStyle(color: cs.onPrimary, fontSize: 12, fontWeight: FontWeight.w700)))
                    : Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
                onTap: () => openCommunity(context, h, c.pk),
              ),
            ),
        ]);
      },
    );
  }
}

class CommunityIcon extends StatelessWidget {
  const CommunityIcon({super.key, required this.c, this.size = 40});
  final Community c;
  final double size;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final col = _col(c.color, cs.primary);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: col.withOpacity(.18), borderRadius: BorderRadius.circular(size * .32), border: Border.all(color: col.withOpacity(.5)), boxShadow: glow(col, blur: 12, a: .22)),
      child: Text(c.icon.isNotEmpty ? c.icon : _initial(c.name), style: TextStyle(fontSize: size * .46, color: col, fontWeight: FontWeight.w700)),
    );
  }
}

// ---------------------------------------------------------------- join questions

/// Answers to a list of questions. Calls [onChanged] with a map the server understands.
class QuestionForm extends StatefulWidget {
  const QuestionForm({super.key, required this.qs, required this.onChanged});
  final List<CQuestion> qs;
  final ValueChanged<Map<String, Object>> onChanged;
  @override
  State<QuestionForm> createState() => _QuestionFormState();
}

class _QuestionFormState extends State<QuestionForm> {
  final _a = <String, Object>{};

  void _set(String id, Object? v) {
    if (v == null || (v is String && v.trim().isEmpty) || (v is List && v.isEmpty)) {
      _a.remove(id);
    } else {
      _a[id] = v;
    }
    widget.onChanged(Map.of(_a));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final q in widget.qs) ...[
        Padding(padding: const EdgeInsets.only(top: 14, bottom: 6), child: Text('${q.text}${q.required ? ' *' : ''}', style: Theme.of(context).textTheme.titleSmall)),
        if (q.kind == 'text')
          TextField(maxLength: 300, minLines: 1, maxLines: 4, onChanged: (v) => _set(q.id, v.trim()), decoration: const InputDecoration(border: OutlineInputBorder(), counterText: ''))
        else if (q.kind == 'choice')
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final o in q.options) ChoiceChip(label: Text(o.label), selected: _a[q.id] == o.id, onSelected: (s) => setState(() => _set(q.id, s ? o.id : null))),
          ])
        else
          Wrap(spacing: 8, runSpacing: 6, children: [
            for (final o in q.options)
              FilterChip(
                label: Text(o.label),
                selected: (_a[q.id] as List?)?.contains(o.id) ?? false,
                onSelected: (s) => setState(() {
                  final l = List<String>.from((_a[q.id] as List?) ?? const []);
                  s ? l.add(o.id) : l.remove(o.id);
                  _set(q.id, l);
                }),
              ),
          ]),
      ],
      if (widget.qs.any((q) => q.required)) Padding(padding: const EdgeInsets.only(top: 8), child: Text('* required', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12))),
    ]);
  }
}

bool answersComplete(List<CQuestion> qs, Map<String, Object> a) => qs.every((q) => !q.required || a.containsKey(q.id));

// ---------------------------------------------------------------- the community page

class CommunityPage extends StatefulWidget {
  const CommunityPage({super.key, required this.h, required this.pk});
  final Hush h;
  final String pk;
  @override
  State<CommunityPage> createState() => _CommunityPageState();
}

class _CommunityPageState extends State<CommunityPage> {
  String? _ch;
  bool _asked = false;
  bool _joining = false;
  Map<String, Object> _ans = {};
  String _err = '';
  final _scaffold = GlobalKey<ScaffoldState>();

  Hush get h => widget.h;

  @override
  void dispose() {
    ScreenGuard.release(this);
    final c = h.com.find(widget.pk);
    if (c != null) c.open = null;
    super.dispose();
  }

  CChan? _pick(Community c) {
    final l = [...c.channels]..sort((a, b) => a.pos.compareTo(b.pos));
    return c.chan(_ch) ?? (l.isEmpty ? null : l.first);
  }

  void _select(Community c, CChan ch) {
    setState(() => _ch = ch.id);
    h.com.openChannel(c, ch.id);
  }

  Future<void> _postQuestions(Community c) async {
    _asked = true;
    var ans = <String, Object>{};
    final ok = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: const Text('Welcome! A few questions'),
          content: SizedBox(width: 420, child: SingleChildScrollView(child: QuestionForm(qs: c.postQ, onChanged: (a) => set(() => ans = a)))),
          actions: [
            if (!c.postQ.any((q) => q.required)) TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Skip')),
            FilledButton(onPressed: answersComplete(c.postQ, ans) ? () => Navigator.pop(ctx, true) : null, child: const Text('Continue')),
          ],
        ),
      ),
    );
    if (ok == true && mounted) await comDo(context, h, c, {'op': 'answers', 'answers': ans});
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: h.com,
      builder: (context, _) {
        final c = h.com.find(widget.pk);
        if (c == null) return _status(null);
        if (c.phase == 'member') {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted) return;
            ScreenGuard.want(this, c.shots);
            if (!_asked && c.postQ.isNotEmpty && !c.postDone) _postQuestions(c);
          });
          return _shell(c);
        }
        WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? ScreenGuard.want(this, false) : null);
        return switch (c.phase) {
          'guest' => _guest(c),
          'pending' => _info(c, Icons.hourglass_top, 'Waiting for approval', 'The people who run ${c.name} will look at your request. You can leave this page; it keeps trying in the background.'),
          'banned' => _info(c, Icons.block, 'You are banned', c.reason.isEmpty ? 'You cannot join this community.' : c.reason),
          _ => _status(c),
        };
      },
    );
  }

  // ---- not a member yet

  Widget _status(Community? c) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(c?.name ?? 'Community')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (c == null || c.lastErr.isEmpty) const CircularProgressIndicator() else Icon(Icons.cloud_off, size: 44, color: cs.error),
            const SizedBox(height: 18),
            Text(c == null || c.lastErr.isEmpty ? 'Reaching the server through Tor…' : c.lastErr, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text('The first connection can take a minute. The server has to be online.', textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
            const SizedBox(height: 18),
            if (c != null) Wrap(spacing: 10, children: [
              OutlinedButton(onPressed: () => h.com.reconnect(c), child: const Text('Try again')),
              TextButton(
                onPressed: () async {
                  if (await confirm(context, 'Remove ${c.name}?', 'It disappears from your list. You can add it again with the invite.', ok: 'Remove', danger: true)) {
                    h.com.remove(c.pk);
                    if (mounted) Navigator.pop(context);
                  }
                },
                child: const Text('Remove'),
              ),
            ]),
          ]),
        ),
      ),
    );
  }

  Widget _info(Community c, IconData icon, String title, String body) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(c.name)),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 48, color: cs.primary),
            const SizedBox(height: 14),
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(body, textAlign: TextAlign.center, style: TextStyle(color: cs.onSurfaceVariant)),
            const SizedBox(height: 18),
            TextButton(
              onPressed: () {
                h.com.remove(c.pk);
                Navigator.pop(context);
              },
              child: const Text('Remove from my list'),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _guest(Community c) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: Text(c.name)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: ListView(padding: const EdgeInsets.all(20), children: [
            Reveal(
              child: Column(children: [
                CommunityIcon(c: c, size: 84),
                const SizedBox(height: 14),
                Text(c.name, style: Theme.of(context).textTheme.headlineSmall, textAlign: TextAlign.center),
                Text('${c.memberCount} members', style: TextStyle(color: cs.onSurfaceVariant)),
                if (c.about.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 12), child: Text(c.about, textAlign: TextAlign.center)),
              ]),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
              child: Text('Communities run on a server. The people who run it can read what is said here. Your direct messages and group chats are not affected.', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
            ),
            if (c.rules.isNotEmpty) ExpansionTile(title: const Text('Rules'), children: [Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 12), child: Align(alignment: Alignment.centerLeft, child: Text(c.rules)))]),
            if (c.joinMode == 'approval') Padding(padding: const EdgeInsets.only(top: 10), child: Text('You need approval to join.', style: TextStyle(color: cs.primary))),
            if (c.joinQ.isNotEmpty) QuestionForm(qs: c.joinQ, onChanged: (a) => setState(() => _ans = a)),
            if (_err.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 10), child: Text(_err, style: TextStyle(color: cs.error))),
            const SizedBox(height: 18),
            FilledButton.icon(
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              onPressed: _joining || !answersComplete(c.joinQ, _ans)
                  ? null
                  : () async {
                      setState(() {
                        _joining = true;
                        _err = '';
                      });
                      final r = await h.com.ask(c, {'op': 'join', 'answers': _ans});
                      if (!mounted) return;
                      setState(() {
                        _joining = false;
                        if (r['op'] == 'err') _err = (r['text'] is String && (r['text'] as String).isNotEmpty) ? r['text'] as String : 'Could not join.';
                      });
                    },
              icon: _joining ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.login),
              label: Text(c.joinMode == 'approval' ? 'Ask to join' : 'Join'),
            ),
            TextButton(
              onPressed: () {
                h.com.remove(c.pk);
                Navigator.pop(context);
              },
              child: const Text('Not now'),
            ),
          ]),
        ),
      ),
    );
  }

  // ---- member view

  Widget _shell(Community c) {
    final cs = Theme.of(context).colorScheme;
    final ch = _pick(c);
    if (ch != null && c.open != ch.id) WidgetsBinding.instance.addPostFrameCallback((_) => mounted ? h.com.openChannel(c, ch.id) : null);
    return LayoutBuilder(builder: (context, bx) {
      final wide = bx.maxWidth >= 760;
      final triple = bx.maxWidth >= 1120;
      Widget channels(bool inDrawer) => ChannelPane(
            h: h,
            c: c,
            selected: ch?.id,
            onPick: (x) {
              if (inDrawer) Navigator.pop(context);
              _select(c, x);
            },
            onBack: () => Navigator.of(context).pop(),
          );
      final members = MembersPane(h: h, c: c);
      return ShotShield(
        on: c.shots,
        child: Scaffold(
          key: _scaffold,
          drawer: wide ? null : Drawer(width: 300, child: SafeArea(child: channels(true))),
          endDrawer: triple ? null : Drawer(width: 300, child: SafeArea(child: members)),
          body: SafeArea(
            child: Row(children: [
              if (wide) SizedBox(width: 270, child: channels(false)),
              if (wide) VerticalDivider(width: 1, color: cs.outlineVariant.withOpacity(.4)),
              Expanded(
                child: ch == null
                    ? const Center(child: Text('No channels yet'))
                    : ChannelView(
                        key: ValueKey('${c.pk}/${ch.id}'),
                        h: h,
                        c: c,
                        ch: ch,
                        onChannels: wide ? null : () => _scaffold.currentState?.openDrawer(),
                        onMembers: triple ? null : () => _scaffold.currentState?.openEndDrawer(),
                      ),
              ),
              if (triple) VerticalDivider(width: 1, color: cs.outlineVariant.withOpacity(.4)),
              if (triple) SizedBox(width: 250, child: members),
            ]),
          ),
        ),
      );
    });
  }
}

// ---------------------------------------------------------------- channel list

class ChannelPane extends StatelessWidget {
  const ChannelPane({super.key, required this.h, required this.c, required this.selected, required this.onPick, required this.onBack});
  final Hush h;
  final Community c;
  final String? selected;
  final ValueChanged<CChan> onPick;
  final VoidCallback onBack;

  Future<void> _menu(BuildContext context) {
    return showHushSheet<void>(context, (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      Widget item(IconData i, String t, VoidCallback f, {Color? color}) => ListTile(
            leading: Icon(i, color: color),
            title: Text(t, style: TextStyle(color: color)),
            onTap: () {
              Navigator.pop(ctx);
              f();
            },
          );
      return SafeArea(
        child: ListenableBuilder(
          listenable: h.com,
          builder: (ctx, _) => ListView(shrinkWrap: true, children: [
            Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Row(children: [CommunityIcon(c: c, size: 44), const SizedBox(width: 12), Expanded(child: Text(c.name, style: Theme.of(ctx).textTheme.titleMedium))])),
            if (c.about.isNotEmpty) Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(c.about, style: TextStyle(color: cs.onSurfaceVariant))),
            item(Icons.link, 'Copy invite', () async {
              await Clipboard.setData(ClipboardData(text: 'hushcom:${c.pk}@${c.addr}'));
              if (context.mounted) _snack(context, 'Invite copied');
            }),
            SwitchListTile(secondary: const Icon(Icons.notifications_off_outlined), title: const Text('Mute notifications'), value: h.com.muted(c.pk), onChanged: (v) => h.com.setMuted(c.pk, v)),
            if (c.rules.isNotEmpty) item(Icons.rule, 'Rules', () => showDialog<void>(context: context, builder: (d) => AlertDialog(title: const Text('Rules'), content: SingleChildScrollView(child: Text(c.rules)), actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('Close'))]))),
            item(Icons.badge_outlined, 'My nickname here', () async {
              final r = await askFields(context, 'Nickname', ['Nickname (empty to clear)'], ok: 'Save', initial: [c.members[c.myPk]?.nick ?? '']);
              if (r != null && context.mounted) await comDo(context, h, c, {'op': 'nick', 'nick': cleanText(r[0]).trim().replaceAll('\n', ' ')});
            }),
            if (c.canManage || c.can(pSched)) item(Icons.tune, 'Community settings', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => CommunitySettings(h: h, pk: c.pk)))),
            item(Icons.logout, 'Leave community', () async {
              if (!await confirm(context, 'Leave ${c.name}?', c.isOwner ? 'You own it. Give ownership to someone else first, or the server will refuse.' : 'You can join again with the invite.', ok: 'Leave', danger: true)) return;
              if (context.mounted) await comDo(context, h, c, {'op': 'leave'});
            }, color: cs.error),
            item(Icons.delete_outline, 'Remove from my list', () {
              h.com.remove(c.pk);
              Navigator.of(context).pop();
            }, color: cs.error),
          ]),
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final cats = [...c.cats]..sort((a, b) => a.pos.compareTo(b.pos));
    final chans = [...c.channels]..sort((a, b) => a.pos.compareTo(b.pos));
    final loose = [for (final x in chans) if (x.cat == null || !cats.any((k) => k.id == x.cat)) x];
    Widget tile(CChan x) {
      final sel = x.id == selected;
      final un = c.unread[x.id] ?? 0;
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
        child: Material(
          color: sel ? cs.primary.withOpacity(.16) : Colors.transparent,
          borderRadius: BorderRadius.circular(_r(12)),
          child: ListTile(
            dense: true,
            visualDensity: VisualDensity.compact,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(_r(12))),
            leading: Text(x.glyph, style: TextStyle(fontSize: 18, color: sel ? cs.primary : cs.onSurfaceVariant, fontWeight: FontWeight.w700)),
            title: Text(x.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: un > 0 || sel ? FontWeight.w700 : FontWeight.w500)),
            trailing: un > 0 ? Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1), decoration: BoxDecoration(color: cs.primary, borderRadius: BorderRadius.circular(10)), child: Text('$un', style: TextStyle(color: cs.onPrimary, fontSize: 11, fontWeight: FontWeight.w700))) : null,
            onTap: () => onPick(x),
          ),
        ),
      );
    }

    return Column(children: [
      InkWell(
        onTap: () => _menu(context),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(6, 8, 12, 8),
          child: Row(children: [
            IconButton(icon: const Icon(Icons.arrow_back), tooltip: 'Back to chats', onPressed: onBack),
            CommunityIcon(c: c, size: 34),
            const SizedBox(width: 10),
            Expanded(child: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
            const Icon(Icons.expand_more),
          ]),
        ),
      ),
      Divider(height: 1, color: cs.outlineVariant.withOpacity(.4)),
      Expanded(
        child: ListView(padding: const EdgeInsets.only(bottom: 20), children: [
          if (chans.isEmpty) Padding(padding: const EdgeInsets.all(20), child: Text('No channels yet.', style: TextStyle(color: cs.onSurfaceVariant))),
          for (final x in loose) tile(x),
          for (final k in cats) ...[
            Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 4), child: Text(k.name.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 1.1, fontWeight: FontWeight.w700))),
            for (final x in chans.where((x) => x.cat == k.id)) tile(x),
          ],
        ]),
      ),
    ]);
  }
}

// ---------------------------------------------------------------- members

class MembersPane extends StatelessWidget {
  const MembersPane({super.key, required this.h, required this.c});
  final Hush h;
  final Community c;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l = c.members.values.toList()
      ..sort((a, b) {
        if (a.online != b.online) return a.online ? -1 : 1;
        final p = c.topPos(b.pk).compareTo(c.topPos(a.pk));
        return p != 0 ? p : a.shown.toLowerCase().compareTo(b.shown.toLowerCase());
      });
    return Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 16, 16, 8), child: Align(alignment: Alignment.centerLeft, child: Text('MEMBERS · ${c.memberCount}', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.primary, letterSpacing: 1.1, fontWeight: FontWeight.w700)))),
      Expanded(
        child: ListView.builder(
          itemCount: l.length,
          itemBuilder: (ctx, i) {
            final m = l[i];
            final col = c.roleColor(m) != null ? _col(c.roleColor(m)!, cs.onSurface) : cs.onSurface;
            return ListTile(
              dense: true,
              leading: Stack(children: [
                CircleAvatar(radius: 16, backgroundColor: cs.primaryContainer, child: Text(_initial(m.shown), style: TextStyle(color: cs.onPrimaryContainer, fontWeight: FontWeight.w700))),
                if (m.online) Positioned(right: 0, bottom: 0, child: Container(width: 10, height: 10, decoration: BoxDecoration(color: Colors.greenAccent.shade400, shape: BoxShape.circle, border: Border.all(color: cs.surface, width: 2)))),
              ]),
              title: Text(m.shown, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: m.online ? col : col.withOpacity(.6), fontWeight: FontWeight.w600)),
              subtitle: m.pk == c.owner ? const Text('Owner') : (c.rolesOf(m).isEmpty ? null : Text(c.rolesOf(m).take(2).map((r) => r.name).join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis)),
              trailing: m.timedOut ? Icon(Icons.timer_outlined, size: 16, color: cs.error) : null,
              onTap: () => showMemberSheet(context, h, c, m),
            );
          },
        ),
      ),
    ]);
  }
}

Future<int?> _pickTimeout(BuildContext context) {
  const opts = <(String, int)>[('1 minute', 60), ('10 minutes', 600), ('1 hour', 3600), ('1 day', 86400), ('1 week', 604800), ('Remove timeout', 0)];
  return showHushSheet<int>(context, (ctx) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [for (final o in opts) ListTile(title: Text(o.$1), onTap: () => Navigator.pop(ctx, o.$2))])));
}

Future<void> showMemberSheet(BuildContext context, Hush h, Community c, CMember m) {
  return showHushSheet<void>(context, (ctx) {
    final cs = Theme.of(ctx).colorScheme;
    final me = m.pk == c.myPk;
    final can = c.outranks(m.pk);
    Widget item(IconData i, String t, VoidCallback f, {Color? color}) => ListTile(
          leading: Icon(i, color: color),
          title: Text(t, style: TextStyle(color: color)),
          onTap: () {
            Navigator.pop(ctx);
            f();
          },
        );
    return SafeArea(
      child: ListView(shrinkWrap: true, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Row(children: [
            CircleAvatar(radius: 26, backgroundColor: cs.primaryContainer, child: Text(_initial(m.shown), style: TextStyle(fontSize: 22, color: cs.onPrimaryContainer, fontWeight: FontWeight.w700))),
            const SizedBox(width: 14),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(m.shown, style: Theme.of(ctx).textTheme.titleMedium),
              if (m.nick.isNotEmpty) Text(m.name, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
              Text(m.pk == c.owner ? 'Owner' : (c.rolesOf(m).map((r) => r.name).join(', ').isEmpty ? 'Member' : c.rolesOf(m).map((r) => r.name).join(', ')), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
              if (m.timedOut) Text('Timed out', style: TextStyle(color: cs.error, fontSize: 12)),
            ])),
          ]),
        ),
        item(Icons.alternate_email, 'Copy mention', () => Clipboard.setData(ClipboardData(text: '@[${m.shown.replaceAll(RegExp(r'[\[\]|]'), '')}|${m.pk.substring(0, 8)}]'))),
        if (!me && can && c.can(pRoles)) item(Icons.shield_outlined, 'Roles', () => _rolesDialog(context, h, c, m)),
        if (!me && can && c.can(pTimeout)) item(Icons.timer_outlined, 'Timeout', () async {
          final s = await _pickTimeout(context);
          if (s == null || !context.mounted) return;
          await comDo(context, h, c, {'op': 'timeout', 'pk': m.pk, 'until': s == 0 ? 0 : DateTime.now().millisecondsSinceEpoch ~/ 1000 + s});
        }),
        if (!me && can && c.can(pKick)) item(Icons.person_remove_outlined, 'Kick', () async {
          if (await confirm(context, 'Kick ${m.shown}?', 'They can join again with the invite.', ok: 'Kick', danger: true) && context.mounted) await comDo(context, h, c, {'op': 'kick', 'pk': m.pk});
        }, color: cs.error),
        if (!me && can && c.can(pBan)) item(Icons.gavel, 'Ban', () async {
          final r = await askFields(context, 'Ban ${m.shown}', ['Reason (optional)'], ok: 'Ban');
          if (r != null && context.mounted) await comDo(context, h, c, {'op': 'ban', 'pk': m.pk, if (r[0].trim().isNotEmpty) 'reason': cleanText(r[0]).trim()});
        }, color: cs.error),
        if (!me && c.isOwner) item(Icons.key, 'Make owner', () async {
          if (await confirm(context, 'Give ${c.name} to ${m.shown}?', 'They become the owner and you lose owner rights. This cannot be undone by you.', ok: 'Transfer', danger: true) && context.mounted) await comDo(context, h, c, {'op': 'owner', 'pk': m.pk});
        }, color: cs.error),
      ]),
    );
  });
}

Future<void> _rolesDialog(BuildContext context, Hush h, Community c, CMember m) async {
  final mine = c.topPos(c.myPk);
  final avail = [for (final r in c.roles) if (c.isOwner || r.pos < mine) r]..sort((a, b) => b.pos.compareTo(a.pos));
  final sel = {...m.roles};
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: Text('Roles for ${m.shown}'),
        content: SizedBox(
          width: 380,
          child: avail.isEmpty
              ? const Text('There are no roles you can give.')
              : ListView(shrinkWrap: true, children: [
                  for (final r in avail)
                    CheckboxListTile(
                      value: sel.contains(r.id),
                      title: Text(r.name, style: TextStyle(color: r.color == 0 ? null : _col(r.color, Colors.white))),
                      onChanged: (v) => set(() => v == true ? sel.add(r.id) : sel.remove(r.id)),
                    ),
                ]),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save'))],
      ),
    ),
  );
  if (ok == true && context.mounted) {
    // roles the person has that I cannot touch stay as they are
    final keep = [for (final id in m.roles) if (!avail.any((r) => r.id == id)) id];
    await comDo(context, h, c, {'op': 'member_roles', 'pk': m.pk, 'roles': [...keep, ...sel.where((id) => avail.any((r) => r.id == id))]});
  }
}

// ---------------------------------------------------------------- one channel

class ChannelView extends StatefulWidget {
  const ChannelView({super.key, required this.h, required this.c, required this.ch, this.onChannels, this.onMembers, this.thread, this.threadTitle});
  final Hush h;
  final Community c;
  final CChan ch;
  final VoidCallback? onChannels, onMembers;

  /// Set when this view is the replies of one forum post.
  final String? thread, threadTitle;
  @override
  State<ChannelView> createState() => _ChannelViewState();
}

class _ChannelViewState extends State<ChannelView> {
  CMsg? _reply;
  Hush get h => widget.h;
  Community get c => widget.c;
  CChan get ch => widget.ch;

  Future<void> _newPost() async {
    final title = TextEditingController(), body = TextEditingController(), tags = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New post'),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: title, maxLength: 120, decoration: const InputDecoration(labelText: 'Title')),
              TextField(controller: body, minLines: 3, maxLines: 8, maxLength: 4000, decoration: const InputDecoration(labelText: 'Post (markdown works)')),
              TextField(controller: tags, decoration: const InputDecoration(labelText: 'Tags, separated by commas')),
            ]),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Post'))],
      ),
    );
    if (ok != true || !mounted || title.text.trim().isEmpty) return;
    final t = [for (final x in tags.text.split(',')) if (cleanText(x).trim().isNotEmpty) cleanText(x).trim()].take(6).toList();
    await comDo(context, h, c, {'op': 'post', 'ch': ch.id, 'title': cleanText(title.text).trim(), 'text': cleanText(body.text).trim(), if (t.isNotEmpty) 'tags': t});
  }

  void _pins() {
    final l = (c.msgs[c.key(ch.id)] ?? const <CMsg>[]).where((m) => m.pin && !m.del).toList().reversed.toList();
    showHushSheet<void>(context, (ctx) {
      final cs = Theme.of(ctx).colorScheme;
      return SafeArea(
        child: l.isEmpty
            ? const Padding(padding: EdgeInsets.all(28), child: Text('Nothing is pinned here.', textAlign: TextAlign.center))
            : ListView(shrinkWrap: true, children: [
                for (final m in l) ListTile(leading: Icon(Icons.push_pin, color: cs.primary), title: Text(m.name), subtitle: Text(m.post ? m.title : plainPreview(m.text), maxLines: 3, overflow: TextOverflow.ellipsis)),
              ]),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final inThread = widget.thread != null;
    final pins = (c.msgs[c.key(ch.id)] ?? const <CMsg>[]).where((m) => m.pin && !m.del).length;
    return Column(children: [
      Container(
        padding: const EdgeInsets.fromLTRB(4, 6, 6, 6),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: cs.primary.withOpacity(.25))), boxShadow: glow(cs.primary, blur: 14, a: .08)),
        child: Row(children: [
          if (inThread) const BackButton() else if (widget.onChannels != null) IconButton(icon: const Icon(Icons.menu), onPressed: widget.onChannels) else const SizedBox(width: 12),
          Text(ch.glyph, style: TextStyle(fontSize: 20, color: cs.primary, fontWeight: FontWeight.w700)),
          const SizedBox(width: 8),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(inThread ? (widget.threadTitle ?? 'Post') : ch.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              if (!inThread && ch.topic.isNotEmpty) Text(ch.topic, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
            ]),
          ),
          if (!inThread && pins > 0) IconButton(tooltip: 'Pinned', icon: Badge(label: Text('$pins'), child: const Icon(Icons.push_pin_outlined)), onPressed: _pins),
          if (!inThread && ch.forum && c.canIn(ch, pSend) && !c.timedOut) FilledButton.tonalIcon(onPressed: _newPost, icon: const Icon(Icons.add), label: const Text('New post')),
          if (widget.onMembers != null && !inThread) IconButton(tooltip: 'Members', icon: const Icon(Icons.people_outline), onPressed: widget.onMembers),
        ]),
      ),
      Expanded(child: ch.forum && !inThread ? _ForumList(h: h, c: c, ch: ch) : _MessageList(h: h, c: c, ch: ch, thread: widget.thread, onReply: (m) => setState(() => _reply = m))),
      if (!(ch.forum && !inThread)) ComComposer(h: h, c: c, ch: ch, thread: widget.thread, reply: _reply, onClearReply: () => setState(() => _reply = null)),
    ]);
  }
}

// ---------------------------------------------------------------- messages

class _MessageList extends StatelessWidget {
  const _MessageList({required this.h, required this.c, required this.ch, required this.onReply, this.thread});
  final Hush h;
  final Community c;
  final CChan ch;
  final String? thread;
  final ValueChanged<CMsg> onReply;

  @override
  Widget build(BuildContext context) {
    final key = c.key(ch.id, thread);
    final l = c.msgs[key] ?? const <CMsg>[];
    final more = c.more[key] == true;
    final cs = Theme.of(context).colorScheme;
    if (l.isEmpty) {
      return Center(child: Text(ch.announce ? 'No announcements yet.' : 'No messages yet. Say hi.', style: TextStyle(color: cs.onSurfaceVariant)));
    }
    return ListView.builder(
      reverse: true,
      padding: const EdgeInsets.fromLTRB(6, 8, 6, 8),
      itemCount: l.length + (more ? 1 : 0),
      itemBuilder: (ctx, i) {
        if (i == l.length) return Center(child: TextButton(onPressed: () => h.com.older(c, ch.id, thread: thread), child: const Text('Load older messages')));
        final m = l[l.length - 1 - i];
        final prev = i + 1 < l.length ? l[l.length - 2 - i] : null;
        final grouped = prev != null && prev.from == m.from && !m.post && !prev.del && !prev.post && m.ts - prev.ts < 300;
        return ComMsgTile(key: ValueKey(m.id), h: h, c: c, ch: ch, m: m, grouped: grouped, onReply: () => onReply(m));
      },
    );
  }
}

Future<void> showComMessageActions(BuildContext context, Hush h, Community c, CChan ch, CMsg m, {required VoidCallback onReply}) {
  final mine = m.from == c.myPk;
  final canDel = !m.del && (mine || c.canIn(ch, pManageMsg));
  final canPin = !m.del && c.canIn(ch, pPin);
  final canMod = !mine && c.outranks(m.from);
  final text = m.post && m.title.isNotEmpty ? '${m.title}\n${parseMsg(m.text).body}' : parseMsg(m.text).body;
  return showHushSheet<void>(context, (ctx) {
    final cs = Theme.of(ctx).colorScheme;
    Widget item(IconData i, String t, VoidCallback f, {Color? color}) => ListTile(
          leading: Icon(i, color: color),
          title: Text(t, style: TextStyle(color: color)),
          onTap: () {
            Navigator.pop(ctx);
            f();
          },
        );
    final who = c.members[m.from]?.shown ?? m.name;
    return SafeArea(
      child: ListView(shrinkWrap: true, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Text(m.del ? 'Deleted message' : plainPreview(text), maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant))),
        const Divider(height: 1),
        if (!m.del && c.canIn(ch, pSend) && !c.timedOut) item(Icons.reply, 'Reply', onReply),
        if (!m.del && text.trim().isNotEmpty)
          item(Icons.copy_rounded, 'Copy text', () async {
            await Clipboard.setData(ClipboardData(text: text));
            if (context.mounted) _snack(context, 'Copied');
          }),
        if (!m.del && text.trim().isNotEmpty) item(Icons.forward_to_inbox_outlined, 'Forward to a chat', () => showForwardSheet(context, h, body: text, from: who)),
        if (canPin) item(m.pin ? Icons.push_pin : Icons.push_pin_outlined, m.pin ? 'Unpin' : 'Pin', () => comDo(context, h, c, {'op': 'pin', 'id': m.id, 'on': !m.pin})),
        if (canDel)
          item(Icons.delete_outline, 'Delete', () async {
            if (await confirm(context, 'Delete this message?', mine ? 'It disappears for everyone.' : 'You are removing someone else\'s message for everyone.', ok: 'Delete', danger: true) && context.mounted) await comDo(context, h, c, {'op': 'del', 'id': m.id});
          }, color: cs.error),
        if (canMod && c.can(pTimeout)) item(Icons.timer_outlined, 'Timeout $who', () async {
          final s = await _pickTimeout(context);
          if (s == null || !context.mounted) return;
          await comDo(context, h, c, {'op': 'timeout', 'pk': m.from, 'until': s == 0 ? 0 : DateTime.now().millisecondsSinceEpoch ~/ 1000 + s});
        }),
        if (canMod && c.can(pKick)) item(Icons.person_remove_outlined, 'Kick $who', () async {
          if (await confirm(context, 'Kick $who?', 'They can join again with the invite.', ok: 'Kick', danger: true) && context.mounted) await comDo(context, h, c, {'op': 'kick', 'pk': m.from});
        }, color: cs.error),
        if (canMod && c.can(pBan)) item(Icons.gavel, 'Ban $who', () async {
          if (await confirm(context, 'Ban $who?', 'They are removed and cannot rejoin until unbanned.', ok: 'Ban', danger: true) && context.mounted) await comDo(context, h, c, {'op': 'ban', 'pk': m.from});
        }, color: cs.error),
      ]),
    );
  });
}

class ComMsgTile extends StatelessWidget {
  const ComMsgTile({super.key, required this.h, required this.c, required this.ch, required this.m, required this.grouped, required this.onReply});
  final Hush h;
  final Community c;
  final CChan ch;
  final CMsg m;
  final bool grouped;
  final VoidCallback onReply;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mem = c.members[m.from];
    final name = mem?.shown ?? m.name;
    final rc = mem == null ? null : c.roleColor(mem);
    final nameCol = rc != null ? _col(rc, cs.onSurface) : nickColor(name, cs);
    final mention = !m.del && mentionsMe(m.text, c.myPk);
    final myId = c.myPk.length >= 8 ? c.myPk.substring(0, 8) : '';
    final body = parseMsg(m.text).body;
    final style = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).copyWith(color: cs.onSurface, height: 1.32);

    void actions() => showComMessageActions(context, h, c, ch, m, onReply: onReply);
    return GestureDetector(
      onLongPress: actions,
      onSecondaryTap: actions,
      onHorizontalDragEnd: (d) {
        if ((d.primaryVelocity ?? 0) < -500 && !m.del && c.canIn(ch, pSend) && !c.timedOut) onReply();
      },
      child: Container(
        margin: EdgeInsets.only(top: grouped ? 0 : 10),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
        decoration: BoxDecoration(
          color: mention ? cs.primary.withOpacity(.10) : (m.pin ? cs.tertiary.withOpacity(.06) : null),
          borderRadius: BorderRadius.circular(_r(10)),
          border: mention ? Border(left: BorderSide(color: cs.primary, width: 3)) : null,
        ),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: 40,
            child: grouped ? null : CircleAvatar(radius: 17, backgroundColor: nameCol.withOpacity(.2), child: Text(_initial(name), style: TextStyle(color: nameCol, fontWeight: FontWeight.w700))),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (!grouped)
                Row(children: [
                  Flexible(child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: nameCol, fontWeight: FontWeight.w700))),
                  if (m.from == c.owner) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(Icons.workspace_premium, size: 14, color: cs.tertiary)),
                  const SizedBox(width: 8),
                  Text(_clock(m.ts), style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11)),
                  if (m.pin) Padding(padding: const EdgeInsets.only(left: 6), child: Icon(Icons.push_pin, size: 12, color: cs.tertiary)),
                  if (m.edited) Padding(padding: const EdgeInsets.only(left: 6), child: Text('edited', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 10))),
                ]),
              if (m.del)
                Text('This message was deleted', style: TextStyle(color: cs.onSurfaceVariant, fontStyle: FontStyle.italic))
              else ...[
                if (m.fwd != null) Padding(padding: const EdgeInsets.only(bottom: 2), child: Text('Forwarded from ${m.fwd}', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11, fontStyle: FontStyle.italic))),
                if (m.replyText != null) Padding(padding: const EdgeInsets.only(bottom: 4), child: QuoteBlock(who: m.replyWho ?? '', text: m.replyText!, ink: cs.primary)),
                if (m.post && m.title.isNotEmpty) Text(m.title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                if (body.trim().isNotEmpty) MdText(body, style: style, myId: myId, link: cs.primary),
                if (m.embed != null) Padding(padding: const EdgeInsets.only(top: 6), child: EmbedCard(h: h, embed: m.embed!, ink: cs.onSurface)),
              ],
            ]),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- forum

class _ForumList extends StatelessWidget {
  const _ForumList({required this.h, required this.c, required this.ch});
  final Hush h;
  final Community c;
  final CChan ch;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final key = c.key(ch.id);
    final posts = [for (final m in (c.msgs[key] ?? const <CMsg>[]).reversed) if (m.post && !m.del) m];
    final more = c.more[key] == true;
    if (posts.isEmpty) return Center(child: Text('No posts yet. Start the first one.', style: TextStyle(color: cs.onSurfaceVariant)));
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: posts.length + (more ? 1 : 0),
      itemBuilder: (ctx, i) {
        if (i == posts.length) return Center(child: TextButton(onPressed: () => h.com.older(c, ch.id), child: const Text('Load older posts')));
        final p = posts[i];
        final who = c.members[p.from]?.shown ?? p.name;
        return Reveal(
          delay: (i * 25).clamp(0, 200).toInt(),
          child: Card(
            margin: const EdgeInsets.only(bottom: 10),
            elevation: 0,
            color: cs.surfaceContainerHigh,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(_r(18)), side: BorderSide(color: p.pin ? cs.tertiary.withOpacity(.5) : cs.outlineVariant.withOpacity(.3))),
            child: InkWell(
              borderRadius: BorderRadius.circular(_r(18)),
              onTap: () {
                h.com.openChannel(c, ch.id, thread: p.id);
                Navigator.of(context).push(MaterialPageRoute(builder: (_) => _ThreadPage(h: h, pk: c.pk, chId: ch.id, post: p)));
              },
              onLongPress: () => showComMessageActions(context, h, c, ch, p, onReply: () {}),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    if (p.pin) Padding(padding: const EdgeInsets.only(right: 6), child: Icon(Icons.push_pin, size: 14, color: cs.tertiary)),
                    Expanded(child: Text(p.title.isEmpty ? 'Untitled' : p.title, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700))),
                  ]),
                  if (p.tags.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 6), child: Wrap(spacing: 6, children: [for (final t in p.tags) Chip(visualDensity: VisualDensity.compact, label: Text(t, style: const TextStyle(fontSize: 11)), padding: EdgeInsets.zero)])),
                  Padding(padding: const EdgeInsets.only(top: 6), child: Text(plainPreview(p.text), maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: cs.onSurfaceVariant))),
                  const SizedBox(height: 8),
                  Row(children: [
                    Text('$who · ${_clock(p.ts)}', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11)),
                    const Spacer(),
                    Icon(Icons.chat_bubble_outline, size: 14, color: cs.primary),
                    const SizedBox(width: 4),
                    Text('${p.replies}', style: TextStyle(color: cs.primary, fontSize: 12, fontWeight: FontWeight.w700)),
                  ]),
                ]),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ThreadPage extends StatelessWidget {
  const _ThreadPage({required this.h, required this.pk, required this.chId, required this.post});
  final Hush h;
  final String pk, chId;
  final CMsg post;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: h.com,
      builder: (context, _) {
        final c = h.com.find(pk);
        final ch = c?.chan(chId);
        if (c == null || ch == null || c.phase != 'member') return const Scaffold(body: Center(child: Text('This community is not available right now.')));
        final head = (c.msgs[c.key(ch.id)] ?? const <CMsg>[]).cast<CMsg?>().firstWhere((m) => m!.id == post.id, orElse: () => post)!;
        return Scaffold(
          body: SafeArea(
            child: Column(children: [
              Expanded(
                child: ChannelView(
                  key: ValueKey('${c.pk}/${ch.id}/${post.id}'),
                  h: h,
                  c: c,
                  ch: ch,
                  thread: post.id,
                  threadTitle: head.title,
                ),
              ),
            ]),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------- composer

class ComComposer extends StatefulWidget {
  const ComComposer({super.key, required this.h, required this.c, required this.ch, required this.reply, required this.onClearReply, this.thread});
  final Hush h;
  final Community c;
  final CChan ch;
  final String? thread;
  final CMsg? reply;
  final VoidCallback onClearReply;
  @override
  State<ComComposer> createState() => _ComComposerState();
}

class _ComComposerState extends State<ComComposer> {
  final _ctl = TextEditingController();
  final _focus = FocusNode();
  final _ments = <String, String>{};
  final _dismissed = <String>{};
  Embed? _emb;
  String? _embUrl;
  bool _embBusy = false, _sending = false, _fmt = false, _preview = false;
  Timer? _t;

  Hush get h => widget.h;
  Community get c => widget.c;
  CChan get ch => widget.ch;

  @override
  void initState() {
    super.initState();
    _ctl.addListener(() {
      _t?.cancel();
      _t = Timer(const Duration(milliseconds: 650), _checkEmbed);
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _checkEmbed() async {
    if (!mounted) return;
    final u = Account.linkPreviews && h.socks > 0 && c.canIn(ch, pEmbed) ? Embeds.firstUrl(_ctl.text) : null;
    if (u == null) {
      if (_emb != null || _embUrl != null || _embBusy) {
        setState(() {
          _emb = null;
          _embUrl = null;
          _embBusy = false;
        });
      }
      return;
    }
    if (u == _embUrl || _dismissed.contains(u)) return;
    setState(() {
      _embUrl = u;
      _emb = null;
      _embBusy = true;
    });
    final e = await Embeds.build(h, u);
    if (!mounted || _embUrl != u) return;
    setState(() {
      _emb = e;
      _embBusy = false;
    });
  }

  void _pickMention(({int start, String query}) mq, MentionCand m) {
    final tok = mentionToken(m.name);
    final t = _ctl.text;
    final end = (mq.start + 1 + mq.query.length).clamp(0, t.length);
    _ments[tok] = m.id;
    _ctl.value = TextEditingValue(text: t.replaceRange(mq.start, end, '$tok '), selection: TextSelection.collapsed(offset: mq.start + tok.length + 1));
    _focus.requestFocus();
  }

  Future<void> _send({int? at}) async {
    final raw = _ctl.text;
    if (raw.trim().isEmpty || _sending) return;
    final body = applyMentions(raw, _ments);
    if (body.isEmpty) return;
    setState(() => _sending = true);
    final r = widget.reply;
    final ok = await comDo(context, h, c, {
      'op': 'msg',
      'ch': ch.id,
      'text': body,
      if (widget.thread != null) 'thread': widget.thread,
      if (r != null) 'reply': {'id': r.id, 'who': c.members[r.from]?.shown ?? r.name, 'text': plainPreview(r.text).length > 90 ? plainPreview(r.text).substring(0, 90) : plainPreview(r.text)},
      if (_emb != null) 'embed': _emb!.toJson(),
      if (at != null) 'at': at,
    });
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      if (at != null) _snack(context, 'Scheduled for ${_clock(at)}');
      _ctl.clear();
      _ments.clear();
      _emb = null;
      _embUrl = null;
      widget.onClearReply();
      _focus.requestFocus();
    }
  }

  Future<void> _schedule() async {
    final now = DateTime.now();
    final d = await showDatePicker(context: context, initialDate: now, firstDate: now, lastDate: now.add(const Duration(days: 365)));
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(now.add(const Duration(minutes: 10))));
    if (t == null || !mounted) return;
    final when = DateTime(d.year, d.month, d.day, t.hour, t.minute);
    if (!when.isAfter(now.add(const Duration(seconds: 30)))) {
      _snack(context, 'Pick a time in the future');
      return;
    }
    await _send(at: when.millisecondsSinceEpoch ~/ 1000);
  }

  List<MentionCand> _cands() => [for (final m in c.members.values) if (m.pk != c.myPk) (name: m.shown, id: m.pk.substring(0, 8))];

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (c.timedOut) {
      return _banner(cs, Icons.timer_outlined, 'You are timed out until ${_clock(c.myTimeout)}.');
    }
    if (!c.canIn(ch, pSend)) return _banner(cs, Icons.lock_outline, ch.announce ? 'Only people with permission can post announcements.' : 'You cannot send messages here.');
    final canSched = c.canIn(ch, pSched);
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _ctl,
      builder: (_, v, __) {
        final mq = mentionQuery(v);
        final q = mq?.query.toLowerCase() ?? '';
        final cands = mq == null ? <MentionCand>[] : _cands().where((m) => m.name.toLowerCase().startsWith(q) || mentionToken(m.name).toLowerCase().startsWith('@$q')).take(6).toList();
        final r = widget.reply;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          AnimatedSize(duration: const Duration(milliseconds: 180), curve: Curves.easeOutCubic, child: cands.isEmpty ? const SizedBox(width: double.infinity) : MentionList(items: cands, onPick: (m) => _pickMention(mq!, m))),
          if (r != null) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 6), child: QuoteBlock(who: 'Replying to ${c.members[r.from]?.shown ?? r.name}', text: plainPreview(r.text), ink: cs.primary, onClose: widget.onClearReply)),
          if (_embBusy)
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 6), child: Row(children: [const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)), const SizedBox(width: 10), Text('Making a link preview through Tor…', style: Theme.of(context).textTheme.bodySmall)]))
          else if (_emb != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Align(alignment: Alignment.centerLeft, child: EmbedCard(h: h, embed: _emb!, ink: cs.onSurface, dense: true, onClose: () => setState(() {
                _dismissed.add(_embUrl ?? '');
                _emb = null;
              }))),
            ),
          if (_preview && v.text.trim().isNotEmpty)
            Container(
              width: double.infinity,
              margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              padding: const EdgeInsets.all(12),
              constraints: const BoxConstraints(maxHeight: 200),
              decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
              child: SingleChildScrollView(child: MdText(v.text, style: TextStyle(color: cs.onSurface, height: 1.3), myId: c.myPk.length >= 8 ? c.myPk.substring(0, 8) : '', link: cs.primary)),
            ),
          if (_fmt) FormatBar(ctl: _ctl, preview: _preview, onPreview: () => setState(() => _preview = !_preview)),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              IconButton(tooltip: 'Formatting', icon: Icon(Icons.text_format, color: _fmt ? cs.primary : null), onPressed: () => setState(() {
                _fmt = !_fmt;
                if (!_fmt) _preview = false;
              })),
              Expanded(
                child: Focus(
                  onKeyEvent: (n, e) {
                    if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed && (Platform.isWindows || Platform.isLinux || Platform.isMacOS)) {
                      _send();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: TextField(
                    controller: _ctl,
                    focusNode: _focus,
                    minLines: 1,
                    maxLines: 6,
                    maxLength: 4000,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: InputDecoration(
                      counterText: '',
                      hintText: widget.thread != null ? 'Reply to the post' : 'Message ${ch.glyph}${ch.name}',
                      filled: true,
                      fillColor: cs.surfaceContainerHigh,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(_r(24)), borderSide: BorderSide.none),
                      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    ),
                  ),
                ),
              ),
              if (canSched) IconButton(tooltip: 'Schedule', icon: const Icon(Icons.schedule_send_outlined), onPressed: _sending ? null : _schedule),
              IconButton.filled(
                tooltip: 'Send',
                onPressed: _sending ? null : _send,
                icon: _sending ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.arrow_upward_rounded),
              ),
            ]),
          ),
        ]);
      },
    );
  }

  Widget _banner(ColorScheme cs, IconData i, String t) => Container(
        width: double.infinity,
        margin: const EdgeInsets.all(10),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(16)),
        child: Row(children: [Icon(i, size: 18, color: cs.onSurfaceVariant), const SizedBox(width: 10), Expanded(child: Text(t, style: TextStyle(color: cs.onSurfaceVariant)))]),
      );
}
