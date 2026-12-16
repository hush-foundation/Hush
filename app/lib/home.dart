import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'account.dart';
import 'auth.dart';
import 'core.dart';
import 'commands.dart';
import 'embed.dart';
import 'markdown.dart';
import 'msg_ui.dart';
import 'reply.dart';
import 'group_ui.dart';
import 'guard.dart';
import 'look.dart';
import 'devices.dart';
import 'gif.dart';
import 'media_view.dart';
import 'notif_page.dart';
import 'notify.dart';
import 'people.dart';
import 'presence.dart';
import 'profile.dart';
import 'settings.dart';
import 'shell.dart';
import 'skin.dart';
import 'themes_page.dart';
import 'community_ui.dart';
import 'updater.dart';
import 'wallpaper.dart';
import 'theme.dart';
import 'widgets.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.firstRun = false});
  final bool firstRun;
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final Hush h = Account.session!;
  late int _tab = Skin.startIndex();

  bool _restartShown = false;

  void _watchRestart() {
    if (h.restart && !_restartShown && mounted) {
      _restartShown = true;
      restartDialog(context, h);
    }
  }

  @override
  void dispose() {
    h.removeListener(_watchRestart);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    Notify.init();
    h.addListener(_watchRestart);
    if (widget.firstRun) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage(welcome: true)));
        if (mounted) await batteryPrompt(context);
      });
    } else {
      // people who signed in before this existed are asked once, too
      Future<void>.delayed(const Duration(seconds: 3), () {
        if (mounted) batteryPrompt(context);
      });
    }
    ensureName(context, h);
    // look for a new version a few seconds after start, once Tor has had time to come up
    Future<void>.delayed(const Duration(seconds: 4), () {
      if (mounted) Updater.checkAndPrompt(context, h);
    });
  }

  Widget _page(bool wide) {
    final tabs = Skin.tabs();
    if (_tab >= tabs.length) _tab = 0;
    final w = switch (tabs[_tab].id) {
      'friends' => FriendsTab(h: h, wide: wide),
      'you' => MeTab(h: h),
      _ => ChatList(h: h, wide: wide),
    };
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 280),
      switchInCurve: Curves.easeOutCubic,
      transitionBuilder: (child, a) => FadeTransition(
        opacity: a,
        child: SlideTransition(position: Tween<Offset>(begin: const Offset(0, .03), end: Offset.zero).animate(a), child: child),
      ),
      child: KeyedSubtree(key: ValueKey(_tab), child: w),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([h, Account.look]),
      builder: (context, _) => LayoutBuilder(builder: (context, c) {
        final nav = Skin.navStyle; // 0 by screen size, 1 bottom bar, 2 side rail
        final wide = c.maxWidth >= 840;
        final huge = c.maxWidth >= 1200 && Skin.sidePanel;
        final tabs = Skin.tabs();
        final unreadAll = h.chats.fold<int>(0, (a, x) => a + x.unread);
        Widget badge(TabDef t, bool sel) {
          final n = t.id == 'chats' ? unreadAll : (t.id == 'friends' ? h.requests.length : 0);
          return Badge(isLabelVisible: n > 0, label: Text('$n'), child: Icon(sel ? t.selected : t.icon));
        }
        if (!wide && nav == 2) {
          // side rail on a narrow screen: the page takes the rest
          return Scaffold(
            body: Stack(children: [
              const HushBackdrop(),
              SafeArea(child: Row(children: [SideRail(h: h, index: _tab.clamp(0, tabs.length - 1), onSelect: (i) => setState(() => _tab = i)), Expanded(child: _page(false))])),
            ]),
          );
        }
        if (!wide || nav == 1) {
          if (wide) {
            // bottom bar on a wide screen: list and chat side by side above it
            return Scaffold(
              body: Stack(children: [
                const HushBackdrop(),
                SafeArea(
                  bottom: false,
                  child: Row(children: [
                    SizedBox(width: Skin.sideWidth, child: _page(true)),
                    VerticalDivider(width: 1, color: cs.outlineVariant.withOpacity(.5)),
                    Expanded(child: ChatView(h: h, wide: true)),
                    if (huge) ...[VerticalDivider(width: 1, color: cs.outlineVariant.withOpacity(.5)), SizedBox(width: 320, child: ProfilePanel(h: h))],
                  ]),
                ),
              ]),
              bottomNavigationBar: NavigationBar(
                selectedIndex: _tab.clamp(0, tabs.length - 1),
                onDestinationSelected: (i) => setState(() => _tab = i),
                destinations: [for (final t in tabs) NavigationDestination(icon: badge(t, false), selectedIcon: badge(t, true), label: t.label)],
              ),
            );
          }
          final unread = h.chats.fold<int>(0, (a, x) => a + x.unread);
          return Scaffold(
            body: Stack(children: [const HushBackdrop(), SafeArea(bottom: false, child: _page(false))]),
            bottomNavigationBar: DecoratedBox(
              decoration: BoxDecoration(border: Border(top: BorderSide(color: cs.primary.withOpacity(.14))), boxShadow: glow(cs.primary, blur: 22, a: .06)),
              child: GlassBox(radius: 0, child: NavigationBar(
                backgroundColor: Skin.color('cBar')?.withOpacity(Skin.barAlpha) ?? cs.surfaceContainer.withOpacity(.96),
                indicatorColor: cs.primaryContainer,
                selectedIndex: _tab.clamp(0, tabs.length - 1),
                onDestinationSelected: (i) => setState(() => _tab = i),
                destinations: [for (final t in tabs) NavigationDestination(icon: badge(t, false), selectedIcon: badge(t, true), label: t.label)],
              )),
            ),
          );
        }
        return Scaffold(
          body: Stack(children: [
            const HushBackdrop(),
            SafeArea(
              child: Row(children: [
                SideRail(h: h, index: _tab.clamp(0, tabs.length - 1), onSelect: (i) => setState(() => _tab = i)),
                VerticalDivider(width: 1, color: cs.outlineVariant.withOpacity(.5)),
                SizedBox(width: Skin.sideWidth, child: _page(true)),
                VerticalDivider(width: 1, color: cs.outlineVariant.withOpacity(.5)),
                Expanded(child: ChatView(h: h, wide: true)),
                if (huge) ...[
                  VerticalDivider(width: 1, color: cs.outlineVariant.withOpacity(.5)),
                  SizedBox(width: 320, child: ProfilePanel(h: h)),
                ],
              ]),
            ),
          ]),
        );
      }),
    );
  }
}

// ------------------------------------------------------------------ list

class ChatList extends StatefulWidget {
  const ChatList({super.key, required this.h, required this.wide});
  final Hush h;
  final bool wide;
  @override
  State<ChatList> createState() => _ChatListState();
}

