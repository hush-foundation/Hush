import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'account.dart';
import 'reply.dart';

/// Opens a web link only after showing where it really goes. Masked links ([text](address)) are the
/// usual way to trick people, so the real address is always shown first.
Future<void> openLink(BuildContext context, String url, {String? label}) async {
  final u = Uri.tryParse(url);
  if (u == null || !(u.scheme == 'https' || u.scheme == 'http') || u.host.isEmpty) return;
  final shown = label != null && label.isNotEmpty && label != url && !label.contains(u.host);
  final go = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.open_in_new),
      title: const Text('Open this link?'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (shown) ...[Text('The text says:', style: Theme.of(ctx).textTheme.labelMedium), Text(label, maxLines: 2, overflow: TextOverflow.ellipsis), const SizedBox(height: 10)],
        Text('It goes to:', style: Theme.of(ctx).textTheme.labelMedium),
        Text(u.host, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
        const SizedBox(height: 4),
        SelectableText(url, maxLines: 4, style: Theme.of(ctx).textTheme.bodySmall),
        const SizedBox(height: 10),
        Text('It opens in your normal browser, which does not use Tor. The site will see your address.', style: Theme.of(ctx).textTheme.bodySmall?.copyWith(color: Theme.of(ctx).colorScheme.onSurfaceVariant)),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        TextButton(onPressed: () async {
          await Clipboard.setData(ClipboardData(text: url));
          if (ctx.mounted) Navigator.pop(ctx, false);
        }, child: const Text('Copy')),
        FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Open')),
      ],
    ),
  );
  if (go == true) await Account.away(() => launchUrl(u, mode: LaunchMode.externalApplication));
}

// ---------------------------------------------------------------- parsing

sealed class _Block {}

class _Para extends _Block {
  _Para(this.text);
  final String text;
}

class _Code extends _Block {
  _Code(this.lang, this.code);
  final String lang, code;
}

class _Quote extends _Block {
  _Quote(this.text);
  final String text;
}

class _Head extends _Block {
  _Head(this.level, this.text);
  final int level;
  final String text;
}

class _Sub extends _Block {
  _Sub(this.text);
  final String text;
}

class _Item extends _Block {
  _Item(this.mark, this.text, this.depth);
  final String mark, text;
  final int depth;
}

List<_Block> _blocks(String src) {
  final out = <_Block>[];
  final lines = src.split('\n');
  final para = <String>[];
  void flush() {
    if (para.isNotEmpty) {
      out.add(_Para(para.join('\n')));
      para.clear();
    }
  }

  for (var i = 0; i < lines.length; i++) {
    final l = lines[i];
    if (l.startsWith('```')) {
      flush();
      final rest = l.substring(3);
      final close = rest.indexOf('```');
      if (close >= 0) {
        out.add(_Code('', rest.substring(0, close)));
        continue;
      }
      final first = rest.trim();
      final lang = RegExp(r'^[A-Za-z0-9_+#.-]{1,20}$').hasMatch(first) ? first : '';
      final body = <String>[if (lang.isEmpty && first.isNotEmpty) first];
      var j = i + 1;
      while (j < lines.length && !lines[j].startsWith('```')) {
        body.add(lines[j]);
        j++;
      }
      out.add(_Code(lang, body.join('\n')));
      i = j; // skips the closing fence (or the end)
      continue;
    }
    if (l.startsWith('>>> ')) {
      flush();
      out.add(_Quote([l.substring(4), ...lines.sublist(i + 1)].join('\n')));
      break;
    }
    if (l.startsWith('> ') || l == '>') {
      flush();
      final q = <String>[l.length > 2 ? l.substring(2) : ''];
      while (i + 1 < lines.length && (lines[i + 1].startsWith('> ') || lines[i + 1] == '>')) {
        i++;
        q.add(lines[i].length > 2 ? lines[i].substring(2) : '');
      }
      out.add(_Quote(q.join('\n')));
      continue;
    }
    final h = RegExp(r'^(#{1,3}) (.+)$').firstMatch(l);
    if (h != null) {
      flush();
      out.add(_Head(h[1]!.length, h[2]!));
      continue;
    }
    if (l.startsWith('-# ')) {
      flush();
      out.add(_Sub(l.substring(3)));
      continue;
    }
    final li = RegExp(r'^( {0,6})([-*]|\d{1,3}\.) (.+)$').firstMatch(l);
    if (li != null) {
      flush();
      final m = li[2]!;
      out.add(_Item(m.length > 1 ? m : '•', li[3]!, (li[1]!.length ~/ 2).clamp(0, 3)));
      continue;
    }
    para.add(l);
  }
  flush();
  return out;
}

// ---------------------------------------------------------------- widget

/// Chat text with Discord-style formatting:
/// **bold**, *italic* or _italic_, __underline__, ~~strike~~, ||spoiler||, `code`, ```code blocks```,
/// > quotes, # headings, -# small text, - lists, [masked](links), links and @mentions.
class MdText extends StatefulWidget {
  const MdText(this.src, {super.key, required this.style, required this.myId, required this.link, this.maxChars = 4000});
  final String src, myId;
  final TextStyle style;
  final Color link;
  final int maxChars;

