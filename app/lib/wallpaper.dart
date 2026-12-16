import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'account.dart';
import 'widgets.dart';

/// A ready-made wallpaper: a soft gradient.
class WallPreset {
  const WallPreset(this.name, this.colors);
  final String name;
  final List<Color> colors;
}

const wallPresets = <WallPreset>[
  WallPreset('Dusk', [Color(0xFF1B1035), Color(0xFF3B1E54), Color(0xFF9B5DE5)]),
  WallPreset('Ember', [Color(0xFF1A0B0B), Color(0xFF6B1D1D), Color(0xFFFF8A3D)]),
  WallPreset('Lagoon', [Color(0xFF021B2B), Color(0xFF0A4D68), Color(0xFF29C7B8)]),
  WallPreset('Forest', [Color(0xFF07140D), Color(0xFF14452F), Color(0xFF7BC47F)]),
  WallPreset('Rose', [Color(0xFF200A18), Color(0xFF6D1F47), Color(0xFFFF7EB6)]),
  WallPreset('Gold', [Color(0xFF14100A), Color(0xFF4A3410), Color(0xFFFFB02E)]),
  WallPreset('Ice', [Color(0xFF0B1830), Color(0xFF2A5C9A), Color(0xFFBFE6FF)]),
  WallPreset('Graphite', [Color(0xFF0C0C0E), Color(0xFF26272C), Color(0xFF5A5C66)]),
  WallPreset('Peach', [Color(0xFFFFE5D0), Color(0xFFFFB5A7), Color(0xFFF08BB0)]),
  WallPreset('Sky', [Color(0xFFE3F2FF), Color(0xFF9CCBFF), Color(0xFF6C8BFF)]),
  WallPreset('Mint', [Color(0xFFE9FFF3), Color(0xFFA6F0C8), Color(0xFF4CC9A0)]),
  WallPreset('Lavender', [Color(0xFFF3ECFF), Color(0xFFCDB8FF), Color(0xFF9D7BFF)]),
];

/// What one wallpaper looks like: a preset or a picture, how dark and how blurred.
class WallSpec {
  const WallSpec({this.preset = -1, this.image, this.dim = .35, this.blur = 0});
  final int preset;
  final String? image;
  final double dim, blur;

  bool get active => image != null || (preset >= 0 && preset < wallPresets.length);

  WallSpec copy({int? preset, String? image, bool clearImage = false, double? dim, double? blur}) =>
      WallSpec(preset: preset ?? this.preset, image: clearImage ? null : (image ?? this.image), dim: dim ?? this.dim, blur: blur ?? this.blur);

  Map<String, Object?> toJson() => {'preset': preset, 'image': image, 'dim': dim, 'blur': blur};

  static WallSpec fromJson(dynamic j) {
    if (j is! Map) return const WallSpec();
    final img = j['image'];
    return WallSpec(
      preset: (j['preset'] as num?)?.toInt() ?? -1,
      image: img is String && img.isNotEmpty ? img : null,
      dim: ((j['dim'] as num?)?.toDouble() ?? .35).clamp(0.0, .85),
      blur: ((j['blur'] as num?)?.toDouble() ?? 0).clamp(0.0, 24.0),
    );
  }
}

/// Wallpapers are only a look on this device: they are never sent to anyone.
class Walls {
  /// Bumped on every change so screens redraw.
  static final rev = ValueNotifier<int>(0);
  static const maxBytes = 8 * 1024 * 1024;

  static String _k(String scope) => scope == 'app' ? 'wp_app' : (scope == 'chats' ? 'wp_chat' : 'wp_c_$scope');

  static WallSpec _get(String k) {
    try {
      final s = Account.prefs.getString(k);
      return s == null ? const WallSpec() : WallSpec.fromJson(jsonDecode(s));
    } catch (_) {
      return const WallSpec();
    }
  }

  /// scope: `app`, `chats` (every chat), or one chat's key.
  static WallSpec scope(String scope) => _get(_k(scope));
  static WallSpec app() => _get('wp_app');

  /// A chat's own wallpaper if it has one, else the one for all chats.
  static WallSpec chat(String key) {
    final own = _get('wp_c_$key');
    return own.active ? own : _get('wp_chat');
  }

  static Future<void> save(String scope, WallSpec s) async {
    final old = _get(_k(scope));
    await Account.prefs.setString(_k(scope), jsonEncode(s.toJson()));
    if (old.image != null && old.image != s.image) _forget(old.image!);
    rev.value++;
  }

  static Directory get _dir => Directory(p.join(Account.dir.path, 'wallpapers'));

  static void _forget(String path) {
    try {
      if (p.isWithin(_dir.path, path)) File(path).deleteSync();
    } catch (_) {}
  }