class _ChatListState extends State<ChatList> {
  String _q = '';
  Hush get h => widget.h;
  bool get wide => widget.wide;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final q = _q.trim().toLowerCase();
    bool hit(Chat c) => q.isEmpty || c.name.toLowerCase().contains(q);
    Widget section(String label, String kind) {
      final items = h.chats.where((c) => c.kind == kind && hit(c)).toList();
      if (items.isEmpty) return const SizedBox.shrink();
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 4), child: Text(label.toUpperCase(), style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 1.2, fontWeight: FontWeight.w700))),
        for (final c in items) _tile(context, c),
      ]);
    }

    final none = h.chats.where((c) => !c.isHome).isEmpty;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 6, 4),
        child: Row(children: [
          InkWell(
            customBorder: const CircleBorder(),
            onTap: () => showProfile(context, h),
            child: ProfAvatar(name: h.me.name.isEmpty ? 'Me' : h.me.name, prof: h.me, size: 40),
          ),
          const SizedBox(width: 12),
          Flexible(child: Text(Skin.appName, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: 1))),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(color: cs.primary.withOpacity(.14), borderRadius: BorderRadius.circular(20), border: Border.all(color: cs.primary.withOpacity(.4)), boxShadow: glow(cs.primary, blur: 10, a: .2)),
            child: Text('BETA 0.7.0', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700, letterSpacing: .8, fontSize: 9)),
          ),
          const Spacer(),
          IconButton(
            tooltip: Account.lockEnabled ? 'Lock' : 'Set up app lock',
            icon: Icon(Account.lockEnabled ? Icons.lock_outline : Icons.lock_open_outlined),
            onPressed: () => Account.lockEnabled ? Account.lockNow() : Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SettingsPage())),
          ),
          IconButton.filledTonal(tooltip: 'New', icon: const Icon(Icons.add), onPressed: () => showActions(context, h, wide: wide)),
        ]),
      ),
      Expanded(
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          if (q.isEmpty && Skin.showStatus) Reveal(child: StatusCard(h: h, wide: wide)),
          if (q.isEmpty && Skin.showStrip) OnlineStrip(h: h, wide: wide),
          if (q.isEmpty) CommunitySection(h: h),
          if (h.requests.isNotEmpty && q.isEmpty) ...[
            Padding(padding: const EdgeInsets.fromLTRB(20, 12, 20, 4), child: Text('FRIEND REQUESTS', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.primary, letterSpacing: 1.2, fontWeight: FontWeight.w700))),
            for (final r in h.requests)
              ListTile(
                leading: ProfAvatar(name: r.prof.name.isEmpty ? '?' : r.prof.name, prof: r.prof, size: 44),
                title: Text(r.prof.name.isEmpty ? 'New friend' : r.prof.name),
                subtitle: const Text('Tap to see their profile'),
                trailing: Icon(Icons.chevron_right, color: cs.primary),
                onTap: () => showRequest(context, h, r),
              ),
          ],
          if (!none && Skin.showSearch)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 4),
              child: TextField(
                onChanged: (v) => setState(() => _q = v),
                decoration: InputDecoration(hintText: 'Search chats', prefixIcon: const Icon(Icons.search), isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(24), borderSide: BorderSide.none)),
              ),
            ),
          for (final c in h.chats.where((c) => c.isHome && q.isEmpty)) _tile(context, c),
          section('Direct messages', 'dm'),
          section('Groups', 'group'),
          section('Channels', 'chan'),
          if (none) EmptyChats(h: h, wide: wide),
        ]),
      ),
    ]);
  }

  Widget _tile(BuildContext context, Chat c) {
    final cs = Theme.of(context).colorScheme;
    final sel = wide && h.cur == c.i;
    final contact = c.kind == 'dm' ? h.contactByPk(c.pk) : null;
    final prof = contact?.prof;
    final col = c.isHome ? cs.primary : (prof?.accent ?? nickColor(c.name, cs));
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(18), boxShadow: sel ? glow(cs.primary, blur: 18, a: .16) : null),
        child: ListTile(
          selected: sel,
          selectedTileColor: cs.secondaryContainer,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          onTap: () => openChat(context, h, c.i, wide: wide),
          onLongPress: c.isHome ? null : () => showMuteSheet(context, h, c),
          leading: c.kind == 'group'
              ? GroupAvatar(color: c.gcolor, icon: c.gicon, pic: c.gpic, size: 44)
              : ProfAvatar(
                  name: c.name,
                  prof: prof,
                  size: 44,
                  online: c.kind == 'dm' ? c.online : null,
                  icon: c.isHome ? Icons.wb_sunny_outlined : (c.kind == 'chan' ? Icons.tag : null),
                ),
          title: c.kind == 'dm' && prof != null && (prof.fx != 0 || prof.font != 0 || prof.color != 0)
              ? FxText(c.name, prof: prof, fallbackColor: col, style: TextStyle(fontWeight: c.unread > 0 ? FontWeight.w700 : FontWeight.w500, fontSize: 16))
              : Text(c.isHome ? 'Hush' : c.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: c.unread > 0 ? FontWeight.w700 : FontWeight.w500)),
          subtitle: c.kind == 'dm' && c.online && c.pres != null && c.last.isEmpty
              ? Align(alignment: Alignment.centerLeft, child: PresencePill(c.pres, dense: true))
              : (c.last.isEmpty ? null : Text(c.last, maxLines: 1, overflow: TextOverflow.ellipsis)),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (c.muted) Padding(padding: const EdgeInsets.only(right: 6), child: Icon(Icons.notifications_off_outlined, size: 16, color: cs.onSurfaceVariant)),
            if (c.unread > 0) Badge(backgroundColor: c.muted ? cs.outline : null, label: Text('${c.unread > 99 ? '99+' : c.unread}')),
          ]),
        ),
      ),
    );
  }
}

/// Select a chat and, on a phone, slide it open.
void openChat(BuildContext context, Hush h, int i, {required bool wide}) {
  h.select(i);
  if (!wide) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(h: h)));
}

// ------------------------------------------------------------------ chat

class ChatPage extends StatelessWidget {
  const ChatPage({super.key, required this.h});
  final Hush h;
  @override
  Widget build(BuildContext context) => Scaffold(body: Stack(children: [const HushBackdrop(), SafeArea(child: ChatView(h: h, wide: false))]));
}

