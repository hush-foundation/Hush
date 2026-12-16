import 'dart:math';

import 'package:flutter/material.dart';

import 'community.dart';
import 'community_ui.dart';
import 'core.dart';
import 'home.dart';
import 'people.dart';
import 'profile.dart' show pColors;
import 'reply.dart' show cleanText;
import 'widgets.dart';

String _id(String p) => '$p${Random.secure().nextInt(1 << 30).toRadixString(36)}';
String _t(String s, int n) {
  final c = cleanText(s).replaceAll('\n', ' ').trim();
  return c.length > n ? c.substring(0, n) : c;
}

Color _c(int v) => Color(v).withAlpha(255);

class _Tab {
  const _Tab(this.title, this.icon, this.build);
  final String title;
  final IconData icon;
  final Widget Function(Community c) build;
}

/// Everything the people who run a community can change. Each tab only shows with the right permission,
/// and the server checks every change again.
class CommunitySettings extends StatefulWidget {
  const CommunitySettings({super.key, required this.h, required this.pk});
  final Hush h;
  final String pk;
  @override
  State<CommunitySettings> createState() => _CommunitySettingsState();
}

class _CommunitySettingsState extends State<CommunitySettings> with TickerProviderStateMixin {
  TabController? _tc;
  int _n = 0;
  Hush get h => widget.h;

  @override
  void dispose() {
    _tc?.dispose();
    super.dispose();
  }

  List<_Tab> _tabs(Community c) => [
        if (c.can(pCommunity)) _Tab('Overview', Icons.dashboard_outlined, (c) => _Overview(h: h, c: c)),
        if (c.can(pChannels)) _Tab('Channels', Icons.tag, (c) => _Channels(h: h, c: c)),
        if (c.can(pRoles)) _Tab('Roles', Icons.shield_outlined, (c) => _Roles(h: h, c: c)),
        if (c.can(pCommunity)) _Tab('Questions', Icons.quiz_outlined, (c) => _Questions(h: h, c: c)),
        if (c.can(pApprove)) _Tab('Requests', Icons.how_to_reg_outlined, (c) => _Requests(h: h, c: c)),
        if (c.can(pBan)) _Tab('Bans', Icons.gavel, (c) => _Bans(h: h, c: c)),
        if (c.can(pSched) || c.can(pManageMsg)) _Tab('Scheduled', Icons.schedule_send_outlined, (c) => _Sched(h: h, c: c)),
      ];

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: h.com,
      builder: (context, _) {
        final c = h.com.find(widget.pk);
        if (c == null || c.phase != 'member') return Scaffold(appBar: AppBar(title: const Text('Settings')), body: const Center(child: Text('This community is not available right now.')));
        final tabs = _tabs(c);
        if (tabs.isEmpty) return Scaffold(appBar: AppBar(title: const Text('Settings')), body: const Center(child: Text('You have nothing to manage here.')));
        if (_tc == null || _n != tabs.length) {
          _tc?.dispose();
          _tc = TabController(length: tabs.length, vsync: this);
          _n = tabs.length;
        }
        return Scaffold(
          appBar: AppBar(
            title: Text('${c.name} settings'),
            bottom: TabBar(controller: _tc, isScrollable: true, tabAlignment: TabAlignment.start, tabs: [for (final t in tabs) Tab(icon: Icon(t.icon, size: 18), text: t.title)]),
          ),
          body: TabBarView(controller: _tc, children: [for (final t in tabs) t.build(c)]),
        );
      },
    );
  }
}

Widget _section(BuildContext context, String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 18, 4, 6), child: Text(t.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.primary, letterSpacing: 1.2, fontWeight: FontWeight.w700)));

Widget _swatches(int value, ValueChanged<int> on) => Wrap(spacing: 8, runSpacing: 8, children: [
      for (final col in [0, ...pColors])
        GestureDetector(
          onTap: () => on(col),
          child: Container(
            width: 34,
            height: 34,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: col == 0 ? null : _c(col), shape: BoxShape.circle, border: Border.all(color: value == col ? Colors.white : Colors.white24, width: value == col ? 3 : 1)),
            child: col == 0 ? const Icon(Icons.format_color_reset, size: 16) : null,
          ),
        ),
    ]);

