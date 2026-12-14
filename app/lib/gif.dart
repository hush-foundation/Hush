import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:socks5_proxy/socks_client.dart';

import 'account.dart';
import 'core.dart';
import 'widgets.dart';

/// Your own GIF library: files you picked or saved, kept in this account's folder on this device.
class GifStore {
  static const maxBytes = 8 << 20;
  static const exts = ['gif', 'webp', 'png', 'apng', 'jpg', 'jpeg'];

  static Directory dir(Hush h) => Directory(p.join(h.home, 'gifs'));

  static List<File> list(Hush h) {
    final d = dir(h);
    if (!d.existsSync()) return [];
    final f = d.listSync().whereType<File>().where((f) => exts.contains(p.extension(f.path).replaceFirst('.', '').toLowerCase())).toList();
    f.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return f;
  }

  /// Copy [bytes] in; returns the saved file or null when it is too big or not a picture type.
  static Future<File?> save(Hush h, Uint8List bytes, String ext) async {
    if (bytes.isEmpty || bytes.length > maxBytes || !exts.contains(ext)) return null;
    final d = dir(h);
    await d.create(recursive: true);
    final f = File(p.join(d.path, '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}.$ext'));
    await f.writeAsBytes(bytes, flush: true);
    return f;
  }

  static Future<void> remove(File f) async {
    try {
      await f.delete();
    } catch (_) {}
  }

  // ---- search (Tenor, always through Tor, with your own API key)
  static String get key => Account.prefs.getString('tenorKey') ?? '';
  static Future<void> setKey(String k) => Account.prefs.setString('tenorKey', k.trim());

  static bool _okHost(Uri u) => u.scheme == 'https' && (u.host.endsWith('.tenor.com') || u.host == 'tenor.com' || u.host.endsWith('.googleapis.com'));

  static Future<Uint8List?> _fetch(Uri u, int socks, int cap) async {
    if (!_okHost(u) || socks <= 0) return null;
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 40);
    SocksTCPClient.assignToHttpClient(c, [ProxySettings(InternetAddress.loopbackIPv4, socks)]);
    try {
      final req = await c.getUrl(u);
      req.headers.set('User-Agent', 'Hush');
      final res = await req.close().timeout(const Duration(seconds: 60));
      if (res.statusCode != 200) {
        await res.drain<void>();
        return null;
      }
      final b = BytesBuilder(copy: false);
      await for (final chunk in res) {
        b.add(chunk);
        if (b.length > cap) return null;
      }
      return b.takeBytes();
    } catch (_) {
      return null;
    } finally {
      c.close(force: true);
    }
  }

  static Future<List<GifHit>> search(Hush h, String q) async {
    if (key.isEmpty || h.socks <= 0) return [];
    final u = Uri.https('tenor.googleapis.com', '/v2/search', {'q': q, 'key': key, 'client_key': 'hush', 'limit': '24', 'media_filter': 'tinygif,gif', 'contentfilter': 'medium'});
    final raw = await _fetch(u, h.socks, 1 << 20);
    if (raw == null) return [];
    try {
      final m = jsonDecode(utf8.decode(raw, allowMalformed: true)) as Map<String, dynamic>;
      final out = <GifHit>[];
      for (final r in (m['results'] as List? ?? [])) {
        final f = (r['media_formats'] as Map?) ?? const {};
        final tiny = Uri.tryParse((f['tinygif']?['url'] as String?) ?? '');
        final full = Uri.tryParse((f['gif']?['url'] as String?) ?? '');
        if (tiny != null && full != null && _okHost(tiny) && _okHost(full)) out.add(GifHit(tiny, full));
      }
      return out;
    } catch (_) {
      return [];
    }
  }

  static Future<Uint8List?> preview(Hush h, GifHit g) => _fetch(g.tiny, h.socks, 700 * 1024);

  /// Download the full GIF into the library (so it can be sent and reused).
  static Future<File?> download(Hush h, GifHit g) async {
    final b = await _fetch(g.full, h.socks, maxBytes);
    return b == null ? null : save(h, b, 'gif');
  }
}