class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.h, required this.wide});
  final Hush h;
  final bool wide;
  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  final _ctl = TextEditingController();
  final _focus = FocusNode();
  int _sel = 0;
  bool _hidePal = false;
  String _lastText = '';

  // reply, link card, mentions and the writer
  Line? _replyTo;
  Embed? _emb;
  String? _embUrl;
  bool _embBusy = false, _fmt = false, _preview = false;
  final _embDismissed = <String>{};
  final _ments = <String, String>{};
  Timer? _embT;

  Hush get h => widget.h;

  @override
  void initState() {
    super.initState();
    _ctl.addListener(() {
      if (_ctl.text == _lastText) return;
      _lastText = _ctl.text;
      _sel = 0;
      _hidePal = false;
      _embT?.cancel();
      _embT = Timer(const Duration(milliseconds: 650), _checkEmbed);
    });
  }

  /// Look for a link in what you are typing and build its card through Tor.
  Future<void> _checkEmbed() async {
    if (!mounted) return;
    final u = Account.linkPreviews && h.socks > 0 ? Embeds.firstUrl(_ctl.text) : null;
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
    if (u == _embUrl || _embDismissed.contains(u)) return;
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

  String _snippet(Line m) {
    if (m.file != null) return '📎 ${m.file!.name}';
    final p = parseMsg(m.text);
    final b = p.body.replaceAllMapped(mentionPattern, (x) => '@${x[1]}').replaceAll(RegExp(r'\s+'), ' ').trim();
    return b.isEmpty && p.embed != null ? p.embed!.title : b;
  }

  void _pickMention(({int start, String query}) mq, MentionCand c) {
    final tok = mentionToken(c.name);
    final t = _ctl.text;
    final end = (mq.start + 1 + mq.query.length).clamp(0, t.length);
    _ments[tok] = c.id;
    _ctl.value = TextEditingValue(text: t.replaceRange(mq.start, end, '$tok '), selection: TextSelection.collapsed(offset: mq.start + tok.length + 1));
    _focus.requestFocus();
  }

  /// Commands to offer right now, or null when the popup is closed.
  List<Cmd>? get _cmds {
    if (_hidePal || h.chats.isEmpty) return null;
    final chat = h.chats[h.cur.clamp(0, h.chats.length - 1)];
    return matchCommands(_ctl.text, chat.kind);
  }

  void _pickCmd(Cmd c) {
    _ctl.clear();
    _focus.requestFocus();
    final chat = h.chats[h.cur.clamp(0, h.chats.length - 1)];
    final contact = chat.kind == 'dm' ? h.contactByPk(chat.pk) : null;
    switch (c.id) {
      case 'file':
        _attach();
      case 'timer':
        _timerSheet(chat);
      case 'connect':
        h.submit('/dm ${chat.name}');
      case 'profile':
        if (contact != null) showProfile(context, h, contact: contact, online: chat.online);
      case 'invite_group':
        _invite(context);
      case 'passcode':
        h.submit('/passcode');
      case 'my_invite':
        showInvite(context, h);
      case 'add_friend':
        showActions(context, h, wide: widget.wide);
      case 'edit_profile':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileEditor(h: h)));
      case 'themes':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ThemesPage()));
      case 'customize':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LookPage()));
      case 'schedule':
        scheduleMessage(context, h);
      case 'group_info':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupPage(h: h)));
      case 'wallpaper':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => WallpaperPage(scope: _wallKey(chat), title: 'Wallpaper for this chat')));
      case 'person':
        showPersonActions(context, h, pk: chat.pk, name: chat.name, friend: true);
      case 'leave':
        final g = h.group;
        if (g != null) leaveGroupFlow(context, h, g);
    }
  }

  /// Key a chat's own wallpaper is saved under.
  String _wallKey(Chat c) {
    if (c.kind == 'dm' && c.pk.isNotEmpty) return c.pk;
    if (c.kind == 'group' && h.group != null) return h.group!.gid;
    return c.name.replaceAll(RegExp(r'[^A-Za-z0-9]'), '_');
  }

  void _moreAction(String a, Chat chat) {
    switch (a) {
      case 'ginfo':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupPage(h: h)));
      case 'sched':
        scheduleMessage(context, h, initial: _ctl.text.trim());
      case 'wall':
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => WallpaperPage(scope: _wallKey(chat), title: 'Wallpaper for this chat')));
      case 'person':
        showPersonActions(context, h, pk: chat.pk, name: chat.name, friend: true);
      case 'leave':
        final g = h.group;
        if (g != null) leaveGroupFlow(context, h, g);
    }
  }

  void _timerSheet(Chat chat) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.fromLTRB(20, 4, 20, 8), child: Align(alignment: Alignment.centerLeft, child: Text('Disappearing messages', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16)))),
          for (final t in _ttls)
            ListTile(
              leading: Icon(chat.ttl == t.$1 ? Icons.radio_button_checked : Icons.radio_button_off),
              title: Text(t.$2),
              onTap: () {
                Navigator.pop(ctx);
                h.setTtl(chat.i, t.$1);
              },
            ),
        ]),
      ),
    );
  }

  void _send() {
    final t = _ctl.text.trim();
    if (t.isEmpty) return;
    final r = _replyTo;
    // the text always starts with the invisible message header, so a leading "/" is plain text, never a command
    h.submit(encodeMsg(t, replyWho: r == null ? null : _whoLabel(r), replyText: r == null ? null : _snippet(r), embed: _embBusy ? null : _emb, mentions: _ments));
    _ctl.clear();
    setState(() {
      _replyTo = null;
      _emb = null;
      _embUrl = null;
      _embBusy = false;
      _preview = false;
      _ments.clear();
    });
    _focus.requestFocus();
  }

  Future<void> _attach() async {
    final r = await Account.away(() => FilePicker.pickFiles());
    if (r.isEmpty) return;
    final path = r.single.path;
    if (path != null) h.submit('/send $path');
  }

  @override
  void dispose() {
    ScreenGuard.release(this);
    _embT?.cancel();
    _ctl.dispose();
    _focus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([h, Account.look, Walls.rev]),
      builder: (context, _) {
        final cs = Theme.of(context).colorScheme;
        final chat = h.chats.isEmpty ? null : h.chats[h.cur.clamp(0, h.chats.length - 1)];
        if (chat == null) return const SizedBox();
        final g = chat.kind == 'group' ? h.group : null;
        final shots = g?.shots == true;
        WidgetsBinding.instance.addPostFrameCallback((_) => ScreenGuard.want(this, shots));
        final mine = g?.members.where((m) => m.pk == h.myId).toList();
        final mutedUntil = (mine != null && mine.isNotEmpty && mine.first.timedOut) ? mine.first.muted : 0;
        final wall = Walls.chat(_wallKey(chat));
        return ShotShield(on: shots, child: Stack(children: [
          if (wall.active) Positioned.fill(child: WallpaperLayer(wall)),
          Column(children: [
          _bar(context, chat, cs),
          if (!chat.isHome) PinBar(h: h, chat: chat),
          Expanded(child: _messages(context, chat)),
          if (!chat.isHome)
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _ctl,
              builder: (_, __, ___) {
                final list = _cmds;
                return AnimatedSwitcher(
                  duration: const Duration(milliseconds: 200),
                  reverseDuration: const Duration(milliseconds: 140),
                  transitionBuilder: (child, a) => FadeTransition(opacity: a, child: child),
                  child: list == null
                      ? const SizedBox.shrink(key: ValueKey('nopal'))
                      : CommandPalette(key: const ValueKey('pal'), items: list, selected: _sel.clamp(0, list.length - 1), onPick: _pickCmd, hint: Account.desktop),
                );
              },
            ),
          if (!chat.isHome && h.standby) _standbyBar(context, cs),
          if (!chat.isHome && !h.standby && mutedUntil > 0) _timedOut(context, mutedUntil, cs),
          if (!chat.isHome && !h.standby && mutedUntil == 0) _above(context, chat, cs),
          if (!chat.isHome && !h.standby && mutedUntil == 0) _composer(context, chat, cs),
        ]),
        ]));
      },
    );
  }

  Widget _standbyBar(BuildContext context, ColorScheme cs) => Container(
        margin: const EdgeInsets.fromLTRB(10, 4, 10, 10),
        padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
        decoration: BoxDecoration(color: cs.tertiaryContainer, borderRadius: BorderRadius.circular(18)),
        child: Row(children: [
          Icon(Icons.pause_circle_outline, color: cs.onTertiaryContainer),
          const SizedBox(width: 10),
          Expanded(child: Text('Standby: this device mirrors your main device.', style: TextStyle(color: cs.onTertiaryContainer))),
          FilledButton.tonal(onPressed: () => h.takeover(), child: const Text('Make main')),
        ]),
      );

  Widget _timedOut(BuildContext context, int until, ColorScheme cs) {
    final d = DateTime.fromMillisecondsSinceEpoch(until * 1000);
    final t = '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: cs.errorContainer, borderRadius: BorderRadius.circular(18)),
      child: Row(children: [Icon(Icons.timer_off_outlined, color: cs.onErrorContainer), const SizedBox(width: 10), Expanded(child: Text('An admin timed you out. You can write again at $t (${d.day}/${d.month}).', style: TextStyle(color: cs.onErrorContainer)))]),
    );
  }

  static const _ttls = [(0, 'Keep forever'), (3600, '1 hour'), (86400, '1 day'), (604800, '7 days'), (2592000, '30 days')];

  Widget _bar(BuildContext context, Chat chat, ColorScheme cs) {
    final contact = chat.kind == 'dm' ? h.contactByPk(chat.pk) : null;
    final gi = chat.kind == 'group' ? h.group : null;
    final act = presenceLine(chat.pres);
    final sub = chat.kind == 'dm' ? (chat.online ? '${act.isEmpty ? 'online' : act} · end-to-end encrypted' : 'offline') : (chat.isHome ? 'status & invites' : (gi != null ? '${gi.members.length} members · end-to-end encrypted${gi.shots ? ' · screenshots blocked' : ''}' : 'end-to-end encrypted'));
    final subtitle = chat.ttl > 0 ? '$sub · disappearing' : sub;
    final accent = contact?.prof.accent ?? (chat.kind == 'group' && chat.gcolor != 0 ? Color(chat.gcolor) : cs.primary);
    return GlassBox(radius: 0, child: Stack(children: [
      Positioned.fill(
        child: ClipRect(
          child: Stack(fit: StackFit.expand, children: [
            ColoredBox(color: cs.surfaceContainer),
            DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(colors: [accent.withOpacity(.16), accent.withOpacity(0)]))),
            if (contact?.prof.bn != null) Opacity(opacity: .28, child: MemImage(contact!.prof.bn!, cacheWidth: 900)),
            DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.centerLeft, end: Alignment.centerRight, colors: [cs.surfaceContainer.withOpacity(.85), cs.surfaceContainer.withOpacity(.35)]))),
          ]),
        ),
      ),
      Positioned(left: 0, right: 0, bottom: 0, child: Container(height: 1, decoration: BoxDecoration(gradient: LinearGradient(colors: [accent.withOpacity(.0), accent.withOpacity(.45), accent.withOpacity(.0)]), boxShadow: glow(accent, blur: 8, a: .25)))),
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 6, 4, 7),
        child: Row(children: [
          if (!widget.wide) IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.of(context).maybePop()),
          if (widget.wide) const SizedBox(width: 12),
          Expanded(
            child: InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: contact != null ? () => showProfile(context, h, contact: contact, online: chat.online) : (chat.kind == 'group' ? () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => GroupPage(h: h))) : null),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 2, horizontal: 4),
                child: Row(children: [
                  chat.kind == 'group'
                      ? GroupAvatar(color: chat.gcolor, icon: chat.gicon, pic: chat.gpic, size: 38)
                      : ProfAvatar(name: chat.name, prof: contact?.prof, size: 38, online: chat.kind == 'dm' ? chat.online : null, icon: chat.isHome ? Icons.wb_sunny_outlined : (chat.kind == 'chan' ? Icons.tag : null)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      FxText(chat.isHome ? 'Hush' : chat.name, prof: contact?.prof, animate: true, fallbackColor: cs.onSurface, style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      Text(subtitle, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant), maxLines: 1, overflow: TextOverflow.ellipsis),
                    ]),
                  ),
                ]),
              ),
            ),
          ),
          if (chat.kind == 'dm' && !chat.online) TextButton(onPressed: () => h.submit('/dm ${chat.name}'), child: const Text('Connect')),
          if (chat.kind == 'group') IconButton(tooltip: 'Invite', icon: const Icon(Icons.person_add_alt_1_outlined), onPressed: () => _invite(context)),
          if (chat.kind == 'chan') IconButton(tooltip: 'Show passcode', icon: const Icon(Icons.vpn_key_outlined), onPressed: () => h.submit('/passcode')),
          if (!chat.isHome) IconButton(tooltip: chat.muted ? muteLabel(chat.mute) : 'Mute notifications', icon: Icon(chat.muted ? Icons.notifications_off : Icons.notifications_none_outlined, color: chat.muted ? cs.primary : null), onPressed: () => showMuteSheet(context, h, chat)),
          if (!chat.isHome)
            PopupMenuButton<int>(
              tooltip: 'Disappearing messages',
              icon: Icon(chat.ttl > 0 ? Icons.timer : Icons.timer_outlined, color: chat.ttl > 0 ? cs.primary : null),
              onSelected: (s) => h.setTtl(chat.i, s),
              itemBuilder: (_) => [for (final t in _ttls) CheckedPopupMenuItem(value: t.$1, checked: chat.ttl == t.$1, child: Text(t.$2))],
            ),
          if (!chat.isHome)
            PopupMenuButton<String>(
              tooltip: 'More',
              onSelected: (a) => _moreAction(a, chat),
              itemBuilder: (_) => [
                if (chat.kind == 'group') const PopupMenuItem(value: 'ginfo', child: ListTile(leading: Icon(Icons.info_outline), title: Text('Group info'), contentPadding: EdgeInsets.zero)),
                if (chat.kind == 'group') const PopupMenuItem(value: 'sched', child: ListTile(leading: Icon(Icons.schedule_send_outlined), title: Text('Schedule a message'), contentPadding: EdgeInsets.zero)),
                if (chat.kind == 'dm') const PopupMenuItem(value: 'person', child: ListTile(leading: Icon(Icons.shield_outlined), title: Text('Block, ignore, unfriend'), contentPadding: EdgeInsets.zero)),
                const PopupMenuItem(value: 'wall', child: ListTile(leading: Icon(Icons.wallpaper_outlined), title: Text('Chat wallpaper'), contentPadding: EdgeInsets.zero)),
                if (chat.kind == 'group') const PopupMenuItem(value: 'leave', child: ListTile(leading: Icon(Icons.exit_to_app), title: Text('Leave group'), contentPadding: EdgeInsets.zero)),
              ],
            ),
          IconButton(tooltip: 'My invite', icon: const Icon(Icons.qr_code_2), onPressed: () => showInvite(context, h)),
        ]),
      ),
    ]));
  }

  Future<void> _invite(BuildContext context) async {
    final name = await pickContact(context, h);
    if (name != null) h.submit('/group invite $name');
  }

  Widget _messages(BuildContext context, Chat chat) {
    final cs = Theme.of(context).colorScheme;
    final ls = h.lines;
    if (ls.isEmpty && !chat.isHome) return _empty(context, chat, cs);
    return Column(children: [
      if (chat.isHome) _welcome(context, cs),
      Expanded(
        child: ListView.builder(
          reverse: true,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
          itemCount: ls.length,
          itemBuilder: (_, i) {
            final idx = ls.length - 1 - i;
            final m = ls[idx];
            final prev = idx > 0 ? ls[idx - 1] : null;
            final grouped = prev != null && !prev.sys && !m.sys && prev.who == m.who && m.ts - prev.ts < 120;
            var w = m.sys ? _sys(context, m, cs) : _bubble(context, m, grouped, cs, chat);
            if (prev == null || _day(prev.ts) != _day(m.ts)) {
              w = Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [_dayChip(context, m.ts, cs), w]);
            }
            // only the newest message animates in; older ones are drawn plainly while scrolling
            return i == 0 ? Reveal(key: ValueKey('${m.ts}${m.who}${m.text.length}$idx'), dy: 10, child: w) : w;
          },
        ),
      ),
    ]);
  }

  int _day(int ts) => (ts + h.tz * 60) ~/ 86400;

  Widget _dayChip(BuildContext context, int ts, ColorScheme cs) {
    final today = _day(DateTime.now().millisecondsSinceEpoch ~/ 1000);
    final d = _day(ts);
    const mon = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final dt = DateTime.fromMillisecondsSinceEpoch((ts + h.tz * 60) * 1000, isUtc: true);
    final label = d == today ? 'Today' : (d == today - 1 ? 'Yesterday' : '${dt.day} ${mon[dt.month - 1]}${dt.year == DateTime.now().year ? '' : ' ${dt.year}'}');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(children: [
        Expanded(child: Divider(color: cs.outlineVariant.withOpacity(.5), indent: 12, endIndent: 10)),
        Text(label, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant, letterSpacing: 1)),
        Expanded(child: Divider(color: cs.outlineVariant.withOpacity(.5), indent: 10, endIndent: 12)),
      ]),
    );
  }

  Widget _empty(BuildContext context, Chat chat, ColorScheme cs) {
    final dm = chat.kind == 'dm';
    final contact = dm ? h.contactByPk(chat.pk) : null;
    return Center(
      child: Reveal(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ProfAvatar(name: chat.name, prof: contact?.prof, size: 84, icon: dm ? null : (chat.kind == 'chan' ? Icons.tag : Icons.groups_2_outlined)),
            const SizedBox(height: 18),
            Text(dm ? 'Say hi to ${chat.name}' : 'Nothing here yet', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Text(
              dm && !chat.online ? 'They are offline. Tap Connect, and messages go through once you are both online.' : 'Messages are end-to-end encrypted and travel over Tor. Type / for quick actions.',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _welcome(BuildContext context, ColorScheme cs) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: Reveal(
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('Start talking', style: Theme.of(context).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              Text('Exchange invites with a friend, add each other, then open a chat. Nothing passes through a server.', style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant)),
              const SizedBox(height: 14),
              Wrap(spacing: 8, runSpacing: 8, children: [
                FilledButton.icon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => showInvite(context, h), icon: const Icon(Icons.qr_code_2), label: const Text('My invite')),
                FilledButton.tonalIcon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => showActions(context, h, wide: widget.wide), icon: const Icon(Icons.add), label: const Text('New chat')),
                FilledButton.tonalIcon(style: FilledButton.styleFrom(minimumSize: const Size(0, 44)), onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ProfileEditor(h: h))), icon: const Icon(Icons.brush_outlined), label: const Text('Make it yours')),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  String _time(int ts) {
    final d = DateTime.fromMillisecondsSinceEpoch((ts + h.tz * 60) * 1000, isUtc: true);
    return '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  Widget _sys(BuildContext context, Line m, ColorScheme cs) {
    final get = RegExp(r'/get (\d+)').firstMatch(m.text);
    final join = RegExp(r'/gjoin (\d+)').firstMatch(m.text);
    final text = m.text.replaceAll(RegExp(r'\s*—?\s*/(get|gjoin) \d+'), '');
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Center(
        child: Container(
          constraints: const BoxConstraints(maxWidth: 520),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            SelectableText(m.rep > 0 ? '$text  ×${m.rep + 1}' : text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            if (get != null) Padding(padding: const EdgeInsets.only(top: 6), child: FilledButton.tonalIcon(style: FilledButton.styleFrom(minimumSize: const Size(0, 38)), onPressed: () => h.submit('/get ${get.group(1)}'), icon: const Icon(Icons.download), label: const Text('Download'))),
            if (join != null) Padding(padding: const EdgeInsets.only(top: 6), child: FilledButton.tonalIcon(style: FilledButton.styleFrom(minimumSize: const Size(0, 38)), onPressed: () => h.submit('/gjoin ${join.group(1)}'), icon: const Icon(Icons.login), label: const Text('Join group'))),
          ]),
        ),
      ),
    );
  }

  Widget _bubble(BuildContext context, Line m, bool grouped, ColorScheme cs, Chat chat) {
    final me = m.who == 'you';
    final contact = me ? null : h.contactByName(m.who);
    final prof = me ? h.me : contact?.prof;
    final nick = me ? cs.primary : (prof?.accent ?? nickColor(m.who, cs));
    final br = bubbleRadius();
    final r = Radius.circular(br), s = Radius.circular(br < 5 ? br : 5);
    final mineCol = Account.myBubble == 0 ? null : Color(Account.myBubble);
    final inCol = Skin.bubbleIn;
    final bg = me ? (mineCol ?? cs.primaryContainer) : (inCol ?? cs.surfaceContainerHigh);
    final autoFg = me ? (mineCol == null ? cs.onPrimaryContainer : (ThemeData.estimateBrightnessForColor(mineCol) == Brightness.dark ? Colors.white : Colors.black87)) : (inCol == null ? cs.onSurface : (ThemeData.estimateBrightnessForColor(inCol) == Brightness.dark ? Colors.white : Colors.black87));
    final fg = (me ? Skin.bubbleOutText : Skin.bubbleInText) ?? autoFg;
    final pm = m.del ? const MsgText('') : parseMsg(m.text);
    final media = !m.del && m.file != null && m.file!.viewable;
    final mentioned = !me && !m.del && mentionsMe(m.text, h.myId);
    final wall = Walls.scope(me ? 'bm' : 'bi');
    final radius = BorderRadius.only(topLeft: r, topRight: r, bottomLeft: me ? r : (grouped ? r : s), bottomRight: me ? (grouped ? r : s) : r);
    final base = TextStyle(color: fg, height: 1.3);
    final Widget rawContent = Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (!me && !grouped) Padding(padding: media ? const EdgeInsets.fromLTRB(8, 2, 8, 4) : EdgeInsets.zero, child: FxText(m.who, prof: prof, fallbackColor: nick, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13))),
      if (m.del)
        Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.block, size: 15, color: fg.withOpacity(.55)), const SizedBox(width: 6), Text('This message was deleted', style: base.copyWith(fontStyle: FontStyle.italic, color: fg.withOpacity(.6)))])
      else ...[
        if (pm.fwd != null) Padding(padding: const EdgeInsets.only(bottom: 4), child: Row(mainAxisSize: MainAxisSize.min, children: [Icon(Icons.forward, size: 14, color: fg.withOpacity(.6)), const SizedBox(width: 4), Flexible(child: Text('Forwarded from ${pm.fwd}', maxLines: 1, overflow: TextOverflow.ellipsis, style: base.copyWith(fontSize: 12, fontStyle: FontStyle.italic, color: fg.withOpacity(.65))))])),
        if (pm.isReply) Padding(padding: const EdgeInsets.only(bottom: 6), child: QuoteBlock(who: pm.quoteWho ?? '', text: pm.quote ?? '', ink: fg)),
        if (media) ChatMedia(m.file!, ink: fg) else if (pm.body.isNotEmpty) MdText(pm.body, style: base, myId: h.myId, link: me ? fg : cs.primary),
        if (pm.embed != null) Padding(padding: const EdgeInsets.only(top: 6), child: EmbedCard(h: h, embed: pm.embed!, ink: fg)),
      ],
      if (Account.showTimes || m.pin)
        Align(
          alignment: Alignment.centerRight,
          child: Padding(
            padding: media ? const EdgeInsets.fromLTRB(8, 4, 8, 2) : const EdgeInsets.only(top: 2),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              if (m.pin) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.push_pin, size: 11, color: fg.withOpacity(.6))),
              if (Account.showTimes) Text(_time(m.ts), style: TextStyle(fontSize: 10, color: (me ? fg : cs.onSurfaceVariant).withOpacity(0.7))),
            ]),
          ),
        ),
    ]);
    // The time row is right-aligned, which would stretch every bubble to full width. Sizing the text bubble to its
    // longest line keeps short messages short. Pictures and link cards are wide by nature and stay as they are.
    final Widget content = (!media && pm.embed == null && !m.del) ? IntrinsicWidth(child: rawContent) : rawContent;
    final pad = media ? const EdgeInsets.fromLTRB(6, 6, 6, 6) : const EdgeInsets.fromLTRB(14, 8, 14, 8);
    final bubble = ClipRRect(
      borderRadius: radius,
      child: Stack(children: [
        if (wall.active && !m.del) Positioned.fill(child: Opacity(opacity: Skin.bubbleWallAlpha, child: WallpaperLayer(wall, cacheWidth: 700))),
        Container(
          constraints: const BoxConstraints(maxWidth: 520),
          padding: pad,
          decoration: BoxDecoration(
            color: wall.active && !m.del ? bg.withOpacity(.35) : bg,
            borderRadius: radius,
            border: mentioned ? Border.all(color: cs.primary, width: 1.6) : (Skin.bubbleBorder ? Border.all(color: fg.withOpacity(.25)) : null),
            boxShadow: mentioned ? glow(cs.primary, blur: 16, a: .35) : (me ? glow(mineCol ?? cs.primary, blur: 14, a: .10) : null),
          ),
          child: content,
        ),
      ]),
    );
    final showAv = !me && (chat.kind != 'dm' || Skin.avatarsInDm);
    final gap = grouped ? 2.0 : 6.0 + 4 * Skin.msgGap;
    final hasActions = !m.sys;
    return Align(
      alignment: me ? Alignment.centerRight : Alignment.centerLeft,
      child: Padding(
        padding: EdgeInsets.only(top: gap, left: me ? 48 : 0, right: me ? 0 : 48),
        child: Row(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
          if (showAv) Padding(padding: const EdgeInsets.only(right: 8), child: grouped ? const SizedBox(width: 28) : ProfAvatar(name: m.who, prof: prof, size: 28)),
          Flexible(
            child: GestureDetector(
              behavior: HitTestBehavior.deferToChild,
              onLongPress: hasActions ? () => _actions(context, chat, m) : null,
              onSecondaryTap: hasActions ? () => _actions(context, chat, m) : null,
              onHorizontalDragEnd: hasActions && !m.del ? (d) {
                if ((d.primaryVelocity ?? 0).abs() > 500) _startReply(m);
              } : null,
              child: bubble,
            ),
          ),
        ]),
      ),
    );
  }

  void _actions(BuildContext context, Chat chat, Line m) {
    HapticFeedback.selectionClick();
    showMessageActions(context, h, chat, m, onReply: () => _startReply(m));
  }

  void _startReply(Line m) {
    if (m.del || m.sys) return;
    setState(() => _replyTo = m);
    _focus.requestFocus();
  }

  String _whoLabel(Line m) => m.who == 'you' ? (h.me.name.isEmpty ? 'You' : h.me.name) : m.who;

  /// Everything that sits above the message box: mention list, reply, link card, preview and the format bar.
  Widget _above(BuildContext context, Chat chat, ColorScheme cs) {
    return ValueListenableBuilder<TextEditingValue>(
      valueListenable: _ctl,
      builder: (_, v, __) {
        final mq = mentionQuery(v);
        final q = mq?.query.toLowerCase() ?? '';
        final cands = mq == null ? <MentionCand>[] : mentionCandidates(h, chat).where((c) => c.name.toLowerCase().startsWith(q) || mentionToken(c.name).toLowerCase().startsWith('@$q')).take(6).toList();
        final reply = _replyTo;
        return Column(mainAxisSize: MainAxisSize.min, children: [
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            child: cands.isEmpty ? const SizedBox(width: double.infinity) : MentionList(items: cands, onPick: (c) => _pickMention(mq!, c)),
          ),
          if (reply != null) Padding(padding: const EdgeInsets.fromLTRB(12, 0, 12, 6), child: QuoteBlock(who: 'Replying to ${_whoLabel(reply)}', text: _snippet(reply), ink: cs.primary, onClose: () => setState(() => _replyTo = null))),
          if (_embBusy)
            Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 6), child: Row(children: [const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)), const SizedBox(width: 10), Text('Making a link preview through Tor…', style: Theme.of(context).textTheme.bodySmall)]))
          else if (_emb != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 6),
              child: Align(alignment: Alignment.centerLeft, child: EmbedCard(h: h, embed: _emb!, ink: cs.onSurface, dense: true, onClose: () => setState(() {
                _embDismissed.add(_embUrl ?? '');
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
              child: SingleChildScrollView(child: MdText(v.text, style: TextStyle(color: cs.onSurface, height: 1.3), myId: h.myId, link: cs.primary)),
            ),
          if (_fmt) FormatBar(ctl: _ctl, preview: _preview, onPreview: () => setState(() => _preview = !_preview)),
        ]);
      },
    );
  }

  Widget _composer(BuildContext context, Chat chat, ColorScheme cs) {
    final tools = <(IconData, String, VoidCallback)>[
      if (Skin.btnAttach) (Icons.attach_file, 'Picture, video, sound or file', _attach),
      if (Skin.btnGif) (Icons.gif_box_outlined, 'GIF', () => showGifTray(context, h)),
      if (Skin.btnWriter)
        (Icons.text_format, _fmt ? 'Hide formatting bar' : 'Formatting', () => setState(() {
              _fmt = !_fmt;
              if (!_fmt) _preview = false;
            })),
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
        Expanded(
          child: Container(
            decoration: BoxDecoration(color: cs.surfaceContainerHigh.withOpacity(.94), borderRadius: BorderRadius.circular(26), border: Border.all(color: cs.outlineVariant.withOpacity(.3))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              if (tools.length == 1)
                IconButton(tooltip: tools.first.$2, onPressed: tools.first.$3, icon: Icon(tools.first.$1))
              else if (tools.length > 1)
                PopupMenuButton<int>(
                  tooltip: 'Add',
                  icon: Icon(Icons.add_circle_outline, color: cs.primary),
                  onSelected: (i) => tools[i].$3(),
                  itemBuilder: (_) => [for (var i = 0; i < tools.length; i++) PopupMenuItem(value: i, child: Row(children: [Icon(tools[i].$1, size: 20), const SizedBox(width: 12), Text(tools[i].$2)]))],
                )
              else
                const SizedBox(width: 12),
        Expanded(
          child: Focus(
            onKeyEvent: (_, e) {
              final list = _cmds;
              if (list != null && e is KeyDownEvent) {
                final k = e.logicalKey;
                if (k == LogicalKeyboardKey.arrowDown) {
                  setState(() => _sel = (_sel + 1) % list.length);
                  return KeyEventResult.handled;
                }
                if (k == LogicalKeyboardKey.arrowUp) {
                  setState(() => _sel = (_sel - 1 + list.length) % list.length);
                  return KeyEventResult.handled;
                }
                if (k == LogicalKeyboardKey.tab || (k == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed)) {
                  _pickCmd(list[_sel.clamp(0, list.length - 1)]);
                  return KeyEventResult.handled;
                }
                if (k == LogicalKeyboardKey.escape) {
                  setState(() => _hidePal = true);
                  return KeyEventResult.handled;
                }
              }
              if (e is KeyDownEvent && (HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed)) {
                if (FormatBar(ctl: _ctl, preview: _preview, onPreview: () {}).shortcut(e.logicalKey)) return KeyEventResult.handled;
              }
              if (e is KeyDownEvent && e.logicalKey == LogicalKeyboardKey.enter && !HardwareKeyboard.instance.isShiftPressed && Account.desktop && Account.enterSends) {
                _send();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: TextField(
              controller: _ctl,
              focusNode: _focus,
              minLines: 1,
              maxLines: 5,
              textInputAction: TextInputAction.newline,
              textCapitalization: TextCapitalization.sentences,
              style: const TextStyle(fontSize: 15),
              decoration: InputDecoration(
                isDense: true,
                filled: false,
                hintText: 'Message ${chat.name}',
                hintMaxLines: 1,
                hintStyle: TextStyle(color: cs.onSurfaceVariant.withOpacity(.7), overflow: TextOverflow.ellipsis),
                border: InputBorder.none,
                enabledBorder: InputBorder.none,
                focusedBorder: InputBorder.none,
                contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
              ),
            ),
          ),
        ),
            ]),
          ),
        ),
        const SizedBox(width: 6),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _ctl,
          builder: (_, v, __) {
            final on = v.text.trim().isNotEmpty;
            return AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              decoration: BoxDecoration(shape: BoxShape.circle, boxShadow: on ? glow(cs.primary, blur: 18, a: .45) : null),
              child: GestureDetector(
                onLongPress: on && chat.kind == 'group' ? () => scheduleMessage(context, h, initial: _ctl.text.trim()) : null,
                child: AnimatedScale(scale: on ? 1 : .92, duration: const Duration(milliseconds: 180), child: IconButton.filled(tooltip: chat.kind == 'group' ? 'Send (hold to schedule)' : 'Send', onPressed: on ? _send : null, icon: const Icon(Icons.send_rounded))),
              ),
            );
          },
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ dialogs

/// [paste]: index of a field that gets a paste button.
/// Everyone needs a name. Accounts made before names were required (or restored from a backup) are asked once.
Future<void> ensureName(BuildContext context, Hush h) async {
  await Future<void>.delayed(const Duration(milliseconds: 1600));
  while (context.mounted && !Account.isDecoy && h.me.name.trim().isEmpty) {
    final ctl = TextEditingController();
    final r = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('Choose your name'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            const Text('This is what your friends see. You can change it any time.'),
            const SizedBox(height: 12),
            TextField(controller: ctl, autofocus: true, maxLength: 32, textCapitalization: TextCapitalization.words, decoration: const InputDecoration(labelText: 'Your name'), onSubmitted: (v) => Navigator.pop(ctx, v.trim())),
          ]),
          actions: [FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(80, 44)), onPressed: () => Navigator.pop(ctx, ctl.text.trim()), child: const Text('Continue'))],
        ),
      ),
    );
    ctl.dispose();
    if (r != null && r.isNotEmpty) {
      h.saveProfile(name: r);
      await Future<void>.delayed(const Duration(milliseconds: 600));
    }
  }
}