// ---------------------------------------------------------------- overview

class _Overview extends StatefulWidget {
  const _Overview({required this.h, required this.c});
  final Hush h;
  final Community c;
  @override
  State<_Overview> createState() => _OverviewState();
}

class _OverviewState extends State<_Overview> {
  late final _name = TextEditingController(text: widget.c.name);
  late final _about = TextEditingController(text: widget.c.about);
  late final _rules = TextEditingController(text: widget.c.rules);
  late final _icon = TextEditingController(text: widget.c.icon);
  late int _color = widget.c.color;
  late String _mode = widget.c.joinMode;
  late bool _shots = widget.c.shots;
  bool _busy = false;

  Future<void> _save() async {
    setState(() => _busy = true);
    final ok = await comDo(context, widget.h, widget.c, {
      'op': 'community_set',
      'name': _t(_name.text, 32),
      'about': _t(_about.text, 500),
      'rules': cleanText(_rules.text).trim().length > 1500 ? cleanText(_rules.text).trim().substring(0, 1500) : cleanText(_rules.text).trim(),
      'icon': String.fromCharCodes(_icon.text.trim().runes.take(2)),
      'color': _color,
      'shots': _shots,
      'join': {'mode': _mode, 'questions': [for (final q in widget.c.joinQ) q.toJson()]},
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved')));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListView(padding: const EdgeInsets.all(16), children: [
      TextField(controller: _name, maxLength: 32, decoration: const InputDecoration(labelText: 'Name')),
      TextField(controller: _about, maxLength: 500, minLines: 2, maxLines: 5, decoration: const InputDecoration(labelText: 'About')),
      TextField(controller: _rules, maxLength: 1500, minLines: 3, maxLines: 8, decoration: const InputDecoration(labelText: 'Rules')),
      TextField(controller: _icon, decoration: const InputDecoration(labelText: 'Icon (one emoji or letter)')),
      _section(context, 'Colour'),
      _swatches(_color, (v) => setState(() => _color = v)),
      _section(context, 'How people join'),
      SegmentedButton<String>(
        segments: const [ButtonSegment(value: 'open', label: Text('Open')), ButtonSegment(value: 'questions', label: Text('Questions')), ButtonSegment(value: 'approval', label: Text('Approval'))],
        selected: {_mode},
        onSelectionChanged: (s) => setState(() => _mode = s.first),
      ),
      Padding(padding: const EdgeInsets.only(top: 6), child: Text(switch (_mode) { 'open' => 'Anyone with the invite joins at once.', 'questions' => 'People answer your questions first (set them in Questions).', _ => 'People answer your questions and wait until someone with permission approves them.' }, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12))),
      _section(context, 'Privacy'),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('Block screenshots'),
        subtitle: const Text('Asks every member\'s app to stop screenshots and recording while this community is open. Works on Android and Windows. A modified app can ignore it.'),
        value: _shots,
        onChanged: (v) => setState(() => _shots = v),
      ),
      const SizedBox(height: 16),
      FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)), onPressed: _busy ? null : _save, icon: const Icon(Icons.check), label: const Text('Save')),
    ]);
  }
}

// ---------------------------------------------------------------- channels

class _Channels extends StatelessWidget {
  const _Channels({required this.h, required this.c});
  final Hush h;
  final Community c;

  Map<String, Object?> _doc(CChan x, {int? pos, String? cat, bool clearCat = false}) => {
        'op': 'channel_set',
        'id': x.id,
        'name': x.name,
        'type': x.type,
        'cat': clearCat ? null : (cat ?? x.cat),
        'topic': x.topic,
        'slow': x.slow,
        'readonly': x.readonly,
        'pos': pos ?? x.pos,
      };

