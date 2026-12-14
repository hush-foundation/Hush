import 'package:flutter/material.dart';

import 'core.dart';
import 'widgets.dart';

/// Status choices. 3 (invisible) looks offline to friends.
const statusNames = ['Online', 'Away', 'Busy', 'Invisible'];
const statusIcons = [Icons.circle, Icons.nightlight_round, Icons.do_not_disturb_on, Icons.visibility_off_outlined];

Color statusColor(int s, ColorScheme cs) => switch (s) {
      0 => Colors.greenAccent.shade400,
      1 => Colors.amber.shade600,
      2 => Colors.redAccent.shade200,
      _ => cs.outline,
    };

/// Activity kinds: label, verb shown to friends, icon.
class ActKind {
  const ActKind(this.label, this.verb, this.icon);
  final String label, verb;
  final IconData icon;
}

const actKinds = [
  ActKind('Using Hush', 'Using Hush', Icons.wb_sunny_outlined),
  ActKind('Playing', 'Playing', Icons.sports_esports_outlined),
  ActKind('Listening', 'Listening to', Icons.headphones_outlined),
  ActKind('Watching', 'Watching', Icons.movie_outlined),
  ActKind('Working', 'Working on', Icons.work_outline),
  ActKind('Studying', 'Studying', Icons.school_outlined),
  ActKind('Streaming', 'Streaming', Icons.podcasts),
  ActKind('Custom', '', Icons.edit_note),
];

/// "Playing Chess", "Listening to lo-fi", or just "Online".
String presenceLine(Presence? p) {
  if (p == null) return '';
  final k = actKinds[p.kind.clamp(0, actKinds.length - 1)];
  if (p.kind == 7) return p.text.isEmpty ? statusNames[p.status.clamp(0, 3)] : p.text;
  if (p.kind == 0) return p.text.isEmpty ? (p.status == 0 ? 'Using Hush' : statusNames[p.status.clamp(0, 3)]) : p.text;
  return p.text.isEmpty ? k.label : '${k.verb} ${p.text}';
}

String elapsed(int since) {
  if (since <= 0) return '';
  final s = DateTime.now().millisecondsSinceEpoch ~/ 1000 - since;
  if (s < 60) return 'just now';
  if (s < 3600) return '${s ~/ 60} min';
  if (s < 86400) return '${s ~/ 3600} h ${(s % 3600) ~/ 60} min';
  return '${s ~/ 86400} d';
}

/// A small pill: coloured dot, activity icon and the line.
class PresencePill extends StatelessWidget {
  const PresencePill(this.p, {super.key, this.dense = false});
  final Presence? p;
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final pr = p;
    if (pr == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final c = statusColor(pr.status, cs);
    final k = actKinds[pr.kind.clamp(0, actKinds.length - 1)];
    final t = presenceLine(pr);
    final since = pr.since > 0 ? ' · ${elapsed(pr.since)}' : '';
    return Container(
      padding: EdgeInsets.symmetric(horizontal: dense ? 8 : 10, vertical: dense ? 2 : 4),
      decoration: BoxDecoration(color: c.withOpacity(.12), borderRadius: BorderRadius.circular(20), border: Border.all(color: c.withOpacity(.28))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(pr.kind == 0 ? statusIcons[pr.status.clamp(0, 3)] : k.icon, size: dense ? 11 : 14, color: c),
        const SizedBox(width: 6),
        Flexible(child: Text('$t$since', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: dense ? 11 : 12.5, color: c, fontWeight: FontWeight.w600))),
      ]),
    );
  }
}

/// Pick a status and what you are doing. Friends see it right away; nothing goes through a server.
Future<void> showPresenceSheet(BuildContext context, Hush h) {
  return showHushSheet<void>(context, (ctx) => _PresenceSheet(h: h));
}

class _PresenceSheet extends StatefulWidget {
  const _PresenceSheet({required this.h});
  final Hush h;
  @override
  State<_PresenceSheet> createState() => _PresenceSheetState();
}

class _PresenceSheetState extends State<_PresenceSheet> {
  late int _status = widget.h.myPres.status;
  late int _kind = widget.h.myPres.kind;
  late final _text = TextEditingController(text: widget.h.myPres.text);
  late bool _timer = widget.h.myPres.since > 0;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _save() {
    final keep = widget.h.myPres;
    final same = _timer && keep.since > 0 && keep.kind == _kind && keep.text == _text.text.trim();
    widget.h.setPresence(_status, _kind, _text.text, timer: _timer && !same, since: same ? keep.since : null);
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final needsText = _kind != 0;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 16 + MediaQuery.of(context).viewInsets.bottom),
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('What are you up to?', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text('Only your friends see this, sent straight to them.', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
          const SizedBox(height: 16),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < 4; i++)
              ChoiceChip(
                avatar: Icon(statusIcons[i], size: 16, color: statusColor(i, cs)),
                label: Text(statusNames[i]),
                selected: _status == i,
                onSelected: (_) => setState(() => _status = i),
              ),
          ]),
          const SizedBox(height: 18),
          Text('ACTIVITY', style: Theme.of(context).textTheme.labelSmall?.copyWith(letterSpacing: 1.2, color: cs.onSurfaceVariant)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (var i = 0; i < actKinds.length; i++)
              ChoiceChip(avatar: Icon(actKinds[i].icon, size: 16), label: Text(actKinds[i].label), selected: _kind == i, onSelected: (_) => setState(() => _kind = i)),
          ]),
          AnimatedSize(
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const SizedBox(height: 14),
              TextField(
                controller: _text,
                maxLength: 48,
                decoration: InputDecoration(labelText: needsText ? (_kind == 7 ? 'Your status' : 'What?') : 'A note (optional)', counterText: ''),
              ),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show how long'), subtitle: const Text('A timer next to it, like "for 25 min"'), value: _timer, onChanged: (v) => setState(() => _timer = v)),
            ]),
          ),
          const SizedBox(height: 8),
          Row(children: [
            TextButton(onPressed: () {
              widget.h.setPresence(_status, 0, '', since: 0);
              Navigator.pop(context);
            }, child: const Text('Clear activity')),
            const Spacer(),
            FilledButton(onPressed: _save, child: const Text('Save')),
          ]),
        ]),
      ),
    );
  }
}
