import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'core.dart';
import 'markdown.dart';
import 'reply.dart';
import 'widgets.dart';

// ---------------------------------------------------------------- what you may do with a message

/// Mirrors the rules the core enforces: you may delete your own messages; owners may delete anything;
/// admins may delete members' messages; pinning needs admin rights in a group (anyone in a DM).
({bool del, bool pin}) msgRights(Hush h, Chat chat, Line m) {
  if (m.sys || m.del || m.id == 0) return (del: false, pin: false);
  final mine = m.who == 'you';
  var del = mine;
  var pin = chat.kind == 'dm';
  final g = chat.kind == 'group' ? h.group : null;
  if (g != null && !g.legacy) {
    pin = g.amAdmin;
    if (!del) {
      if (g.amOwner) {
        del = true;
      } else if (g.amAdmin && m.by.isNotEmpty) {
        final t = g.members.where((x) => x.pk == m.by);
        del = t.isNotEmpty && !t.first.isAdmin;
      }
    }
  }
  return (del: del, pin: pin);
}

String _copyText(Line m) {
  final p = parseMsg(m.text);
  return p.body.replaceAllMapped(mentionPattern, (x) => '@${x[1]}');
}

Future<void> showMessageActions(BuildContext context, Hush h, Chat chat, Line m, {required VoidCallback onReply}) {
  final p = parseMsg(m.text);
  final r = msgRights(h, chat, m);
  final text = _copyText(m);
  final canFwd = !m.del && m.file == null && text.trim().isNotEmpty;
  return showHushSheet<void>(context, (ctx) {
    final cs = Theme.of(ctx).colorScheme;
    Widget item(IconData i, String t, VoidCallback f, {Color? color, String? sub}) => ListTile(
          leading: Icon(i, color: color),
          title: Text(t, style: TextStyle(color: color)),
          subtitle: sub == null ? null : Text(sub),
          onTap: () {
            Navigator.pop(ctx);
            f();
          },
        );
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
          child: Row(children: [
            Expanded(child: Text(m.del ? 'Deleted message' : (text.isEmpty ? 'Message' : text), maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(ctx).textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant))),
          ]),
        ),
        const Divider(height: 1),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            if (!m.del && !m.sys) item(Icons.reply, 'Reply', onReply),
            if (text.trim().isNotEmpty && !m.del)
              item(Icons.copy_rounded, 'Copy text', () async {
                await Clipboard.setData(ClipboardData(text: text));
                if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Copied'), duration: Duration(seconds: 1)));
              }),
            if (canFwd) item(Icons.forward_to_inbox_outlined, 'Forward', () => showForwardSheet(context, h, body: p.body, from: m.who == 'you' ? (h.me.name.isEmpty ? 'me' : h.me.name) : m.who)),
            if (r.pin) item(m.pin ? Icons.push_pin : Icons.push_pin_outlined, m.pin ? 'Unpin' : 'Pin to this chat', () => h.pinMsg(m.id, !m.pin)),
            if (m.id != 0 && !m.sys) item(Icons.visibility_off_outlined, 'Remove from this device', () => h.removeLocal(m.id), sub: 'Others still see it'),
            if (r.del)
              item(Icons.delete_outline, 'Delete for everyone', () async {
                final ok = await showDialog<bool>(
                  context: context,
                  builder: (d) => AlertDialog(
                    title: const Text('Delete this message?'),
                    content: Text(m.who == 'you' ? 'It disappears for everyone in this chat who is online now, and for the others as soon as they come online.' : 'You are removing someone else\'s message for everyone.'),
                    actions: [TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('Delete'))],
                  ),
                );
                if (ok == true) h.deleteMsg(m.id);
              }, color: cs.error),
          ]),
        ),
        const SizedBox(height: 8),
      ]),
    );
  });
}