  Future<void> _edit(BuildContext context, {CChan? x}) async {
    final name = TextEditingController(text: x?.name ?? ''), topic = TextEditingController(text: x?.topic ?? ''), slow = TextEditingController(text: '${x?.slow ?? 0}');
    var type = x?.type ?? 'text';
    String? cat = x?.cat;
    var ro = x?.readonly ?? false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(x == null ? 'New channel' : 'Edit channel'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(controller: name, maxLength: 32, decoration: const InputDecoration(labelText: 'Name')),
                DropdownButtonFormField<String>(value: type, decoration: const InputDecoration(labelText: 'Type'), items: const [DropdownMenuItem(value: 'text', child: Text('# Text')), DropdownMenuItem(value: 'announce', child: Text('📣 Announcements')), DropdownMenuItem(value: 'forum', child: Text('▤ Forum'))], onChanged: (v) => set(() => type = v ?? 'text')),
                DropdownButtonFormField<String?>(value: c.cats.any((k) => k.id == cat) ? cat : null, decoration: const InputDecoration(labelText: 'Category'), items: [const DropdownMenuItem(value: null, child: Text('None')), for (final k in c.cats) DropdownMenuItem(value: k.id, child: Text(k.name))], onChanged: (v) => set(() => cat = v)),
                TextField(controller: topic, maxLength: 200, decoration: const InputDecoration(labelText: 'Topic')),
                TextField(controller: slow, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Slow mode (seconds, 0 = off)')),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Read only'), value: ro, onChanged: (v) => set(() => ro = v)),
              ]),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save'))],
        ),
      ),
    );
    if (ok != true || !context.mounted || name.text.trim().isEmpty) return;
    await comDo(context, h, c, {
      'op': 'channel_set',
      if (x != null) 'id': x.id,
      'name': _t(name.text, 32),
      'type': type,
      'cat': cat,
      'topic': _t(topic.text, 200),
      'slow': (int.tryParse(slow.text.trim()) ?? 0).clamp(0, 21600),
      'readonly': ro,
      if (x != null) 'pos': x.pos,
    });
  }

  Future<void> _cat(BuildContext context, {CCat? k}) async {
    final r = await askFields(context, k == null ? 'New category' : 'Rename category', ['Name'], ok: 'Save', initial: [k?.name ?? '']);
    if (r == null || r[0].trim().isEmpty || !context.mounted) return;
    await comDo(context, h, c, {'op': 'cat_set', if (k != null) 'id': k.id, 'name': _t(r[0], 32), if (k != null) 'pos': k.pos});
  }

  Future<void> _move(BuildContext context, List<CChan> l, int i, int d) async {
    final j = i + d;
    if (j < 0 || j >= l.length) return;
    final a = l[i], b = l[j];
    final pa = a.pos, pb = b.pos == a.pos ? b.pos + d : b.pos;
    await comDo(context, h, c, _doc(a, pos: pb));
    if (context.mounted) await comDo(context, h, c, _doc(b, pos: pa));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final chans = [...c.channels]..sort((a, b) => a.pos.compareTo(b.pos));
    final cats = [...c.cats]..sort((a, b) => a.pos.compareTo(b.pos));
    Widget tile(List<CChan> group, int i) {
      final x = group[i];
      return ListTile(
        leading: Text(x.glyph, style: TextStyle(fontSize: 18, color: cs.primary, fontWeight: FontWeight.w700)),
        title: Text(x.name),
        subtitle: x.topic.isEmpty ? null : Text(x.topic, maxLines: 1, overflow: TextOverflow.ellipsis),
        onTap: () => _edit(context, x: x),
        trailing: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.keyboard_arrow_up), onPressed: i == 0 ? null : () => _move(context, group, i, -1)),
          IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.keyboard_arrow_down), onPressed: i == group.length - 1 ? null : () => _move(context, group, i, 1)),
          IconButton(
            visualDensity: VisualDensity.compact,
            icon: Icon(Icons.delete_outline, color: cs.error),
            onPressed: () async {
              if (await confirm(context, 'Delete #${x.name}?', 'Its messages are removed for everyone.', ok: 'Delete', danger: true) && context.mounted) await comDo(context, h, c, {'op': 'channel_del', 'id': x.id});
            },
          ),
        ]),
      );
    }

    final loose = [for (final x in chans) if (x.cat == null || !cats.any((k) => k.id == x.cat)) x];
    return ListView(padding: const EdgeInsets.fromLTRB(8, 8, 8, 40), children: [
      Wrap(spacing: 8, children: [
        FilledButton.icon(onPressed: () => _edit(context), icon: const Icon(Icons.add), label: const Text('Channel')),
        OutlinedButton.icon(onPressed: () => _cat(context), icon: const Icon(Icons.create_new_folder_outlined), label: const Text('Category')),
      ]),
      if (loose.isNotEmpty) _section(context, 'No category'),
      for (var i = 0; i < loose.length; i++) tile(loose, i),
      for (final k in cats) ...[
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 18, 4, 0),
          child: Row(children: [
            Expanded(child: Text(k.name.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.primary, letterSpacing: 1.2, fontWeight: FontWeight.w700))),
            IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _cat(context, k: k)),
            IconButton(
              visualDensity: VisualDensity.compact,
              icon: Icon(Icons.delete_outline, size: 18, color: cs.error),
              onPressed: () async {
                if (await confirm(context, 'Delete category ${k.name}?', 'Its channels stay, without a category.', ok: 'Delete', danger: true) && context.mounted) await comDo(context, h, c, {'op': 'cat_del', 'id': k.id});
              },
            ),
          ]),
        ),
        for (var i = 0, g = [for (final x in chans) if (x.cat == k.id) x]; i < g.length; i++) tile(g, i),
      ],
    ]);
  }
}

