import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';

import 'account.dart';
import 'core.dart';
import 'guard.dart';
import 'home.dart';
import 'people.dart';
import 'profile.dart';
import 'shell.dart';
import 'wallpaper.dart';
import 'widgets.dart';

/// Group icons. Index = what is stored in the group. Never reorder, only append.
const gIcons = <IconData>[
  Icons.groups_2_outlined,
  Icons.star_outline,
  Icons.bolt_outlined,
  Icons.favorite_border,
  Icons.rocket_launch_outlined,
  Icons.sports_esports_outlined,
  Icons.music_note_outlined,
  Icons.movie_outlined,
  Icons.school_outlined,
  Icons.work_outline,
  Icons.home_outlined,
  Icons.pets_outlined,
  Icons.local_cafe_outlined,
  Icons.flight_outlined,
  Icons.camera_alt_outlined,
  Icons.code,
  Icons.palette_outlined,
  Icons.fitness_center_outlined,
  Icons.restaurant_outlined,
  Icons.shield_outlined,
  Icons.public,
  Icons.local_fire_department_outlined,
  Icons.eco_outlined,
  Icons.nightlight_outlined,
];

IconData groupIcon(int i) => (i >= 0 && i < gIcons.length) ? gIcons[i] : gIcons[0];

/// The round group picture: its icon on its colour.
class GroupAvatar extends StatelessWidget {
  const GroupAvatar({super.key, required this.color, required this.icon, this.size = 44, this.pic});
  final int color, icon;
  final double size;

  /// Hash of the group picture (still or animated); null shows the icon.
  final String? pic;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = color == 0 ? cs.primary : Color(color);
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(shape: BoxShape.circle, gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c.withOpacity(.35), c.withOpacity(.12)]), border: Border.all(color: c.withOpacity(.5)), boxShadow: glow(c, blur: 12, a: .22)),
      child: pic == null
          ? Icon(groupIcon(icon), color: c, size: size * .5)
          : ClipOval(child: MemImage(pic!, cacheWidth: (size * 2.5).round(), fallback: Icon(groupIcon(icon), color: c, size: size * .5))),
    );
  }
}

String _until(int ts) {
  final d = DateTime.fromMillisecondsSinceEpoch(ts * 1000);
  final two = (int v) => v.toString().padLeft(2, '0');
  return '${two(d.hour)}:${two(d.minute)} on ${d.day}/${d.month}';
}

/// Everything about one group chat: its look, its people, and what you can do about them.
class GroupPage extends StatefulWidget {
  const GroupPage({super.key, required this.h});
  final Hush h;
  @override
  State<GroupPage> createState() => _GroupPageState();
}

class _GroupPageState extends State<GroupPage> {
  Hush get h => widget.h;

  @override
  void dispose() {
    ScreenGuard.release(this);
    super.dispose();
  }