Future<List<String>?> askFields(BuildContext context, String title, List<String> labels, {String ok = 'OK', String? note, int? paste, bool obscure = false, List<String>? initial}) {
  final ctls = [for (var i = 0; i < labels.length; i++) TextEditingController(text: initial != null && i < initial.length ? initial[i] : '')];
  return showDialog<List<String>>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (note != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(note, style: Theme.of(ctx).textTheme.bodySmall)),
            for (var i = 0; i < labels.length; i++)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: TextField(
                  controller: ctls[i],
                  autofocus: i == 0,
                  obscureText: obscure,
                  decoration: InputDecoration(
                    labelText: labels[i],
                    suffixIcon: paste == i
                        ? IconButton(
                            tooltip: 'Paste',
                            icon: const Icon(Icons.content_paste),
                            onPressed: () async {
                              final d = await Clipboard.getData(Clipboard.kTextPlain);
                              if (d?.text != null) ctls[i].text = d!.text!.trim();
                            },
                          )
                        : null,
                  ),
                ),
              ),
          ]),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(80, 44)), onPressed: () => Navigator.pop(ctx, [for (final c in ctls) c.text.trim()]), child: Text(ok)),
      ],
    ),
  );
}

Future<String?> pickContact(BuildContext context, Hush h) {
  if (h.contacts.isEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Add a contact first')));
    return Future.value();
  }
  return showModalBottomSheet<String>(
    context: context,
    builder: (ctx) => SafeArea(
      child: ListView(shrinkWrap: true, children: [
        for (final c in h.contacts) ListTile(leading: ProfAvatar(name: c.name, prof: c.prof, size: 40), title: Text(c.name), subtitle: Text(c.fp), onTap: () => Navigator.pop(ctx, c.name)),
      ]),
    ),
  );
}