// ---------------------------------------------------------------- roles

class _Roles extends StatelessWidget {
  const _Roles({required this.h, required this.c});
  final Hush h;
  final Community c;

  Future<void> _edit(BuildContext context, {CRole? r}) async {
    final name = TextEditingController(text: r?.name ?? '');
    var color = r?.color ?? 0;
    var perms = r?.perms ?? (pView | pSend);
    var hoist = r?.hoist ?? false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => AlertDialog(
          title: Text(r == null ? 'New role' : 'Edit role'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TextField(controller: name, maxLength: 32, decoration: const InputDecoration(labelText: 'Name')),
                _swatches(color, (v) => set(() => color = v)),
                SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show separately in the member list'), value: hoist, onChanged: (v) => set(() => hoist = v)),
                for (final p in permNames)
                  // you can only hand out what you hold yourself
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(p.$2),
                    subtitle: Text(p.$3),
                    value: perms & p.$1 != 0,
                    onChanged: c.can(p.$1) ? (v) => set(() => perms = v ? perms | p.$1 : perms & ~p.$1) : null,
                  ),
              ]),
            ),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save'))],
        ),
      ),
    );
    if (ok != true || !context.mounted || name.text.trim().isEmpty) return;
    await comDo(context, h, c, {'op': 'role_set', if (r != null) 'id': r.id, 'name': _t(name.text, 32), 'color': color, 'perms': perms, 'hoist': hoist, if (r != null) 'pos': r.pos});
  }

  Future<void> _move(BuildContext context, List<CRole> l, int i, int d) async {
    final j = i + d;
    if (j < 0 || j >= l.length) return;
    final a = l[i], b = l[j];
    Map<String, Object?> doc(CRole x, int pos) => {'op': 'role_set', 'id': x.id, 'name': x.name, 'color': x.color, 'perms': x.perms, 'hoist': x.hoist, 'pos': pos};
    final pb = b.pos == a.pos ? b.pos - d : b.pos;
    await comDo(context, h, c, doc(a, pb));
    if (context.mounted) await comDo(context, h, c, doc(b, a.pos));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final mine = c.topPos(c.myPk);
    final l = [...c.roles]..sort((a, b) => b.pos.compareTo(a.pos));
    return ListView(padding: const EdgeInsets.fromLTRB(8, 8, 8, 40), children: [
      Align(alignment: Alignment.centerLeft, child: FilledButton.icon(onPressed: () => _edit(context), icon: const Icon(Icons.add), label: const Text('New role'))),
      Padding(padding: const EdgeInsets.fromLTRB(4, 10, 4, 4), child: Text('Higher roles are at the top. You can only change roles below your own.', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12))),
      for (var i = 0; i < l.length; i++)
        ListTile(
          leading: Container(width: 14, height: 14, decoration: BoxDecoration(color: l[i].color == 0 ? cs.outline : _c(l[i].color), shape: BoxShape.circle)),
          title: Text(l[i].name),
          subtitle: Text('${permNames.where((p) => l[i].perms & p.$1 != 0).length} permissions'),
          onTap: c.isOwner || l[i].pos < mine ? () => _edit(context, r: l[i]) : null,
          trailing: c.isOwner || l[i].pos < mine
              ? Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.keyboard_arrow_up), onPressed: i == 0 ? null : () => _move(context, l, i, -1)),
                  IconButton(visualDensity: VisualDensity.compact, icon: const Icon(Icons.keyboard_arrow_down), onPressed: i == l.length - 1 ? null : () => _move(context, l, i, 1)),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: Icon(Icons.delete_outline, color: cs.error),
                    onPressed: () async {
                      if (await confirm(context, 'Delete ${l[i].name}?', 'Everyone loses this role.', ok: 'Delete', danger: true) && context.mounted) await comDo(context, h, c, {'op': 'role_del', 'id': l[i].id});
                    },
                  ),
                ])
              : const Icon(Icons.lock_outline, size: 18),
        ),
    ]);
  }
}