  void _snack(String s) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));

  Future<void> _edit(GroupInfo g) async {
    final r = await askFields(context, 'Edit group', ['Name', 'About'], ok: 'Save', initial: [g.name, g.about]);
    if (r == null) return;
    if (r[0].trim().isNotEmpty && r[0].trim() != g.name) h.groupSet('name', r[0].trim());
    if (r[1].trim() != g.about) h.groupSet('about', r[1].trim());
  }

  Future<void> _pickPic() async {
    final r = await Account.away(() => FilePicker.pickFiles(type: FileType.custom, allowedExtensions: const ['png', 'jpg', 'jpeg', 'gif', 'webp']));
    final path = r.isEmpty ? null : r.single.path;
    if (path == null) return;
    h.groupPic(path);
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    if (mounted && h.mediaErr.isNotEmpty) _snack(h.mediaErr);
  }

  Future<void> _look(GroupInfo g) async {
    var color = g.color, icon = g.icon;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) => SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: ListenableBuilder(listenable: h, builder: (_, __) => GroupAvatar(color: color, icon: icon, pic: h.group?.pic, size: 72))),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                FilledButton.tonalIcon(onPressed: _pickPic, icon: const Icon(Icons.add_photo_alternate_outlined), label: const Text('Group picture')),
                const SizedBox(width: 8),
                TextButton(onPressed: () => h.groupPic(null), child: const Text('Remove')),
              ]),
              const SizedBox(height: 4),
              Center(child: Text('Still or animated (GIF, WebP). Members get it straight from you.', style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant))),
              const SizedBox(height: 16),
              const Text('Colour', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(spacing: 10, runSpacing: 10, children: [
                for (final c in [0, ...pColors])
                  GestureDetector(
                    onTap: () {
                      set(() => color = c);
                      h.groupSet('color', '$c');
                    },
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(shape: BoxShape.circle, color: c == 0 ? Theme.of(ctx).colorScheme.primary : Color(c), border: Border.all(color: color == c ? Theme.of(ctx).colorScheme.onSurface : Colors.transparent, width: 2.5)),
                      child: c == 0 ? Icon(Icons.auto_awesome, size: 16, color: Theme.of(ctx).colorScheme.onPrimary) : null,
                    ),
                  ),
              ]),
              const SizedBox(height: 16),
              const Text('Icon', style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (var i = 0; i < gIcons.length; i++)
                  GestureDetector(
                    onTap: () {
                      set(() => icon = i);
                      h.groupSet('icon', '$i');
                    },
                    child: Container(
                      width: 46,
                      height: 46,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), color: Theme.of(ctx).colorScheme.surfaceContainerHigh, border: Border.all(color: icon == i ? Theme.of(ctx).colorScheme.primary : Colors.transparent, width: 2)),
                      child: Icon(gIcons[i]),
                    ),
                  ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _member(GroupInfo g, GMember m) async {
    final cs = Theme.of(context).colorScheme;
    final mine = h.myId;
    final me = m.pk == mine;
    final canMod = g.amAdmin && !g.legacy && !me && !m.isOwner && (g.amOwner || !m.isAdmin);
    final friend = h.contactByPk(m.pk);
    Widget item(IconData i, String t, VoidCallback f, {bool danger = false}) => ListTile(
          leading: Icon(i, color: danger ? cs.error : null),
          title: Text(t, style: danger ? TextStyle(color: cs.error) : null),
          onTap: () {
            Navigator.pop(context);
            f();
          },
        );
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(leading: ProfAvatar(name: m.name, prof: friend?.prof, size: 44), title: Text(m.name, style: const TextStyle(fontWeight: FontWeight.w700)), subtitle: Text(me ? 'You · ${m.role}' : m.role)),
            const Divider(height: 1),
            if (friend != null && !me) item(Icons.chat_bubble_outline, 'Message', () => openDm(context, h, friend, wide: false)),
            if (!me) item(Icons.notifications_off_outlined, h.ignored.any((p) => p.pk == m.pk) ? 'Stop ignoring' : 'Ignore', () => h.ignored.any((p) => p.pk == m.pk) ? h.unignore(m.pk) : h.ignore(m.pk)),
            if (!me) item(Icons.block, 'Block', () async {
              if (await confirm(context, 'Block ${m.name}?', 'Hush will refuse everything from them, in this group and everywhere else.', ok: 'Block', danger: true)) h.block(m.pk);
            }, danger: true),
            if (g.amOwner && !g.legacy && !me) ...[
              const Divider(height: 1),
              item(m.role == 'admin' ? Icons.remove_moderator_outlined : Icons.add_moderator_outlined, m.role == 'admin' ? 'Remove admin' : 'Make admin', () => h.setAdmin(m.pk, m.role != 'admin')),
              item(Icons.workspace_premium_outlined, 'Make owner', () async {
                if (await confirm(context, 'Give the group to ${m.name}?', 'They become the owner. You stay as an admin. Only the new owner can undo this.', ok: 'Transfer')) h.giveOwner(m.pk);
              }),
            ],
            if (canMod) ...[
              const Divider(height: 1),
              item(m.timedOut ? Icons.volume_up_outlined : Icons.timer_off_outlined, m.timedOut ? 'End timeout' : 'Timeout', () => m.timedOut ? h.timeout(m.pk, 0) : _timeout(m)),
              item(Icons.logout, 'Kick', () async {
                if (await confirm(context, 'Kick ${m.name}?', 'They are removed and the group key is changed. They can be invited again.', ok: 'Kick', danger: true)) h.kick(m.pk);
              }, danger: true),
              item(Icons.gavel, 'Ban', () async {
                if (await confirm(context, 'Ban ${m.name}?', 'They are removed and cannot be invited back until you unban them.', ok: 'Ban', danger: true)) h.ban(m.pk);
              }, danger: true),
            ],
          ]),
        ),
      ),
    );
  }

  Future<void> _timeout(GMember m) async {
    const opts = [(5, '5 minutes'), (60, '1 hour'), (1440, '1 day'), (10080, '1 week')];
    final v = await showModalBottomSheet<int>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Align(alignment: Alignment.centerLeft, child: Text('Timeout ${m.name}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)))),
          for (final o in opts) ListTile(leading: const Icon(Icons.timer_outlined), title: Text(o.$2), onTap: () => Navigator.pop(ctx, o.$1)),
        ]),
      ),
    );
    if (v != null) h.timeout(m.pk, v);
  }

  Future<void> _leave(GroupInfo g) => leaveGroupFlow(context, h, g);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return ListenableBuilder(
      listenable: h,
      builder: (_, __) {
        final g = h.group;
        if (g == null) {
          return Scaffold(appBar: AppBar(title: const Text('Group info')), body: const Center(child: Text('Open a group chat first.')));
        }
        Widget head(String t, {String? trailing}) => Padding(padding: const EdgeInsets.fromLTRB(4, 24, 4, 10), child: Row(children: [Expanded(child: Text(t, style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700))), if (trailing != null) Text(trailing, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant))]));
        final accent = g.color == 0 ? cs.primary : Color(g.color);
        final members = [...g.members]..sort((a, b) => (b.isOwner ? 2 : (b.isAdmin ? 1 : 0)).compareTo(a.isOwner ? 2 : (a.isAdmin ? 1 : 0)));
        return Scaffold(
          appBar: AppBar(title: const Text('Group info')),
          body: Stack(children: [
            const HushBackdrop(),
            Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 40), children: [
                  Reveal(
                    child: Card(
                      child: Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(children: [
                          GroupAvatar(color: g.color, icon: g.icon, pic: g.pic, size: 84),
                          const SizedBox(height: 14),
                          Text(g.name, style: tt.headlineSmall?.copyWith(fontWeight: FontWeight.w700), textAlign: TextAlign.center),
                          if (g.about.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(g.about, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant), textAlign: TextAlign.center)),
                          const SizedBox(height: 6),
                          Text('${g.members.length} ${g.members.length == 1 ? 'member' : 'members'} · you are ${g.legacy ? 'a member' : g.role}', style: tt.bodySmall?.copyWith(color: accent)),
                          if (g.amAdmin && !g.legacy) ...[
                            const SizedBox(height: 14),
                            Wrap(spacing: 8, runSpacing: 8, alignment: WrapAlignment.center, children: [
                              FilledButton.tonalIcon(onPressed: () => _edit(g), icon: const Icon(Icons.edit_outlined), label: const Text('Name and about')),
                              FilledButton.tonalIcon(onPressed: () => _look(g), icon: const Icon(Icons.palette_outlined), label: const Text('Colour and icon')),
                            ]),
                          ],
                        ]),
                      ),
                    ),
                  ),
                  if (g.legacy)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Card(color: cs.secondaryContainer, child: Padding(padding: const EdgeInsets.all(14), child: Text('This group was made before Beta 0.6, so it has no owner and no moderation tools. Make a new group to use them.', style: TextStyle(color: cs.onSecondaryContainer)))),
                    ),
                  head('Members', trailing: '${g.members.length}'),
                  Card(
                    child: Column(children: [
                      for (final m in members)
                        ListTile(
                          leading: ProfAvatar(name: m.name, prof: h.contactByPk(m.pk)?.prof, size: 42, online: m.pk == h.myId ? null : m.online),
                          title: Row(children: [
                            Flexible(child: Text(m.pk == h.myId ? '${m.name} (you)' : m.name, overflow: TextOverflow.ellipsis)),
                            if (m.isOwner) _Badge('Owner', cs.primary, cs.onPrimary) else if (m.role == 'admin') _Badge('Admin', cs.tertiary, cs.onTertiary),
                          ]),
                          subtitle: m.timedOut ? Text('Timed out until ${_until(m.muted)}', style: TextStyle(color: cs.error)) : null,
                          trailing: const Icon(Icons.more_horiz),
                          onTap: () => _member(g, m),
                        ),
                    ]),
                  ),
                  if (g.amAdmin && !g.legacy && g.banned.isNotEmpty) ...[
                    head('Banned'),
                    Card(child: Column(children: [for (final b in g.banned) ListTile(leading: ProfAvatar(name: b.name, size: 38), title: Text(b.name), trailing: TextButton(onPressed: () => h.unban(b.pk), child: const Text('Unban')))])),
                  ],
                  head('Privacy'),
                  Card(
                    child: Column(children: [
                      SwitchListTile(
                        secondary: const Icon(Icons.screenshot_monitor_outlined),
                        title: const Text('Block screenshots'),
                        subtitle: Text(g.amOwner && !g.legacy
                            ? 'Asks every member\'s app to hide this chat from screenshots and screen recording.'
                            : (g.shots ? 'The owner turned this on for everyone.' : 'The owner can turn this on.')),
                        value: g.shots,
                        onChanged: g.amOwner && !g.legacy ? (v) => h.setShots(v) : null,
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                        child: Text(
                          'Works on Android and Windows. Linux has no way to block screenshots. A modified app, or a photo of the screen, cannot be stopped.',
                          style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                        ),
                      ),
                    ]),
                  ),
                  head('Scheduled messages', trailing: h.sched.isEmpty ? null : '${h.sched.length}'),
                  Card(
                    child: Column(children: [
                      for (final s in h.sched)
                        ListTile(
                          leading: const Icon(Icons.schedule_send_outlined),
                          title: Text(s.text, maxLines: 2, overflow: TextOverflow.ellipsis),
                          subtitle: Text('Sends ${_until(s.at)}'),
                          trailing: IconButton(tooltip: 'Cancel', icon: const Icon(Icons.close), onPressed: () => h.unschedule(s.id)),
                        ),
                      ListTile(leading: const Icon(Icons.add), title: const Text('Schedule a message'), onTap: () => scheduleMessage(context, h)),
                    ]),
                  ),
                  head('Chat'),
                  Card(
                    child: Column(children: [
                      ListTile(leading: const Icon(Icons.wallpaper_outlined), title: const Text('Chat wallpaper'), trailing: const Icon(Icons.chevron_right), onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => WallpaperPage(scope: g.gid, title: 'Wallpaper for this group')))),
                      ListTile(leading: Icon(Icons.exit_to_app, color: cs.error), title: Text('Leave group', style: TextStyle(color: cs.error)), onTap: () => _leave(g)),
                    ]),
                  ),
                ]),
              ),
            ),
          ]),
        );
      },
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge(this.text, this.bg, this.fg);
  final String text;
  final Color bg, fg;
  @override
  Widget build(BuildContext context) => Container(
        margin: const EdgeInsets.only(left: 8),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(color: bg.withOpacity(.9), borderRadius: BorderRadius.circular(8)),
        child: Text(text, style: TextStyle(color: fg, fontSize: 10, fontWeight: FontWeight.w700)),
      );
}

