import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:socks5_proxy/socks_client.dart';

import 'core.dart';
import 'markdown.dart';
import 'reply.dart';

/// Fetching web pages for link cards. Everything goes through Tor (never directly), only to normal
/// https sites, with small size limits. The page is read by the SENDER's app; the receiver's app only
/// contacts the site if the receiver taps "Load picture".
class TorGet {
  static bool safe(Uri u) {
    if (u.scheme != 'https' || u.host.isEmpty) return false;
    final h = u.host.toLowerCase();
    if (InternetAddress.tryParse(h) != null) return false;
    if (!h.contains('.') || h == 'localhost' || h.endsWith('.local') || h.endsWith('.internal') || h.endsWith('.onion') || h.endsWith('.localhost')) return false;
    if (u.hasPort && u.port != 443) return false;
    if (u.userInfo.isNotEmpty) return false;
    return true;
  }

  /// Returns the body (at most [cap] bytes) and content type, or null.
  static Future<({Uint8List body, String type})?> get(Uri u, int socks, {int cap = 400 * 1024, bool truncate = true, String accept = '*/*'}) async {
    if (socks <= 0) return null;
    var cur = u;
    for (var hop = 0; hop < 4; hop++) {
      if (!safe(cur)) return null;
      final c = HttpClient()
        ..connectionTimeout = const Duration(seconds: 40)
        ..autoUncompress = true;
      SocksTCPClient.assignToHttpClient(c, [ProxySettings(InternetAddress.loopbackIPv4, socks)]);
      try {
        final req = await c.getUrl(cur);
        req.followRedirects = false;
        req.headers
          ..set('User-Agent', 'Mozilla/5.0 (compatible; HushPreview)')
          ..set('Accept', accept)
          ..set('Accept-Language', 'en');
        final res = await req.close().timeout(const Duration(seconds: 60));
        if (res.statusCode >= 300 && res.statusCode < 400) {
          final loc = res.headers.value('location');
          await res.drain<void>();
          final next = loc == null ? null : cur.resolve(loc);
          if (next == null) return null;
          cur = next;
          continue;
        }
        if (res.statusCode != 200) {
          await res.drain<void>();
          return null;
        }
        final b = BytesBuilder(copy: false);
        await for (final chunk in res) {
          b.add(chunk);
          if (b.length > cap) {
            if (!truncate) return null;
            break;
          }
        }
        final bytes = b.takeBytes();
        return (body: bytes.length > cap ? Uint8List.sublistView(bytes, 0, cap) : bytes, type: (res.headers.contentType?.mimeType ?? '').toLowerCase());
      } catch (_) {
        return null;
      } finally {
        c.close(force: true);
      }
    }
    return null;
  }
}

class Embeds {
  static final _cache = <String, Embed?>{};
  static final _img = <String, Uint8List>{};

  /// First web address in a text, if any.
  static String? firstUrl(String text) {
    final m = RegExp(r'https?://[^\s<>()\[\]]{4,300}').firstMatch(text);
    if (m == null) return null;
    final u = m[0]!.replaceFirst(RegExp(r'[.,;:!?\x27"]+$'), '');
    final uri = Uri.tryParse(u);
    return uri != null && uri.host.contains('.') ? u : null;
  }

  static String _dec(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#x27;', "'")
      .replaceAll('&apos;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAllMapped(RegExp(r'&#(\d{1,6});'), (m) {
        final n = int.tryParse(m[1]!) ?? 32;
        return n > 31 && n < 0x110000 ? String.fromCharCode(n) : ' ';
      });

  static Map<String, String> _meta(String html) {
    final out = <String, String>{};
    for (final m in RegExp(r'<meta\s+[^>]*>', caseSensitive: false).allMatches(html)) {
      final tag = m[0]!;
      String? key, val;
      for (final a in RegExp(r'''(property|name|content)\s*=\s*(?:"([^"]*)"|'([^']*)')''', caseSensitive: false).allMatches(tag)) {
        final k = a[1]!.toLowerCase();
        final v = a[2] ?? a[3] ?? '';
        if (k == 'content') {
          val = v;
        } else {
          key ??= v.toLowerCase();
        }
      }
      if (key != null && val != null) out.putIfAbsent(key, () => _dec(val!));
    }
    final t = RegExp(r'<title[^>]*>([^<]{1,300})</title>', caseSensitive: false).firstMatch(html);
    if (t != null) out.putIfAbsent('title', () => _dec(t[1]!.trim()));
    return out;
  }