class GifHit {
  const GifHit(this.tiny, this.full);
  final Uri tiny, full;
}

/// The GIF tray: your library, plus search if you added a Tenor key.
Future<void> showGifTray(BuildContext context, Hush h) {
  return showHushSheet<void>(context, (ctx) => _GifTray(h: h));
}

class _GifTray extends StatefulWidget {
  const _GifTray({required this.h});
  final Hush h;
  @override
  State<_GifTray> createState() => _GifTrayState();
}

class _GifTrayState extends State<_GifTray> with SingleTickerProviderStateMixin {
  Hush get h => widget.h;
  late final TabController _tabs = TabController(length: 2, vsync: this);
  final _q = TextEditingController();
  List<File> _mine = [];
  List<GifHit> _hits = [];
  final Map<Uri, Future<Uint8List?>> _prev = {};
  bool _busy = false;
  String? _msg;

  @override
  void initState() {
    super.initState();
    _mine = GifStore.list(h);
  }

  @override
  void dispose() {
    _tabs.dispose();
    _q.dispose();
    super.dispose();
  }

  void _send(File f) {
    h.submit('/send ${f.path}');
    Navigator.pop(context);
  }

  Future<void> _add() async {
    final r = await Account.away(() => FilePicker.pickFiles(type: FileType.custom, allowedExtensions: GifStore.exts, allowMultiple: true));
    var skipped = 0;
    for (final f in r) {
      final path = f.path;
      if (path == null) continue;
      final b = await File(path).readAsBytes().catchError((_) => Uint8List(0));
      final saved = await GifStore.save(h, b, p.extension(path).replaceFirst('.', '').toLowerCase());
      if (saved == null) skipped++;
    }
    if (!mounted) return;
    setState(() {
      _mine = GifStore.list(h);
      _msg = skipped > 0 ? '$skipped file(s) skipped: GIFs must be pictures under 8 MB.' : null;
    });
  }