/// Ask, explain what is needed, then leave. The owner must hand the group over first.
Future<void> leaveGroupFlow(BuildContext context, Hush h, GroupInfo g) async {
  final others = g.members.where((m) => m.pk != h.myId).length;
  if (g.amOwner && !g.legacy && others > 0) {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Hand the group over first'),
        content: const Text('You own this group. Open Group info, tap a member and choose "Make owner". Then you can leave.'),
        actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('OK'))],
      ),
    );
    return;
  }
  if (!await confirm(context, 'Leave “${g.name}”?', others == 0 ? 'You are the last one here, so the group is deleted from this device.' : 'You will stop receiving messages. You need a new invite to come back.', ok: 'Leave', danger: true)) return;
  h.leaveGroup();
  if (context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
}

/// Pick a time and write a message to send later. Only for group chats.
Future<void> scheduleMessage(BuildContext context, Hush h, {String initial = ''}) async {
  final ctl = TextEditingController(text: initial);
  var when = DateTime.now().add(const Duration(hours: 1));
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, set) => AlertDialog(
        title: const Text('Schedule a message'),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          TextField(controller: ctl, minLines: 2, maxLines: 5, maxLength: 4000, autofocus: true, decoration: const InputDecoration(labelText: 'Message')),
          const SizedBox(height: 8),
          Wrap(spacing: 8, children: [
            OutlinedButton.icon(
              icon: const Icon(Icons.event_outlined),
              label: Text('${when.day}/${when.month}/${when.year}'),
              onPressed: () async {
                final d = await showDatePicker(context: ctx, initialDate: when, firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));
                if (d != null) set(() => when = DateTime(d.year, d.month, d.day, when.hour, when.minute));
              },
            ),
            OutlinedButton.icon(
              icon: const Icon(Icons.schedule),
              label: Text('${when.hour.toString().padLeft(2, '0')}:${when.minute.toString().padLeft(2, '0')}'),
              onPressed: () async {
                final t = await showTimePicker(context: ctx, initialTime: TimeOfDay.fromDateTime(when));
                if (t != null) set(() => when = DateTime(when.year, when.month, when.day, t.hour, t.minute));
              },
            ),
          ]),
          const SizedBox(height: 8),
          const Text('Hush sends it while the app is running at that time. If it is closed, it goes out when you next open it.', style: TextStyle(fontSize: 12)),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(minimumSize: const Size(80, 44)), onPressed: () => Navigator.pop(ctx, true), child: const Text('Schedule')),
        ],
      ),
    ),
  );
  final text = ctl.text.trim();
  ctl.dispose();
  if (ok != true || text.isEmpty || !context.mounted) return;
  h.schedule(when, text.replaceAll('\n', ' '));
}