void showActions(BuildContext context, Hush h, {required bool wide}) {
  void snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  void open() {
    if (!wide) Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatPage(h: h)));
  }

  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) {
      Widget item(IconData i, String t, String s, Future<void> Function() f) => ListTile(
            leading: CircleAvatar(backgroundColor: Theme.of(ctx).colorScheme.primaryContainer, child: Icon(i, color: Theme.of(ctx).colorScheme.onPrimaryContainer)),
            title: Text(t),
            subtitle: Text(s),
            onTap: () async {
              Navigator.pop(ctx);
              await f();
            },
          );
      return SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          item(Icons.person_add_alt, 'Add friend', 'Paste an invite, preview their profile', () async {
            final r = await askFields(context, 'Add friend', ['Invite'], ok: 'Add', paste: 0, note: 'Paste the invite your friend shared. You will see their profile before sending a request.');
            if (r == null || r[0].trim().isEmpty) return;
            final inv = parseInvite(r[0]);
            if (inv == null) return snack('That is not a Hush invite. It should look like a long code, optionally followed by @address:port.');
            final id = inv.substring(0, 64);
            if (id == h.myId) return snack('That is your own invite.');
            final have = h.contactByPk(id);
            if (have == null) {
              h.submit('/add f${id.substring(0, 6)} $inv');
            }
            await Future<void>.delayed(const Duration(milliseconds: 250));
            if (!context.mounted) return;
            showProfile(context, h, pk: id, onMessage: () {
              final c = h.contactByPk(id);
              if (c != null) h.submit('/dm ${c.name}');
              open();
            });
          }),
          item(Icons.public, 'Join a community', 'Paste a community invite (runs on its own server)', () => joinCommunity(context, h)),
          item(Icons.chat_bubble_outline, 'Direct message', 'Open a chat with a contact', () async {
            final n = await pickContact(context, h);
            if (n != null) {
              h.submit('/dm $n');
              open();
            }
          }),
          item(Icons.groups_2_outlined, 'New group', 'Mesh (no middleman) or star (one hub)', () async {
            final r = await askFields(context, 'New group', ['Group name', 'Type "star" for hub mode (blank = mesh)'], ok: 'Create');
            if (r != null && r[0].isNotEmpty) {
              h.submit('/group new ${r[0].replaceAll(' ', '_')}${r[1].toLowerCase() == 'star' ? ' star' : ''}');
              open();
            }
          }),
          item(Icons.dns_outlined, 'Add server', 'Connect to your own blind relay', () async {
            final r = await askFields(context, 'Add server', ['Name', 'Invite (relayID@host:7447)'], ok: 'Add', paste: 1);
            if (r != null && r[0].isNotEmpty && r[1].isNotEmpty) h.submit('/server add ${r[0]} ${r[1]}');
          }),
          item(Icons.tag, 'Join channel', 'Leave passcode blank to create one', () async {
            final r = await askFields(context, 'Join channel', ['Server name', 'Channel', 'Passcode (optional)'], ok: 'Join');
            if (r != null && r[0].isNotEmpty && r[1].isNotEmpty) {
              h.submit('/join ${r[0]} ${r[1]} ${r[2]}'.trim());
              open();
            }
          }),
        ]),
      );
    },
  );
}