  /// Copies a picked picture into Hush's own folder. Returns the new path, or an error text starting with `!`.
  static Future<String> importImage(String path) async {
    final ext = p.extension(path).toLowerCase();
    if (!const ['.png', '.jpg', '.jpeg', '.webp', '.gif'].contains(ext)) return '!Pick a PNG, JPG, WebP or GIF picture.';
    final f = File(path);
    if (f.lengthSync() > maxBytes) return '!That picture is too big (max ${maxBytes ~/ (1024 * 1024)} MB).';
    await _dir.create(recursive: true);
    final name = 'w${Random.secure().nextInt(1 << 32).toRadixString(16)}$ext';
    final to = File(p.join(_dir.path, name));
    await f.copy(to.path);
    return to.path;
  }
}

/// Paints a wallpaper behind everything else.
class WallpaperLayer extends StatelessWidget {
  const WallpaperLayer(this.spec, {super.key, this.cacheWidth = 1440});
  final WallSpec spec;
  final int cacheWidth;

  @override
  Widget build(BuildContext context) {
    if (!spec.active) return const SizedBox.shrink();
    Widget bg;
    if (spec.image != null) {
      bg = Image.file(File(spec.image!), fit: BoxFit.cover, cacheWidth: cacheWidth, gaplessPlayback: true, errorBuilder: (_, __, ___) => const SizedBox.shrink());
    } else {
      bg = DecoratedBox(decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: wallPresets[spec.preset].colors)));
    }
    if (spec.blur > 0) bg = ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: spec.blur, sigmaY: spec.blur, tileMode: TileMode.clamp), child: bg);
    return IgnorePointer(
      child: RepaintBoundary(
        child: Stack(fit: StackFit.expand, children: [bg, ColoredBox(color: Colors.black.withOpacity(spec.dim))]),
      ),
    );
  }
}

/// Pick a wallpaper for the whole app, for every chat, or for one chat.
class WallpaperPage extends StatefulWidget {
  const WallpaperPage({super.key, required this.scope, required this.title});
  final String scope;
  final String title;
  @override
  State<WallpaperPage> createState() => _WallpaperPageState();
}

class _WallpaperPageState extends State<WallpaperPage> {
  late WallSpec _s = Walls.scope(widget.scope);

  Future<void> _set(WallSpec s) async {
    setState(() => _s = s);
    await Walls.save(widget.scope, s);
  }

  Future<void> _pick() async {
    final r = await Account.away(() => FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'gif']));
    if (r.isEmpty) return;
    final path = r.single.path;
    if (path == null) return;
    final got = await Walls.importImage(path);
    if (!mounted) return;
    if (got.startsWith('!')) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(got.substring(1))));
      return;
    }
    await _set(_s.copy(image: got, preset: -1));
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final chat = widget.scope != 'app' && widget.scope != 'chats';
    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 32), children: [
            Reveal(
              child: AspectRatio(
                aspectRatio: 16 / 10,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(22),
                  child: Stack(fit: StackFit.expand, children: [
                    ColoredBox(color: cs.surfaceContainerHigh),
                    WallpaperLayer(_s),
                    Align(
                      alignment: Alignment.bottomLeft,
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Container(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8), decoration: BoxDecoration(color: cs.primaryContainer, borderRadius: BorderRadius.circular(16)), child: Text('This is how it looks', style: TextStyle(color: cs.onPrimaryContainer))),
                      ),
                    ),
                  ]),
                ),
              ),
            ),
            const SizedBox(height: 18),
            Text('Presets', style: tt.titleSmall?.copyWith(color: cs.primary, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Wrap(spacing: 10, runSpacing: 10, children: [
              for (var i = 0; i < wallPresets.length; i++)
                GestureDetector(
                  onTap: () => _set(_s.copy(preset: i, clearImage: true)),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: wallPresets[i].colors),
                      border: Border.all(color: _s.image == null && _s.preset == i ? cs.primary : Colors.transparent, width: 2.5),
                      boxShadow: _s.image == null && _s.preset == i ? glow(cs.primary, blur: 14, a: .4) : null,
                    ),
                  ),
                ),
            ]),
            const SizedBox(height: 14),
            Wrap(spacing: 8, runSpacing: 8, children: [
              FilledButton.tonalIcon(onPressed: _pick, icon: const Icon(Icons.photo_outlined), label: const Text('Choose a picture')),
              if (_s.active) OutlinedButton.icon(onPressed: () => _set(const WallSpec()), icon: const Icon(Icons.close), label: Text(chat ? 'Use the default' : 'Remove')),
            ]),
            const SizedBox(height: 6),
            Text('Pictures stay on this device. GIFs move.', style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            if (_s.active) ...[
              const SizedBox(height: 18),
              Text('Darken', style: tt.titleSmall),
              Slider(value: _s.dim, min: 0, max: .85, onChanged: (v) => setState(() => _s = _s.copy(dim: v)), onChangeEnd: (v) => _set(_s.copy(dim: v))),
              Text('Blur', style: tt.titleSmall),
              Slider(value: _s.blur, min: 0, max: 24, onChanged: (v) => setState(() => _s = _s.copy(blur: v)), onChangeEnd: (v) => _set(_s.copy(blur: v))),
            ],
          ]),
        ),
      ),
    );
  }
}