  Future<void> _find() async {
    final q = _q.text.trim();
    if (q.isEmpty) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    final r = await GifStore.search(h, q);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _hits = r;
      if (r.isEmpty) _msg = h.socks <= 0 ? 'Tor is not ready yet. Search only works through Tor.' : 'Nothing found, or Tenor could not be reached through Tor.';
    });
  }

  Future<void> _pick(GifHit g, {required bool sendIt}) async {
    setState(() => _busy = true);
    final f = await GifStore.download(h, g);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _mine = GifStore.list(h);
    });
    if (f == null) {
      setState(() => _msg = 'Could not download that GIF.');
    } else if (sendIt) {
      _send(f);
    } else {
      setState(() => _msg = 'Saved to your GIFs.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final height = MediaQuery.of(context).size.height * .62;
    return SizedBox(
      height: height,
      child: Column(children: [
        TabBar(controller: _tabs, tabs: const [Tab(text: 'My GIFs'), Tab(text: 'Search')]),
        if (_msg != null) Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 0), child: Text(_msg!, style: tt.bodySmall?.copyWith(color: cs.primary))),
        Expanded(
          child: TabBarView(controller: _tabs, children: [
            Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
                child: Row(children: [
                  FilledButton.tonalIcon(onPressed: _add, icon: const Icon(Icons.add_photo_alternate_outlined), label: const Text('Add GIFs')),
                  const Spacer(),
                  Text('${_mine.length} saved', style: tt.labelMedium?.copyWith(color: cs.onSurfaceVariant)),
                ]),
              ),
              Expanded(
                child: _mine.isEmpty
                    ? Center(child: Padding(padding: const EdgeInsets.all(28), child: Text('Add GIFs from your device, or save them from search. Tap one to send it. Hold to remove.', textAlign: TextAlign.center, style: tt.bodyMedium?.copyWith(color: cs.onSurfaceVariant))))
                    : GridView.builder(
                        padding: const EdgeInsets.all(10),
                        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 150, mainAxisSpacing: 8, crossAxisSpacing: 8),
                        itemCount: _mine.length,
                        itemBuilder: (_, i) => _tile(
                          Image.file(_mine[i], fit: BoxFit.cover, cacheWidth: 360, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined)),
                          onTap: () => _send(_mine[i]),
                          onHold: () async {
                            await GifStore.remove(_mine[i]);
                            if (mounted) setState(() => _mine = GifStore.list(h));
                          },
                        ),
                      ),
              ),
            ]),
            _searchTab(cs, tt),
          ]),
        ),
      ]),
    );
  }

  Widget _tile(Widget child, {required VoidCallback onTap, VoidCallback? onHold, VoidCallback? onStar}) => ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Material(
          color: Theme.of(context).colorScheme.surfaceContainerHigh,
          child: InkWell(onTap: onTap, onLongPress: onHold, child: Stack(fit: StackFit.expand, children: [
            child,
            if (onStar != null) Positioned(right: 2, top: 2, child: IconButton.filledTonal(visualDensity: VisualDensity.compact, iconSize: 18, tooltip: 'Save to my GIFs', onPressed: onStar, icon: const Icon(Icons.star_outline))),
          ])),
        ),
      );

  Widget _searchTab(ColorScheme cs, TextTheme tt) {
    if (GifStore.key.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.search_off, size: 42, color: cs.onSurfaceVariant),
          const SizedBox(height: 12),
          Text('GIF search uses Tenor. Hush reaches it through Tor, so Tenor does not see your address, but it does see what you search for. Add your own free Tenor API key to turn it on.', textAlign: TextAlign.center, style: tt.bodyMedium),
          const SizedBox(height: 14),
          FilledButton.tonal(onPressed: _askKey, child: const Text('Add a Tenor key')),
        ]),
      );
    }
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 4),
        child: TextField(
          controller: _q,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _find(),
          decoration: InputDecoration(hintText: 'Search GIFs (through Tor)', suffixIcon: IconButton(icon: const Icon(Icons.search), onPressed: _find)),
        ),
      ),
      if (_busy) const LinearProgressIndicator(),
      Expanded(
        child: GridView.builder(
          padding: const EdgeInsets.all(10),
          gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: 150, mainAxisSpacing: 8, crossAxisSpacing: 8),
          itemCount: _hits.length,
          itemBuilder: (_, i) {
            final g = _hits[i];
            return _tile(
              FutureBuilder<Uint8List?>(
                future: _prev.putIfAbsent(g.tiny, () => GifStore.preview(h, g)),
                builder: (_, s) => s.data == null ? const Center(child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))) : Image.memory(s.data!, fit: BoxFit.cover, gaplessPlayback: true, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined)),
              ),
              onTap: _busy ? () {} : () => _pick(g, sendIt: true),
              onStar: _busy ? null : () => _pick(g, sendIt: false),
            );
          },
        ),
      ),
      TextButton(onPressed: _askKey, child: const Text('Change Tenor key')),
    ]);
  }

  Future<void> _askKey() async {
    final ctl = TextEditingController(text: GifStore.key);
    final ok = await showHushDialog<bool>(
      context,
      (ctx) => AlertDialog(
        title: const Text('Tenor API key'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text('Get a free key from Google (Tenor API). It stays on this device. Leave empty to turn search off.'),
          const SizedBox(height: 12),
          TextField(controller: ctl, autocorrect: false, enableSuggestions: false, decoration: const InputDecoration(labelText: 'API key')),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save'))],
      ),
    );
    if (ok == true) {
      await GifStore.setKey(ctl.text);
      if (mounted) setState(() {});
    }
    ctl.dispose();
  }
}