// ---------------------------------------------------------------- questions

class _Questions extends StatefulWidget {
  const _Questions({required this.h, required this.c});
  final Hush h;
  final Community c;
  @override
  State<_Questions> createState() => _QuestionsState();
}

class _QuestionsState extends State<_Questions> {
  late List<CQuestion> _join = [...widget.c.joinQ];
  late List<CQuestion> _post = [...widget.c.postQ];
  bool _busy = false;

  Future<CQuestion?> _edit(BuildContext context, {CQuestion? q}) async {
    final text = TextEditingController(text: q?.text ?? '');
    final opts = TextEditingController(text: q == null ? '' : q.options.map((o) => o.label).join('\n'));
    var kind = q?.kind ?? 'text';
    var req = q?.required ?? false;
    // roles per option label (kept by position)
    final roleFor = <int, List<String>>{for (var i = 0; i < (q?.options.length ?? 0); i++) i: [...q!.options[i].roles]};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final labels = opts.text.split('\n').where((s) => s.trim().isNotEmpty).toList();
          return AlertDialog(
            title: Text(q == null ? 'New question' : 'Edit question'),
            content: SizedBox(
              width: 440,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TextField(controller: text, maxLength: 200, decoration: const InputDecoration(labelText: 'Question')),
                  DropdownButtonFormField<String>(value: kind, decoration: const InputDecoration(labelText: 'Answer type'), items: const [DropdownMenuItem(value: 'text', child: Text('Written answer')), DropdownMenuItem(value: 'choice', child: Text('Pick one')), DropdownMenuItem(value: 'multi', child: Text('Pick several'))], onChanged: (v) => set(() => kind = v ?? 'text')),
                  SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Required'), value: req, onChanged: (v) => set(() => req = v)),
                  if (kind != 'text') ...[
                    TextField(controller: opts, minLines: 3, maxLines: 8, onChanged: (_) => set(() {}), decoration: const InputDecoration(labelText: 'Options, one per line', alignLabelWithHint: true)),
                    if (widget.c.roles.isNotEmpty && labels.isNotEmpty) ...[
                      const Padding(padding: EdgeInsets.only(top: 10), child: Text('Give a role for an option (optional)')),
                      for (var i = 0; i < labels.length; i++)
                        Wrap(crossAxisAlignment: WrapCrossAlignment.center, spacing: 6, children: [
                          Text('${labels[i]}:'),
                          for (final r in widget.c.roles.where((r) => widget.c.isOwner || r.pos < widget.c.topPos(widget.c.myPk)))
                            FilterChip(
                              label: Text(r.name, style: const TextStyle(fontSize: 11)),
                              selected: roleFor[i]?.contains(r.id) ?? false,
                              onSelected: (s) => set(() {
                                final l = roleFor.putIfAbsent(i, () => []);
                                s ? l.add(r.id) : l.remove(r.id);
                              }),
                            ),
                        ]),
                    ],
                  ],
                ]),
              ),
            ),
            actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save'))],
          );
        },
      ),
    );
    if (ok != true || text.text.trim().isEmpty) return null;
    final labels = kind == 'text' ? <String>[] : opts.text.split('\n').map((s) => _t(s, 40)).where((s) => s.isNotEmpty).take(40).toList();
    if (kind != 'text' && labels.length < 2) {
      if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Add at least two options')));
      return null;
    }
    return CQuestion(q?.id ?? _id('q'), _t(text.text, 200), kind, req, [for (var i = 0; i < labels.length; i++) COpt(i < (q?.options.length ?? 0) && q!.options[i].label == labels[i] ? q.options[i].id : _id('o'), labels[i], roleFor[i] ?? const [])]);
  }

  Widget _list(BuildContext context, String title, String note, List<CQuestion> l, void Function(List<CQuestion>) set) {
    final cs = Theme.of(context).colorScheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _section(context, title),
      Text(note, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
      for (var i = 0; i < l.length; i++)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(l[i].text),
          subtitle: Text('${switch (l[i].kind) { 'choice' => 'Pick one', 'multi' => 'Pick several', _ => 'Written answer' }}${l[i].required ? ' · required' : ''}'),
          onTap: () async {
            final r = await _edit(context, q: l[i]);
            if (r != null) setState(() => set([...l]..[i] = r));
          },
          trailing: IconButton(icon: Icon(Icons.delete_outline, color: cs.error), onPressed: () => setState(() => set([...l]..removeAt(i)))),
        ),
      if (l.length < 25)
        TextButton.icon(
          onPressed: () async {
            final r = await _edit(context);
            if (r != null) setState(() => set([...l, r]));
          },
          icon: const Icon(Icons.add),
          label: const Text('Add a question'),
        ),
    ]);
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final c = widget.c;
    final ok = await comDo(context, widget.h, c, {
      'op': 'community_set',
      'join': {'mode': c.joinMode, 'questions': [for (final q in _join) q.toJson()]},
      'post': {'questions': [for (final q in _post) q.toJson()]},
    });
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved')));
  }

  @override
  Widget build(BuildContext context) {
    return ListView(padding: const EdgeInsets.all(16), children: [
      _list(context, 'Before joining', 'Shown to people who want to join. They are used when joining is set to Questions or Approval.', _join, (v) => _join = v),
      _list(context, 'After joining', 'Asked once, right after someone joins. Options can give roles.', _post, (v) => _post = v),
      const SizedBox(height: 18),
      FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)), onPressed: _busy ? null : _save, icon: const Icon(Icons.check), label: const Text('Save questions')),
    ]);
  }
}

