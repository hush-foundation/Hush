import 'dart:convert';
import 'dart:math';

import 'package:flutter/material.dart';

/// Every text message starts with a small invisible header the apps understand:
///
///   \u2063 {json} \u2064 your text
///
/// The header carries the message id (needed to delete or pin it later) and optional extras:
/// a reply quote, "forwarded from", and a link card. Older apps just show the text.
/// Everything in the header is whatever the sender wrote, so it is shown as "claimed by the sender"
/// and is length-checked here; nothing in it is ever run.
///
///   mention:  @[Name|1a2b3c4d]   (8 hex characters of the person's key)
const _sep = '\u2063', _mid = '\u2064';
const maxQuote = 90, maxWho = 32;

/// A link card the sender's app built (title, text and a picture address that is only fetched when you tap).
class Embed {
  const Embed({required this.url, this.title = '', this.desc = '', this.site = '', this.image});
  final String url, title, desc, site;
  final String? image;

  Map<String, Object?> toJson() => {'u': url, 't': title, 'd': desc, 's': site, if (image != null) 'i': image};

  static Embed? from(dynamic j) {
    if (j is! Map) return null;
    final u = _url(j['u']);
    if (u == null) return null;
    return Embed(url: u, title: _txt(j['t'], 120), desc: _txt(j['d'], 260), site: _txt(j['s'], 40), image: _url(j['i']));
  }
}

/// A message after the header has been read and checked.
class MsgText {
  const MsgText(this.body, {this.id = 0, this.quoteWho, this.quote, this.fwd, this.embed});
  final String body;
  final int id;
  final String? quoteWho, quote, fwd;
  final Embed? embed;
  bool get isReply => quote != null;
}

final _ctrl = RegExp(r'[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f\u200e\u200f\u202a-\u202e\u2066-\u2069]');
final _mention = RegExp(r'@\[([^\]|\u2063\u2064]{1,32})\|([0-9a-f]{8})\]');

/// Remove anything that could fake the header or flip the text direction. Line breaks stay.
String cleanText(String s) => s.replaceAll(_ctrl, '').replaceAll(_sep, '').replaceAll(_mid, '');

String _txt(dynamic v, int n) {
  if (v is! String) return '';
  final t = cleanText(v).replaceAll(RegExp(r'\s+'), ' ').trim();
  return t.length > n ? '${t.substring(0, n)}…' : t;
}

/// Only plain web addresses, short, no spaces.
String? _url(dynamic v) {
  if (v is! String || v.length > 300) return null;
  final u = Uri.tryParse(v.trim());
  if (u == null || !(u.scheme == 'https' || u.scheme == 'http') || u.host.isEmpty || v.contains(RegExp(r'\s'))) return null;
  return u.toString();
}

int newMsgId() {
  final r = Random.secure();
  return r.nextInt(1 << 30) * 4194304 + r.nextInt(1 << 22) + 1; // below 2^52, never 0
}

/// Read a received text. Never throws.
MsgText parseMsg(String raw) {
  if (raw.startsWith(_sep)) {
    final end = raw.indexOf(_mid, 1);
    if (end > 1 && end < 4000) {
      try {
        final j = jsonDecode(raw.substring(1, end));
        if (j is Map) {
          final r = j['r'];
          final idv = j['i'];
          final f = _txt(j['f'], maxWho);
          return MsgText(
            cleanText(raw.substring(end + 1)),
            id: idv is int && idv > 0 && idv < (1 << 53) ? idv : 0,
            quoteWho: r is Map ? _txt(r['w'], maxWho) : null,
            quote: r is Map ? _txt(r['t'], maxQuote) : null,
            fwd: f.isEmpty ? null : f,
            embed: Embed.from(j['e']),
          );
        }
      } catch (_) {}
    }
    // a damaged header: show only what follows it
    final e = raw.indexOf(_mid);
    return MsgText(cleanText(e >= 0 ? raw.substring(e + 1) : raw));
  }
  return MsgText(cleanText(raw));
}