void showInvite(BuildContext context, Hush h) {
  final cs = Theme.of(context).colorScheme;
  showDialog<void>(
    context: context,
    builder: (ctx) => ListenableBuilder(listenable: h, builder: (_, __) {
      final ready = h.addr.isNotEmpty && !h.torFailed;
      return AlertDialog(
      title: const Text('My invite'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (ready) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), boxShadow: glow(cs.primary, blur: 26, a: .25)), child: QrImageView(data: h.invite, size: 200)),
            if (ready) const SizedBox(height: 12),
            if (ready) SelectableText(h.invite, style: const TextStyle(fontFamily: 'monospace', fontSize: 12)),
            if (!ready) Padding(padding: const EdgeInsets.symmetric(vertical: 18), child: h.torFailed ? Icon(Icons.error_outline, size: 44, color: cs.error) : const SizedBox(width: 36, height: 36, child: CircularProgressIndicator(strokeWidth: 3))),
            const SizedBox(height: 10),
            Text('Fingerprint: ${h.fp}', style: TextStyle(color: cs.primary, fontWeight: FontWeight.w600)),
            if (!ready) Padding(padding: const EdgeInsets.only(top: 10), child: Text(h.torFailed ? 'Tor could not start: ${h.torWhy}' : Account.host ? 'Getting your private address through Tor. This takes up to a minute the first time. Your invite appears here by itself. Do not share it before then: without the address nobody can reach you.' : 'Your address is off, so friends cannot reach you. Turn on "Receive connections via my onion address" in Settings → Network, then sign in again.', style: TextStyle(color: cs.onSurfaceVariant, fontSize: 12))),
          ]),
        ),
      ),
      actions: [
        if (h.torFailed) TextButton(onPressed: h.retryTor, child: const Text('Try again')),
        TextButton(onPressed: ready ? () => Clipboard.setData(ClipboardData(text: h.invite)).then((_) => ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text('Invite copied')))) : null, child: const Text('Copy')),
        FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(80, 44)), onPressed: () => Navigator.pop(ctx), child: const Text('Done')),
      ],
    );
    }),
  );
}

void signOut(BuildContext context) {
  Account.signOut();
  Navigator.of(context).pushAndRemoveUntil(MaterialPageRoute(builder: (_) => const AuthPage()), (_) => false);
}