// ---------------------------------------------------------------- requests, bans, scheduled

class _Loader extends StatefulWidget {
  const _Loader({required this.h, required this.c, required this.op, required this.builder});
  final Hush h;
  final Community c;
  final String op;
  final Widget Function(BuildContext) builder;
  @override
  State<_Loader> createState() => _LoaderState();
}

class _LoaderState extends State<_Loader> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => widget.h.com.send(widget.c, {'op': widget.op}));
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(onRefresh: () async => widget.h.com.send(widget.c, {'op': widget.op}), child: widget.builder(context));
}

class _Requests extends StatelessWidget {
  const _Requests({required this.h, required this.c});
  final Hush h;
  final Community c;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _Loader(
      h: h,
      c: c,
      op: 'reqs',
      builder: (ctx) => c.reqs.isEmpty
          ? ListView(children: const [Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No one is waiting.')))])
          : ListView(padding: const EdgeInsets.all(12), children: [
              for (final r in c.reqs)
                Card(
                  elevation: 0,
                  color: cs.surfaceContainerHigh,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(r.name, style: Theme.of(context).textTheme.titleMedium),
                      Text('Key ${r.pk.substring(0, 8)}', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 11)),
                      for (final a in r.answers)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text(c.joinQ.cast<CQuestion?>().firstWhere((q) => q!.id == a.$1, orElse: () => null)?.text ?? a.$1, style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12)),
                            Text(_answerText(c, a.$1, a.$2)),
                          ]),
                        ),
                      const SizedBox(height: 10),
                      Row(children: [
                        FilledButton(onPressed: () => comDo(context, h, c, {'op': 'approve', 'pk': r.pk}), child: const Text('Approve')),
                        const SizedBox(width: 8),
                        OutlinedButton(onPressed: () => comDo(context, h, c, {'op': 'deny', 'pk': r.pk}), child: const Text('Deny')),
                      ]),
                    ]),
                  ),
                ),
            ]),
    );
  }
}