  /// Build a link card through Tor. Returns null when nothing useful could be read.
  static Future<Embed?> build(Hush h, String url) async {
    if (_cache.containsKey(url)) return _cache[url];
    final u = Uri.tryParse(url);
    if (u == null || !TorGet.safe(u) || h.socks <= 0) return null;
    Embed? e;
    try {
      e = await _build(h, u, url);
    } catch (_) {
      e = null;
    }
    if (_cache.length > 60) _cache.clear();
    _cache[url] = e;
    return e;
  }

  static Future<Embed?> _build(Hush h, Uri u, String url) async {
    final host = u.host.toLowerCase().replaceFirst('www.', '');
    final segs = u.pathSegments.where((s) => s.isNotEmpty).toList();
    if (host == 'github.com' && segs.length == 2) {
      final r = await TorGet.get(Uri.https('api.github.com', '/repos/${segs[0]}/${segs[1]}'), h.socks, cap: 120 * 1024, truncate: false, accept: 'application/vnd.github+json');
      if (r != null) {
        final j = jsonDecode(utf8.decode(r.body, allowMalformed: true));
        if (j is Map) {
          final bits = <String>[
            if (j['stargazers_count'] is num) '★ ${j['stargazers_count']}',
            if (j['forks_count'] is num) '⑂ ${j['forks_count']}',
            if (j['language'] is String) j['language'] as String,
          ];
          final d = (j['description'] as String?) ?? '';
          return Embed(
            url: url,
            title: '${j['full_name'] ?? '${segs[0]}/${segs[1]}'}',
            desc: [if (d.isNotEmpty) d, if (bits.isNotEmpty) bits.join('  ·  ')].join('\n'),
            site: 'GitHub',
            image: 'https://opengraph.githubassets.com/1/${segs[0]}/${segs[1]}',
          );
        }
      }
    }
    if (host == 'youtube.com' || host == 'youtu.be' || host == 'm.youtube.com') {
      final r = await TorGet.get(Uri.https('www.youtube.com', '/oembed', {'url': url, 'format': 'json'}), h.socks, cap: 60 * 1024, truncate: false);
      if (r != null) {
        final j = jsonDecode(utf8.decode(r.body, allowMalformed: true));
        if (j is Map) {
          return Embed(url: url, title: '${j['title'] ?? ''}', desc: j['author_name'] is String ? 'by ${j['author_name']}' : '', site: 'YouTube', image: j['thumbnail_url'] is String ? j['thumbnail_url'] as String : null);
        }
      }
    }
    final r = await TorGet.get(u, h.socks, accept: 'text/html,application/xhtml+xml');
    if (r == null || !(r.type.contains('html') || r.type.isEmpty)) return null;
    final m = _meta(utf8.decode(r.body, allowMalformed: true));
    var title = m['og:title'] ?? m['twitter:title'] ?? m['title'] ?? '';
    var desc = m['og:description'] ?? m['twitter:description'] ?? m['description'] ?? '';
    var site = m['og:site_name'] ?? '';
    String? img;
    final ri = m['og:image'] ?? m['twitter:image'];
    if (ri != null) {
      final iu = u.resolve(ri);
      if (TorGet.safe(iu)) img = iu.toString();
    }
    // Sites such as Instagram only show a login page to apps. Say what the link is, nothing more.
    final generic = title.isEmpty || title.toLowerCase() == 'instagram' || title.toLowerCase().contains('login');
    if (host.endsWith('instagram.com') && generic) {
      title = segs.isNotEmpty && segs.first == 'reel' ? 'Instagram reel' : (segs.isNotEmpty && (segs.first == 'p' || segs.first == 'tv') ? 'Instagram post' : 'Instagram');
      site = 'Instagram';
      if (desc.toLowerCase().contains('log in')) desc = '';
    }
    if (title.isEmpty && desc.isEmpty) return null;
    return Embed(url: url, title: title, desc: desc, site: site.isEmpty ? host : site, image: img);
  }