/// Pick a chat and send a copy of [body] there, marked as forwarded.
Future<void> showForwardSheet(BuildContext context, Hush h, {required String body, required String from}) {
  final targets = h.chats.where((c) => !c.isHome && c.key.isNotEmpty).toList();
  return showHushSheet<void>(context, (ctx) {
    final cs = Theme.of(ctx).colorScheme;
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Align(alignment: Alignment.centerLeft, child: Text('Forward to…', style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)))),
        if (targets.isEmpty) const Padding(padding: EdgeInsets.all(24), child: Text('You have no other chats yet.')),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            for (final c in targets)
              ListTile(
                leading: CircleAvatar(backgroundColor: cs.primaryContainer, child: Icon(c.kind == 'group' ? Icons.groups_2_outlined : Icons.person_outline, color: cs.onPrimaryContainer)),
                title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(c.kind == 'group' ? 'Group' : (c.online ? 'Online' : 'Offline, sent when you are both online')),
                onTap: () {
                  Navigator.pop(ctx);
                  h.forward(c.i, encodeMsg(body, fwdFrom: from));
                  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Forwarded to ${c.name}'), duration: const Duration(seconds: 2)));
                },
              ),
          ]),
        ),
        const SizedBox(height: 8),
      ]),
    );
  });
}

// ---------------------------------------------------------------- pins

class PinBar extends StatelessWidget {
  const PinBar({super.key, required this.h, required this.chat});
  final Hush h;
  final Chat chat;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final pins = h.pins;
    return AnimatedSize(
      duration: const Duration(milliseconds: 220),
      curve: Curves.easeOutCubic,
      child: pins.isEmpty
          ? const SizedBox(width: double.infinity)
          : InkWell(
              onTap: () => showPins(context, h, chat),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(16, 8, 12, 8),
                decoration: BoxDecoration(color: cs.surfaceContainerHigh.withOpacity(.9), border: Border(bottom: BorderSide(color: cs.outlineVariant.withOpacity(.5)))),
                child: Row(children: [
                  Icon(Icons.push_pin, size: 16, color: cs.primary),
                  const SizedBox(width: 10),
                  Expanded(child: Text(plainPreview(pins.first.text).isEmpty ? 'Pinned message' : plainPreview(pins.first.text), maxLines: 1, overflow: TextOverflow.ellipsis)),
                  if (pins.length > 1) Text('${pins.length} pinned', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant)),
                  Icon(Icons.expand_more, size: 18, color: cs.onSurfaceVariant),
                ]),
              ),
            ),
    );
  }
}

Future<void> showPins(BuildContext context, Hush h, Chat chat) {
  return showHushSheet<void>(context, (ctx) {
    final cs = Theme.of(ctx).colorScheme;
    final g = chat.kind == 'group' ? h.group : null;
    final canUnpin = chat.kind == 'dm' || (g != null && g.amAdmin);
    return SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 8), child: Align(alignment: Alignment.centerLeft, child: Text('Pinned messages', style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)))),
        Flexible(
          child: ListView(shrinkWrap: true, children: [
            for (final p in h.pins)
              ListTile(
                leading: Icon(Icons.push_pin_outlined, color: cs.primary),
                title: Text(plainPreview(p.text), maxLines: 3, overflow: TextOverflow.ellipsis),
                subtitle: Text(p.who == 'you' ? 'You' : p.who),
                trailing: canUnpin
                    ? IconButton(
                        tooltip: 'Unpin',
                        icon: const Icon(Icons.close),
                        onPressed: () {
                          h.pinMsg(p.id, false);
                          Navigator.pop(ctx);
                        })
                    : null,
              ),
          ]),
        ),
        const SizedBox(height: 8),
      ]),
    );
  });
}

// ---------------------------------------------------------------- the writer

/// Formatting buttons for the message box. Works on whatever is selected.
class FormatBar extends StatelessWidget {
  const FormatBar({super.key, required this.ctl, required this.preview, required this.onPreview});
  final TextEditingController ctl;
  final bool preview;
  final VoidCallback onPreview;

  void _wrap(String l, [String? r]) {
    final v = ctl.value;
    var s = v.selection;
    if (!s.isValid) s = TextSelection.collapsed(offset: v.text.length);
    final a = s.start, b = s.end;
    final inner = v.text.substring(a, b);
    final rr = r ?? l;
    ctl.value = TextEditingValue(
      text: v.text.replaceRange(a, b, '$l$inner$rr'),
      selection: inner.isEmpty ? TextSelection.collapsed(offset: a + l.length) : TextSelection(baseOffset: a + l.length, extentOffset: a + l.length + inner.length),
    );
  }