/// Answers to choice questions arrive as option ids; show the label.
String _answerText(Community c, String qid, String a) {
  final q = c.joinQ.cast<CQuestion?>().firstWhere((q) => q!.id == qid, orElse: () => null);
  if (q == null || q.kind == 'text') return a;
  final ids = a.replaceAll(RegExp(r'[\[\]"\s]'), '').split(',');
  return ids.map((id) => q.options.cast<COpt?>().firstWhere((o) => o!.id == id, orElse: () => null)?.label ?? id).join(', ');
}

class _Bans extends StatelessWidget {
  const _Bans({required this.h, required this.c});
  final Hush h;
  final Community c;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return _Loader(
      h: h,
      c: c,
      op: 'bans',
      builder: (ctx) => c.bans.isEmpty
          ? ListView(children: const [Padding(padding: EdgeInsets.all(32), child: Center(child: Text('Nobody is banned.')))])
          : ListView(children: [
              for (final b in c.bans)
                ListTile(
                  leading: Icon(Icons.block, color: cs.error),
                  title: Text(b.$2),
                  subtitle: Text(b.$3.isEmpty ? 'Key ${b.$1.substring(0, 8)}' : b.$3),
                  trailing: TextButton(
                    onPressed: () async {
                      if (await comDo(context, h, c, {'op': 'unban', 'pk': b.$1})) h.com.send(c, {'op': 'bans'});
                    },
                    child: const Text('Unban'),
                  ),
                ),
            ]),
    );
  }
}

class _Sched extends StatelessWidget {
  const _Sched({required this.h, required this.c});
  final Hush h;
  final Community c;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    String when(int at) {
      final d = DateTime.fromMillisecondsSinceEpoch(at * 1000);
      String two(int v) => v.toString().padLeft(2, '0');
      return '${d.day}/${d.month}/${d.year} ${two(d.hour)}:${two(d.minute)}';
    }

    return _Loader(
      h: h,
      c: c,
      op: 'sched_list',
      builder: (ctx) => c.sched.isEmpty
          ? ListView(children: const [Padding(padding: EdgeInsets.all(32), child: Center(child: Text('No scheduled messages. Use the clock button next to Send in a channel.', textAlign: TextAlign.center)))])
          : ListView(children: [
              for (final s in c.sched)
                ListTile(
                  leading: Icon(Icons.schedule_send_outlined, color: cs.primary),
                  title: Text(plainOneLine(s.text), maxLines: 2, overflow: TextOverflow.ellipsis),
                  subtitle: Text('${c.chan(s.ch)?.glyph ?? '#'}${c.chan(s.ch)?.name ?? s.ch} · ${when(s.at)}'),
                  trailing: IconButton(
                    icon: Icon(Icons.close, color: cs.error),
                    onPressed: () async {
                      if (await comDo(context, h, c, {'op': 'sched_cancel', 'id': s.id})) h.com.send(c, {'op': 'sched_list'});
                    },
                  ),
                ),
            ]),
    );
  }
}

String plainOneLine(String s) => cleanText(s).replaceAll('\n', ' ');
