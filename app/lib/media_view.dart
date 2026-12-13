import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'core.dart';

String niceSize(int b) {
  if (b < 1024) return '$b B';
  if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(0)} KB';
  return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
}

/// A picture, clip or sound inside a chat bubble. It is already on this device, so it opens right away.
class ChatMedia extends StatelessWidget {
  const ChatMedia(this.file, {super.key, this.ink});
  final FileRef file;
  final Color? ink;

  @override
  Widget build(BuildContext context) {
    final gone = !File(file.path).existsSync();
    if (gone) return _Missing(file: file, ink: ink);
    switch (file.kind) {
      case 'image':
        return _Picture(file: file);
      case 'video':
        return _Clip(file: file);
      case 'audio':
        return _Sound(file: file, ink: ink);
    }
    return _Missing(file: file, ink: ink);
  }
}

class _Missing extends StatelessWidget {
  const _Missing({required this.file, this.ink});
  final FileRef file;
  final Color? ink;
  @override
  Widget build(BuildContext context) {
    final c = ink ?? Theme.of(context).colorScheme.onSurface;
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(Icons.insert_drive_file_outlined, color: c.withOpacity(.7)),
      const SizedBox(width: 8),
      Flexible(child: Text('${file.name} is no longer on this device', style: TextStyle(color: c.withOpacity(.8)))),
    ]);
  }
}

class _Picture extends StatelessWidget {
  const _Picture({required this.file});
  final FileRef file;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GestureDetector(
      onTap: () => Navigator.of(context).push(PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.black87,
        transitionDuration: const Duration(milliseconds: 220),
        pageBuilder: (_, __, ___) => PictureViewer(file: file),
        transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
      )),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(14),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320, maxHeight: 380, minWidth: 120, minHeight: 80),
          child: Image.file(
            File(file.path),
            fit: BoxFit.cover,
            cacheWidth: 900,
            gaplessPlayback: true,
            errorBuilder: (_, __, ___) => Container(width: 200, height: 120, color: cs.surfaceContainerHighest, alignment: Alignment.center, child: Icon(Icons.broken_image_outlined, color: cs.onSurfaceVariant)),
          ),
        ),
      ),
    );
  }
}

/// Full-screen picture with pinch to zoom.
class PictureViewer extends StatelessWidget {
  const PictureViewer({super.key, required this.file});
  final FileRef file;
  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.transparent,
        appBar: AppBar(backgroundColor: Colors.transparent, foregroundColor: Colors.white, title: Text(file.name, style: const TextStyle(fontSize: 14)), leading: IconButton(icon: const Icon(Icons.close), onPressed: () => Navigator.of(context).pop())),
        body: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => Navigator.of(context).pop(),
          child: Center(
            child: InteractiveViewer(
              maxScale: 6,
              child: Image.file(File(file.path), fit: BoxFit.contain, errorBuilder: (_, __, ___) => const Icon(Icons.broken_image_outlined, color: Colors.white54, size: 64)),
            ),
          ),
        ),
      );
}

/// A video that starts when you tap it. The player is only created then, so a long chat stays light.
class _Clip extends StatefulWidget {
  const _Clip({required this.file});
  final FileRef file;
  @override
  State<_Clip> createState() => _ClipState();
}

class _ClipState extends State<_Clip> {
  Player? _p;
  VideoController? _c;
  bool _failed = false;

  Future<void> _start() async {
    try {
      final pl = Player();
      _p = pl;
      _c = VideoController(pl);
      setState(() {});
      await pl.open(Media(Uri.file(widget.file.path).toString()));
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    _p?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = _c;
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360, minWidth: 220),
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: c != null
              ? Video(controller: c, fit: BoxFit.contain)
              : GestureDetector(
                  onTap: _failed ? null : _start,
                  child: Container(
                    color: Colors.black,
                    alignment: Alignment.center,
                    child: _failed
                        ? const Text('This video cannot be played here', style: TextStyle(color: Colors.white70))
                        : Column(mainAxisSize: MainAxisSize.min, children: [
                            Container(width: 56, height: 56, decoration: BoxDecoration(shape: BoxShape.circle, color: cs.primary, boxShadow: [BoxShadow(color: cs.primary.withOpacity(.5), blurRadius: 22)]), child: Icon(Icons.play_arrow_rounded, color: cs.onPrimary, size: 34)),
                            const SizedBox(height: 8),
                            Text('${widget.file.name} · ${niceSize(widget.file.size)}', style: const TextStyle(color: Colors.white70, fontSize: 12), maxLines: 1, overflow: TextOverflow.ellipsis),
                          ]),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Voice message or song: play, pause and seek.
class _Sound extends StatefulWidget {
  const _Sound({required this.file, this.ink});
  final FileRef file;
  final Color? ink;
  @override
  State<_Sound> createState() => _SoundState();
}

class _SoundState extends State<_Sound> {
  Player? _p;
  final _subs = <StreamSubscription<dynamic>>[];
  bool _playing = false, _failed = false;
  Duration _pos = Duration.zero, _len = Duration.zero;

  Future<void> _toggle() async {
    try {
      var pl = _p;
      if (pl == null) {
        pl = Player();
        _p = pl;
        _subs.addAll([
          pl.stream.playing.listen((v) => mounted ? setState(() => _playing = v) : null),
          pl.stream.position.listen((v) => mounted ? setState(() => _pos = v) : null),
          pl.stream.duration.listen((v) => mounted ? setState(() => _len = v) : null),
          pl.stream.completed.listen((v) {
            if (v && mounted) setState(() => _playing = false);
          }),
        ]);
        await pl.open(Media(Uri.file(widget.file.path).toString()));
        return;
      }
      await pl.playOrPause();
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _p?.dispose();
    super.dispose();
  }

  String _t(Duration d) => '${d.inMinutes}:${(d.inSeconds % 60).toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ink = widget.ink ?? cs.onSurface;
    final max = _len.inMilliseconds > 0 ? _len.inMilliseconds.toDouble() : 1.0;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 300, minWidth: 220),
      child: Row(children: [
        IconButton.filled(onPressed: _failed ? null : _toggle, icon: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded)),
        const SizedBox(width: 6),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(widget.file.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w600)),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(trackHeight: 3, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6), overlayShape: SliderComponentShape.noOverlay),
              child: Slider(value: _pos.inMilliseconds.toDouble().clamp(0.0, max), max: max, onChanged: _p == null ? null : (v) => _p!.seek(Duration(milliseconds: v.round()))),
            ),
            Text(_failed ? 'Cannot play this sound here' : '${_t(_pos)} / ${_len == Duration.zero ? niceSize(widget.file.size) : _t(_len)}', style: TextStyle(color: ink.withOpacity(.7), fontSize: 11)),
          ]),
        ),
      ]),
    );
  }
}