/// Turn typed "@Name" into `@[Name|id]` for the people in [mentions] ("@Name" -> 8-character key id).
String applyMentions(String body, Map<String, String> mentions) {
  var b = cleanText(body).trim();
  final keys = mentions.keys.toList()..sort((a, c) => c.length.compareTo(a.length));
  for (final k in keys) {
    final mid = mentions[k]!;
    if (!RegExp(r'^[0-9a-f]{8}$').hasMatch(mid)) continue;
    final name = k.substring(1).replaceAll(RegExp(r'[\[\]|]'), '');
    b = b.replaceAllMapped(RegExp('${RegExp.escape(k)}(?![\\w-])'), (_) => '@[$name|$mid]');
  }
  return b;
}

/// The text to send. [mentions] maps "@Name" (as typed) to the person's 8-character key id.
String encodeMsg(String body, {int? id, String? replyWho, String? replyText, String? fwdFrom, Embed? embed, Map<String, String> mentions = const {}}) {
  final b = applyMentions(body, mentions);
  final head = <String, Object?>{'i': id ?? newMsgId()};
  if (replyWho != null && replyText != null) head['r'] = {'w': _txt(replyWho, maxWho), 't': _txt(replyText, maxQuote)};
  if (fwdFrom != null && fwdFrom.isNotEmpty) head['f'] = _txt(fwdFrom, maxWho);
  if (embed != null && embed.url.length <= 300) head['e'] = embed.toJson();
  return '$_sep${jsonEncode(head)}$_mid$b';
}

/// One line for chat lists and notifications: no header, mentions as "@Name", no formatting marks.
String plainPreview(String raw) {
  final p = parseMsg(raw);
  var b = p.body.replaceAllMapped(_mention, (m) => '@${m[1]}');
  b = b.replaceAll(RegExp(r'```[a-zA-Z0-9]*\n?'), '').replaceAll(RegExp(r'(\*\*|__|~~|\|\||`)'), '').replaceAll(RegExp(r'\s*\n\s*'), ' ').trim();
  if (p.embed != null && b.isEmpty) b = p.embed!.title.isEmpty ? p.embed!.url : p.embed!.title;
  return p.isReply ? '↩ $b' : b;
}

/// Does this text mention the person whose key starts with [myId]?
bool mentionsMe(String raw, String myId) {
  if (myId.length < 8) return false;
  final id = myId.substring(0, 8).toLowerCase();
  return _mention.allMatches(parseMsg(raw).body).any((m) => m[2] == id);
}

/// Matches `@[Name|id]` in a text (used by the markdown renderer).
RegExp get mentionPattern => _mention;

/// What the person is typing right now after an "@" (null when not mentioning anyone).
({int start, String query})? mentionQuery(TextEditingValue v) {
  final c = v.selection.baseOffset;
  if (c < 0 || c > v.text.length) return null;
  final m = RegExp(r'(?:^|\s)@([\w.\-]{0,32})$').firstMatch(v.text.substring(0, c));
  if (m == null) return null;
  return (start: c - m[1]!.length - 1, query: m[1]!);
}

/// The quoted block above a reply (also used in the composer while you write one).
class QuoteBlock extends StatelessWidget {
  const QuoteBlock({super.key, required this.who, required this.text, required this.ink, this.onClose, this.onTap});
  final String who, text;
  final Color ink;
  final VoidCallback? onClose, onTap;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.fromLTRB(10, 6, 8, 6),
        decoration: BoxDecoration(color: ink.withOpacity(.10), borderRadius: BorderRadius.circular(10), border: Border(left: BorderSide(color: ink.withOpacity(.8), width: 3))),
        child: Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(who, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.labelMedium?.copyWith(color: ink, fontWeight: FontWeight.w700)),
              Text(text.isEmpty ? 'Attachment' : text, maxLines: 2, overflow: TextOverflow.ellipsis, style: tt.bodySmall?.copyWith(color: ink.withOpacity(.85))),
            ]),
          ),
          if (onClose != null) IconButton(visualDensity: VisualDensity.compact, tooltip: 'Cancel', onPressed: onClose, icon: Icon(Icons.close, size: 18, color: ink)),
        ]),
      ),
    );
  }
}
