import 'package:flutter/material.dart';

import 'core.dart';
import 'profile.dart';
import 'widgets.dart';

/// Yes / no question. Returns true only when the person confirms.
Future<bool> confirm(BuildContext context, String title, String body, {String ok = 'Yes', bool danger = false}) async {
  final cs = Theme.of(context).colorScheme;
  final r = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: cs.error, foregroundColor: cs.onError, minimumSize: const Size(80, 44)) : FilledButton.styleFrom(minimumSize: const Size(80, 44)),
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return r == true;
}

/// Ignore, block or unfriend somebody. [friend] = they are on your friends list.
Future<void> showPersonActions(BuildContext context, Hush h, {required String pk, required String name, required bool friend}) {
  final cs = Theme.of(context).colorScheme;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => ListenableBuilder(
      listenable: h,
      builder: (_, __) {
        final ignored = h.ignored.any((p) => p.pk == pk);
        final blocked = h.blocked.any((p) => p.pk == pk);
        Widget item(IconData i, String t, String s, Future<void> Function() f, {bool danger = false}) => ListTile(
              leading: CircleAvatar(backgroundColor: danger ? cs.errorContainer : cs.primaryContainer, child: Icon(i, color: danger ? cs.onErrorContainer : cs.onPrimaryContainer)),
              title: Text(t, style: danger ? TextStyle(color: cs.error) : null),
              subtitle: Text(s),
              onTap: () async {
                Navigator.pop(ctx);
                await f();
              },
            );
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Align(alignment: Alignment.centerLeft, child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)))),
            item(
              ignored ? Icons.notifications_active_outlined : Icons.notifications_off_outlined,
              ignored ? 'Stop ignoring' : 'Ignore',
              ignored ? 'Show their messages again' : 'Their messages are hidden. They are not told',
              () async => ignored ? h.unignore(pk) : h.ignore(pk),
            ),
            if (friend)
              item(Icons.person_remove_outlined, 'Unfriend', 'Removes them from your friends. They are told', () async {
                if (await confirm(context, 'Unfriend $name?', 'You will no longer be friends and the chat is removed. You can add them again later.', ok: 'Unfriend', danger: true)) h.unfriend(pk);
              }, danger: true),
            item(
              blocked ? Icons.lock_open_outlined : Icons.block,
              blocked ? 'Unblock' : 'Block',
              blocked ? 'Let them reach you again' : 'Removes them and stops all contact from them',
              () async {
                if (blocked) return h.unblock(pk);
                if (await confirm(context, 'Block $name?', 'They are removed from your friends and Hush refuses every connection and message from them. They are not told.', ok: 'Block', danger: true)) h.block(pk);
              },
              danger: !blocked,
            ),
          ]),
        );
      },
    ),
  );
}

/// The people you blocked or ignore, with a way to undo it.
class PrivacyPage extends StatelessWidget {
  const PrivacyPage({super.key, required this.h});
  final Hush h;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Blocked and ignored')),
      body: ListenableBuilder(
        listenable: h,
        builder: (_, __) {
          Widget section(String title, String note, List<Person> list, String action, void Function(String) undo) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Padding(padding: const EdgeInsets.fromLTRB(4, 18, 4, 4), child: Text(title, style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700))),
                Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 8), child: Text(note, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
                if (list.isEmpty)
                  Card(child: Padding(padding: const EdgeInsets.all(16), child: Text('Nobody here.', style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant))))
                else
                  Card(
                    child: Column(children: [
                      for (final p in list)
                        ListTile(
                          leading: ProfAvatar(name: p.name, size: 40),
                          title: Text(p.name),
                          subtitle: Text('${p.pk.substring(0, 12)}…'),
                          trailing: TextButton(onPressed: () => undo(p.pk), child: Text(action)),
                        ),
                    ]),
                  ),
              ]);
          return Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 640),
              child: ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
                section('Blocked', 'Blocked people cannot connect to you, message you or add you to groups.', h.blocked, 'Unblock', h.unblock),
                section('Ignored', 'Ignored people can still reach you, but their messages are hidden.', h.ignored, 'Stop', h.unignore),
              ]),
            ),
          );
        },
      ),
    );
  }
}