  void _prefix(String p) {
    final v = ctl.value;
    var s = v.selection;
    if (!s.isValid) s = TextSelection.collapsed(offset: v.text.length);
    final start = v.text.lastIndexOf('\n', s.start > 0 ? s.start - 1 : 0) + 1;
    final from = start > s.start ? 0 : start;
    final seg = v.text.substring(from, s.end);
    final lines = seg.split('\n').map((l) => l.startsWith(p) ? l.substring(p.length) : '$p$l').join('\n');
    ctl.value = TextEditingValue(text: v.text.replaceRange(from, s.end, lines), selection: TextSelection.collapsed(offset: from + lines.length));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    Widget b(IconData i, String tip, VoidCallback f, {bool on = false}) => IconButton(
          visualDensity: VisualDensity.compact,
          iconSize: 20,
          tooltip: tip,
          onPressed: f,
          style: on ? IconButton.styleFrom(backgroundColor: cs.primaryContainer) : null,
          icon: Icon(i),
        );
    return SizedBox(
      height: 42,
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
        b(Icons.format_bold, 'Bold  (Ctrl+B)', () => _wrap('**')),
        b(Icons.format_italic, 'Italic  (Ctrl+I)', () => _wrap('*')),
        b(Icons.format_underline, 'Underline  (Ctrl+U)', () => _wrap('__')),
        b(Icons.strikethrough_s, 'Strikethrough', () => _wrap('~~')),
        b(Icons.visibility_off_outlined, 'Spoiler', () => _wrap('||')),
        b(Icons.code, 'Code', () => _wrap('`')),
        b(Icons.data_object, 'Code block', () => _wrap('```\n', '\n```')),
        b(Icons.format_quote, 'Quote', () => _prefix('> ')),
        b(Icons.format_list_bulleted, 'List', () => _prefix('- ')),
        b(Icons.title, 'Heading', () => _prefix('# ')),
        b(Icons.link, 'Link', () => _wrap('[', '](https://)')),
        const SizedBox(width: 6),
        b(Icons.preview_outlined, 'Preview', onPreview, on: preview),
      ]),
    );
  }

  /// Ctrl+B / Ctrl+I / Ctrl+U on desktop. Returns true if it handled the key.
  bool shortcut(LogicalKeyboardKey k) {
    if (k == LogicalKeyboardKey.keyB) {
      _wrap('**');
    } else if (k == LogicalKeyboardKey.keyI) {
      _wrap('*');
    } else if (k == LogicalKeyboardKey.keyU) {
      _wrap('__');
    } else {
      return false;
    }
    return true;
  }
}

// ---------------------------------------------------------------- @mentions

typedef MentionCand = ({String name, String id});

/// Who can be mentioned in this chat.
List<MentionCand> mentionCandidates(Hush h, Chat chat) {
  final out = <MentionCand>[];
  void add(String name, String pk) {
    if (pk.length >= 8 && name.trim().isNotEmpty) out.add((name: name.trim(), id: pk.substring(0, 8).toLowerCase()));
  }

  if (chat.kind == 'group' && h.group != null) {
    for (final m in h.group!.members) {
      add(m.pk == h.myId ? (h.me.name.isEmpty ? 'me' : h.me.name) : m.name, m.pk);
    }
  } else if (chat.kind == 'dm') {
    add(chat.name, chat.pk);
    add(h.me.name.isEmpty ? 'me' : h.me.name, h.myId);
  }
  return out;
}

String mentionToken(String name) => '@${name.replaceAll(RegExp(r'\s+'), '_').replaceAll(RegExp(r'[^\w.\-]'), '')}';

class MentionList extends StatelessWidget {
  const MentionList({super.key, required this.items, required this.onPick});
  final List<MentionCand> items;
  final ValueChanged<MentionCand> onPick;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 6),
      constraints: const BoxConstraints(maxHeight: 220),
      decoration: BoxDecoration(color: cs.surfaceContainerHigh, borderRadius: BorderRadius.circular(18), boxShadow: glow(cs.primary, blur: 18, a: .12)),
      clipBehavior: Clip.antiAlias,
      child: ListView(shrinkWrap: true, padding: EdgeInsets.zero, children: [
        for (final c in items)
          ListTile(
            dense: true,
            leading: CircleAvatar(radius: 14, backgroundColor: cs.primaryContainer, child: Text(c.name.characters.first.toUpperCase(), style: TextStyle(color: cs.onPrimaryContainer, fontWeight: FontWeight.w700))),
            title: Text(c.name),
            onTap: () => onPick(c),
          ),
      ]),
    );
  }
}