  static bool _looksLikeImage(Uint8List b) {
    if (b.length < 12) return false;
    final png = b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4e && b[3] == 0x47;
    final jpg = b[0] == 0xff && b[1] == 0xd8 && b[2] == 0xff;
    final gif = b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46;
    final webp = b[0] == 0x52 && b[1] == 0x49 && b[2] == 0x46 && b[3] == 0x46 && b[8] == 0x57 && b[9] == 0x45 && b[10] == 0x42 && b[11] == 0x50;
    return png || jpg || gif || webp;
  }

  /// The card picture, fetched through Tor only when asked for.
  static Future<Uint8List?> image(Hush h, String url) async {
    final c = _img[url];
    if (c != null) return c;
    final u = Uri.tryParse(url);
    if (u == null) return null;
    final r = await TorGet.get(u, h.socks, cap: 1500 * 1024, truncate: false, accept: 'image/*');
    if (r == null || !_looksLikeImage(r.body)) return null;
    if (_img.length > 24) _img.clear();
    _img[url] = r.body;
    return r.body;
  }
}

/// A link card. In a chat the picture waits for a tap; [onClose] adds a close button (the composer preview).
class EmbedCard extends StatefulWidget {
  const EmbedCard({super.key, required this.h, required this.embed, required this.ink, this.onClose, this.dense = false});
  final Hush h;
  final Embed embed;
  final Color ink;
  final VoidCallback? onClose;
  final bool dense;
  @override
  State<EmbedCard> createState() => _EmbedCardState();
}

class _EmbedCardState extends State<EmbedCard> {
  Uint8List? _bytes;
  bool _busy = false, _failed = false;

  Future<void> _load() async {
    final u = widget.embed.image;
    if (u == null || _busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    final b = await Embeds.image(widget.h, u);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _bytes = b;
      _failed = b == null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.embed;
    final tt = Theme.of(context).textTheme;
    final ink = widget.ink;
    final host = Uri.tryParse(e.url)?.host.replaceFirst('www.', '') ?? '';
    return Container(
      constraints: const BoxConstraints(maxWidth: 420),
      decoration: BoxDecoration(color: ink.withOpacity(.08), borderRadius: BorderRadius.circular(14), border: Border(left: BorderSide(color: Theme.of(context).colorScheme.primary, width: 4))),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: () => openLink(context, e.url),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: Text(e.site.isEmpty ? host : e.site, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.labelSmall?.copyWith(color: ink.withOpacity(.7), letterSpacing: .4))),
                if (widget.onClose != null) IconButton(visualDensity: VisualDensity.compact, iconSize: 18, tooltip: 'Remove preview', onPressed: widget.onClose, icon: Icon(Icons.close, color: ink)),
              ]),
              if (e.title.isNotEmpty) Padding(padding: const EdgeInsets.only(right: 6, top: 2), child: Text(e.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: tt.titleSmall?.copyWith(color: ink, fontWeight: FontWeight.w700))),
              if (e.desc.isNotEmpty && !widget.dense) Padding(padding: const EdgeInsets.only(right: 6, top: 3), child: Text(e.desc, maxLines: 4, overflow: TextOverflow.ellipsis, style: tt.bodySmall?.copyWith(color: ink.withOpacity(.85)))),
              Padding(padding: const EdgeInsets.only(top: 4), child: Text(host, maxLines: 1, overflow: TextOverflow.ellipsis, style: tt.labelSmall?.copyWith(color: ink.withOpacity(.55)))),
              if (e.image != null && !widget.dense) ...[
                const SizedBox(height: 8),
                if (_bytes != null)
                  Padding(padding: const EdgeInsets.only(right: 6), child: ClipRRect(borderRadius: BorderRadius.circular(10), child: Image.memory(_bytes!, fit: BoxFit.cover, width: double.infinity, height: 170, gaplessPlayback: true, errorBuilder: (_, __, ___) => const SizedBox.shrink())))
                else
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      style: TextButton.styleFrom(visualDensity: VisualDensity.compact, foregroundColor: ink),
                      onPressed: _busy ? null : _load,
                      icon: _busy ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.image_outlined, size: 18),
                      label: Text(_failed ? 'Could not load. Try again' : (widget.h.socks <= 0 ? 'Waiting for Tor…' : 'Load picture (through Tor)')),
                    ),
                  ),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}