  @override
  State<MdText> createState() => _MdTextState();
}

class _MdTextState extends State<MdText> {
  final _revealed = <int>{};
  final _recs = <GestureRecognizer>[];
  int _spoilers = 0;

  void _drop() {
    for (final r in _recs) {
      r.dispose();
    }
    _recs.clear();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  static const _esc = r'\*_~|`>#[]()-.!@';
  static final _url = RegExp(r'https?://[^\s<>()\[\]]{1,300}');
  static final _masked = RegExp(r'\[([^\]\n]{1,100})\]\((https?://[^\s)]{1,300})\)');

  List<InlineSpan> _inline(String s, TextStyle st, int depth) {
    final out = <InlineSpan>[];
    final sb = StringBuffer();
    void flush() {
      if (sb.isNotEmpty) {
        out.add(TextSpan(text: sb.toString(), style: st));
        sb.clear();
      }
    }

    bool alnum(String c) => RegExp(r'[A-Za-z0-9]').hasMatch(c);
    var i = 0;
    final n = s.length;
    while (i < n) {
      final c = s[i];
      if (c == '\\' && i + 1 < n && _esc.contains(s[i + 1])) {
        sb.write(s[i + 1]);
        i += 2;
        continue;
      }
      if (c == '`') {
        var k = 1;
        while (i + k < n && s[i + k] == '`' && k < 2) {
          k++;
        }
        final tick = '`' * k;
        final j = s.indexOf(tick, i + k);
        if (j > i + k) {
          flush();
          out.add(TextSpan(
            text: s.substring(i + k, j).replaceAll('\n', ' '),
            style: st.copyWith(fontFamily: 'monospace', fontFamilyFallback: const ['Consolas', 'Menlo', 'Courier New'], backgroundColor: st.color?.withOpacity(.14), fontSize: (st.fontSize ?? 14) * .93),
          ));
          i = j + k;
          continue;
        }
      }
      if (c == '@' && i + 1 < n && s[i + 1] == '[') {
        final m = mentionPattern.matchAsPrefix(s, i);
        if (m != null) {
          flush();
          final mine = widget.myId.length >= 8 && m[2] == widget.myId.substring(0, 8).toLowerCase();
          out.add(TextSpan(
            text: '@${m[1]}',
            style: st.copyWith(fontWeight: FontWeight.w700, color: widget.link, backgroundColor: widget.link.withOpacity(mine ? .25 : .12)),
          ));
          i = m.end;
          continue;
        }
      }
      if (c == '[') {
        final m = _masked.matchAsPrefix(s, i);
        if (m != null) {
          flush();
          out.add(_linkSpan(m[1]!, m[2]!, st, label: m[1]));
          i = m.end;
          continue;
        }
      }
      if (c == 'h' && (i == 0 || !alnum(s[i - 1])) && (s.startsWith('http://', i) || s.startsWith('https://', i))) {
        final m = _url.matchAsPrefix(s, i);
        if (m != null) {
          var u = m[0]!;
          final trimmed = u.replaceFirst(RegExp(r'[.,;:!?\x27"]+$'), '');
          u = trimmed;
          flush();
          out.add(_linkSpan(u.length > 60 ? '${u.substring(0, 57)}…' : u, u, st));
          i += u.length;
          continue;
        }
      }
      if (depth < 6) {
        String? d;
        if (s.startsWith('***', i)) {
          d = '***';
        } else if (s.startsWith('||', i)) {
          d = '||';
        } else if (s.startsWith('**', i)) {
          d = '**';
        } else if (s.startsWith('__', i)) {
          d = '__';
        } else if (s.startsWith('~~', i)) {
          d = '~~';
        } else if (c == '*' || c == '_') {
          d = c;
        }
        if (d != null) {
          final j = _close(s, i, d);
          if (j > 0) {
            flush();
            final inner = s.substring(i + d.length, j);
            final TextStyle ns = switch (d) {
              '***' => st.copyWith(fontWeight: FontWeight.w800, fontStyle: FontStyle.italic),
              '**' => st.copyWith(fontWeight: FontWeight.w800),
              '__' => st.copyWith(decoration: _deco(st, TextDecoration.underline)),
              '~~' => st.copyWith(decoration: _deco(st, TextDecoration.lineThrough)),
              '||' => st,
              _ => st.copyWith(fontStyle: FontStyle.italic),
            };
            if (d == '||') {
              final idx = _spoilers++;
              final shown = _revealed.contains(idx);
              final tap = TapGestureRecognizer()
                ..onTap = () => setState(() {
                      if (!_revealed.add(idx)) _revealed.remove(idx);
                    });
              _recs.add(tap);
              final hide = (st.color ?? Colors.grey);
              out.add(TextSpan(
                children: _inline(inner, shown ? st.copyWith(backgroundColor: hide.withOpacity(.12)) : st.copyWith(color: Colors.transparent, backgroundColor: hide.withOpacity(.55)), depth + 1),
                recognizer: tap,
              ));
            } else {
              out.add(TextSpan(children: _inline(inner, ns, depth + 1)));
            }
            i = j + d.length;
            continue;
          }
        }
      }
      sb.write(c);
      i++;
    }
    flush();
    return out;
  }

  TextDecoration _deco(TextStyle st, TextDecoration add) => st.decoration == null || st.decoration == TextDecoration.none ? add : TextDecoration.combine([st.decoration!, add]);

  /// Where does the delimiter opened at [i] close? -1 if it does not.
  int _close(String s, int i, String d) {
    final from = i + d.length;
    if (from >= s.length) return -1;
    if ((d == '*' || d == '_') && (s[from] == ' ' || s[from] == '\n')) return -1;
    if (d == '_' && i > 0 && RegExp(r'[A-Za-z0-9]').hasMatch(s[i - 1])) return -1;
    var j = from;
    while (true) {
      j = s.indexOf(d, j);
      if (j < 0 || j == from) {
        if (j == from) {
          j = from + 1;
          continue;
        }
        return -1;
      }
      if (d == '*' && j + 1 < s.length && s[j + 1] == '*') {
        j += 2;
        continue;
      }
      if (d == '_') {
        if (j + 1 < s.length && RegExp(r'[A-Za-z0-9_]').hasMatch(s[j + 1])) {
          j += 1;
          continue;
        }
        if (s[j - 1] == ' ') {
          j += 1;
          continue;
        }
      }
      return j;
    }
  }

  InlineSpan _linkSpan(String text, String url, TextStyle st, {String? label}) {
    final tap = TapGestureRecognizer()..onTap = () => openLink(context, url, label: label);
    _recs.add(tap);
    return TextSpan(text: text, style: st.copyWith(color: widget.link, decoration: TextDecoration.underline, decorationColor: widget.link.withOpacity(.6)), recognizer: tap);
  }

  @override
  Widget build(BuildContext context) {
    _drop();
    _spoilers = 0;
    final base = widget.style;
    final src = widget.src.length > widget.maxChars ? widget.src.substring(0, widget.maxChars) : widget.src;
    final blocks = _blocks(src);
    final ink = base.color ?? Theme.of(context).colorScheme.onSurface;
    final out = <Widget>[];
    for (final b in blocks) {
      final Widget w = switch (b) {
        _Para p => Text.rich(TextSpan(children: _inline(p.text, base, 0))),
        _Head h => Text.rich(TextSpan(children: _inline(h.text, base.copyWith(fontWeight: FontWeight.w800, fontSize: (base.fontSize ?? 15) * (h.level == 1 ? 1.5 : (h.level == 2 ? 1.3 : 1.12))), 0))),
        _Sub s => Text.rich(TextSpan(children: _inline(s.text, base.copyWith(fontSize: (base.fontSize ?? 15) * .78, color: ink.withOpacity(.65)), 0))),
        _Quote q => Container(
            padding: const EdgeInsets.fromLTRB(10, 2, 4, 2),
            decoration: BoxDecoration(border: Border(left: BorderSide(color: ink.withOpacity(.45), width: 3.5))),
            child: Text.rich(TextSpan(children: _inline(q.text, base, 0))),
          ),
        _Item it => Padding(
            padding: EdgeInsets.only(left: 6.0 + it.depth * 16),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: it.mark.length > 2 ? 28 : 18, child: Text(it.mark, style: base.copyWith(fontWeight: FontWeight.w700))),
              Expanded(child: Text.rich(TextSpan(children: _inline(it.text, base, 0)))),
            ]),
          ),
        _Code c => _CodeBox(lang: c.lang, code: c.code, ink: ink, size: (base.fontSize ?? 14) * .92),
      };
      out.add(Padding(padding: EdgeInsets.only(top: out.isEmpty ? 0 : 3), child: w));
    }
    if (out.isEmpty) return const SizedBox.shrink();
    if (out.length == 1) return out.first;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: out);
  }
}

class _CodeBox extends StatelessWidget {
  const _CodeBox({required this.lang, required this.code, required this.ink, required this.size});
  final String lang, code;
  final Color ink;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(color: ink.withOpacity(.10), borderRadius: BorderRadius.circular(10), border: Border.all(color: ink.withOpacity(.18))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.only(left: 10, top: 2),
          child: Row(children: [
            Text(lang.isEmpty ? 'code' : lang, style: TextStyle(fontSize: 11, color: ink.withOpacity(.6), letterSpacing: .5)),
            const Spacer(),
            IconButton(
              visualDensity: VisualDensity.compact,
              iconSize: 16,
              tooltip: 'Copy code',
              icon: Icon(Icons.copy_rounded, color: ink.withOpacity(.7)),
              onPressed: () {
                Clipboard.setData(ClipboardData(text: code));
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Code copied'), duration: Duration(seconds: 1)));
              },
            ),
          ]),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(10, 0, 10, 10),
          child: Text(code.isEmpty ? ' ' : code, style: TextStyle(fontFamily: 'monospace', fontFamilyFallback: const ['Consolas', 'Menlo', 'Courier New'], fontSize: size, color: ink, height: 1.35)),
        ),
      ]),
    );
  }
}
