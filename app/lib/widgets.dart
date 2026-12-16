import 'dart:math';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import 'account.dart';
import 'skin.dart';
import 'theme.dart';
import 'dart:io' show File;

/// Soft coloured halo. Use as `boxShadow`.
List<BoxShadow> glow(Color c, {double blur = 28, double spread = 0, double a = .35}) {
  final k = Skin.glowK; // the "Glow" slider in Customize (0 = none)
  if (k <= 0) return const [];
  return [BoxShadow(color: c.withOpacity((a * k).clamp(0.0, 1.0)), blurRadius: blur * (.6 + .4 * k), spreadRadius: spread)];
}

/// Fade + slide in once, optionally after a delay (ms). Stagger a column of these for a calm entrance.
class Reveal extends StatefulWidget {
  const Reveal({super.key, required this.child, this.delay = 0, this.dy = 14});
  final Widget child;
  final int delay;
  final double dy;
  @override
  State<Reveal> createState() => _RevealState();
}

class _RevealState extends State<Reveal> with SingleTickerProviderStateMixin {
  late final int _total = 420 + widget.delay;
  late final AnimationController _c = AnimationController(vsync: this, duration: Duration(milliseconds: _total))..forward();
  late final Animation<double> _a = CurvedAnimation(parent: _c, curve: Interval(widget.delay / _total, 1, curve: Curves.easeOutCubic));

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Account.reduceMotion
      ? widget.child
      : FadeTransition(
        opacity: _a,
        child: AnimatedBuilder(
          animation: _a,
          builder: (_, ch) => Transform.translate(offset: Offset(0, (1 - _a.value) * widget.dy), child: ch),
          child: widget.child,
        ),
      );
}

/// Small dot that breathes. For "online".
class PulseDot extends StatefulWidget {
  const PulseDot({super.key, required this.color, this.size = 12, this.ring});
  final Color color;
  final double size;
  final Color? ring;
  @override
  State<PulseDot> createState() => _PulseDotState();
}

class _PulseDotState extends State<PulseDot> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (_, __) => Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.color,
            shape: BoxShape.circle,
            border: Border.all(color: widget.ring ?? Theme.of(context).colorScheme.surface, width: 2),
            boxShadow: glow(widget.color, blur: 4 + 8 * _c.value, a: .25 + .45 * _c.value),
          ),
        ),
      );
}

/// The Hush logo with a slow breathing glow.
class GlowLogo extends StatefulWidget {
  const GlowLogo({super.key, this.size = 96});
  final double size;
  @override
  State<GlowLogo> createState() => _GlowLogoState();
}

class _GlowLogoState extends State<GlowLogo> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 3200))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = BorderRadius.circular(widget.size * .29);
    return AnimatedBuilder(
      animation: CurvedAnimation(parent: _c, curve: Curves.easeInOut),
      builder: (_, child) => DecoratedBox(
        decoration: BoxDecoration(borderRadius: r, boxShadow: glow(cs.primary, blur: 22 + 26 * _c.value, spread: 1 + 3 * _c.value, a: .16 + .22 * _c.value)),
        child: child,
      ),
      child: ClipRRect(
        borderRadius: r,
        child: Skin.logoPath == null
            ? Image.asset('assets/logo.png', width: widget.size, height: widget.size)
            : Image.file(File(Skin.logoPath!), width: widget.size, height: widget.size, fit: BoxFit.cover, errorBuilder: (_, __, ___) => Image.asset('assets/logo.png', width: widget.size, height: widget.size)),
      ),
    );
  }
}

/// Faint gold light from the top of the screen. Put first in a Stack.
class HushBackdrop extends StatelessWidget {
  const HushBackdrop({super.key});
  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme.primary;
    return Positioned.fill(
      child: IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: RadialGradient(center: const Alignment(0, -1.15), radius: 1.0, colors: [c.withOpacity(.11), c.withOpacity(0)])),
        ),
      ),
    );
  }
}

/// One navigator for the whole app (the lock screen needs to reach it).
final navKey = GlobalKey<NavigatorState>();

// ------------------------------------------------------------------ glass

/// Tells widgets which surface style the current theme uses.
class GlassScope extends InheritedWidget {
  const GlassScope({super.key, required this.kind, required super.child});
  final GlassKind kind;

  static GlassKind of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<GlassScope>()?.kind ?? GlassKind.none;

  @override
  bool updateShouldNotify(GlassScope old) => old.kind != kind;
}

/// Blurs whatever is behind [child] when a glass theme is on. With a normal theme it returns [child] untouched.
class GlassBox extends StatelessWidget {
  const GlassBox({super.key, required this.child, this.radius = 22});
  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final kind = GlassScope.of(context);
    if (kind == GlassKind.none) return child;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final br = BorderRadius.circular(radius);
    final sigma = kind == GlassKind.liquid ? 26.0 : 16.0;
    return Stack(children: [
      ClipRRect(borderRadius: br, child: BackdropFilter(filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma), child: child)),
      Positioned.fill(
        child: IgnorePointer(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: br,
              border: radius == 0 ? null : Border.all(color: Colors.white.withOpacity(dark ? .16 : .65)),
              gradient: kind == GlassKind.liquid
                  ? LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [Colors.white.withOpacity(dark ? .16 : .5), Colors.white.withOpacity(0), Colors.white.withOpacity(dark ? .05 : .22)], stops: const [0, .5, 1])
                  : null,
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Background colours (gradient, then three glow colours) of a glass theme.
(List<Color>, List<Color>) glassPalette(HushTheme t) {
  final liquid = t.glass == GlassKind.liquid;
  final List<Color> base = t.dark
      ? (liquid ? const [Color(0xFF03101C), Color(0xFF0A2A40)] : const [Color(0xFF0E1726), Color(0xFF1B2A41)])
      : (liquid ? const [Color(0xFFEAF6FF), Color(0xFFD3E8FF)] : const [Color(0xFFE9EEF6), Color(0xFFD3DEEE)]);
  final List<Color> blobs = t.dark
      ? (liquid ? const [Color(0xFF1FB6E8), Color(0xFFB04DFF), Color(0xFF00E0B0)] : const [Color(0xFF5B8BD6), Color(0xFF7C6BD6), Color(0xFF4FA3B5)])
      : (liquid ? const [Color(0xFF7DC4FF), Color(0xFFFFB3E6), Color(0xFFA8FFE0)] : const [Color(0xFF9DB9E3), Color(0xFFC8B8E8), Color(0xFFA9D2DA)]);
  return (base, blobs);
}

/// Slow-moving colour behind the whole app for the glass themes.
class GlassBackground extends StatefulWidget {
  const GlassBackground({super.key, required this.theme});
  final HushTheme theme;
  @override
  State<GlassBackground> createState() => _GlassBackgroundState();
}

class _GlassBackgroundState extends State<GlassBackground> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 28))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.theme;
    final liquid = t.glass == GlassKind.liquid;
    final (base, blobs) = glassPalette(t);
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _c,
        builder: (_, __) {
          final a = _c.value * 2 * pi;
          Widget blob(Color c, Alignment al, double size) => Align(alignment: al, child: Container(width: size, height: size, decoration: BoxDecoration(shape: BoxShape.circle, gradient: RadialGradient(colors: [c.withOpacity(liquid ? .55 : .38), c.withOpacity(0)]))));
          return DecoratedBox(
            decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: base)),
            child: Stack(children: [
              blob(blobs[0], Alignment(-.8 + .35 * cos(a), -.7 + .3 * sin(a)), 520),
              blob(blobs[1], Alignment(.85 + .25 * sin(a * 1), .2 + .35 * cos(a)), 480),
              blob(blobs[2], Alignment(-.2 + .4 * cos(a + 2), .95 + .1 * sin(a)), 440),
            ]),
          );
        },
      ),
    );
  }
}


// ------------------------------------------------------------------ 0.6.5: smoother menus

/// Pages glide in: a soft fade, a short rise, and the page below sinks back a little.
class HushTransitions extends PageTransitionsBuilder {
  const HushTransitions();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation, Animation<double> secondary, Widget child) {
    if (Account.reduceMotion) return child;
    final enter = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    final back = secondary.drive(CurveTween(curve: Curves.easeOutCubic));
    return ScaleTransition(
      scale: back.drive(Tween(begin: 1.0, end: .965)),
      child: FadeTransition(
        opacity: back.drive(Tween(begin: 1.0, end: .55)),
        child: FadeTransition(
          opacity: enter,
          child: SlideTransition(
            position: enter.drive(Tween(begin: const Offset(0, .045), end: Offset.zero)),
            child: ScaleTransition(scale: enter.drive(Tween(begin: .985, end: 1.0)), child: child),
          ),
        ),
      ),
    );
  }
}

/// A bottom sheet with a handle that rises smoothly and keeps clear of the keyboard.
Future<T?> showHushSheet<T>(BuildContext context, WidgetBuilder builder) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 640),
    sheetAnimationStyle: Account.reduceMotion
        ? AnimationStyle.noAnimation
        : const AnimationStyle(duration: Duration(milliseconds: 420), reverseDuration: Duration(milliseconds: 260), curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic),
    builder: builder,
  );
}

/// A dialog that pops in with a gentle scale and fade.
Future<T?> showHushDialog<T>(BuildContext context, WidgetBuilder builder, {bool barrierDismissible = true}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: barrierDismissible,
    barrierLabel: 'Close',
    barrierColor: Colors.black54,
    transitionDuration: Account.reduceMotion ? Duration.zero : const Duration(milliseconds: 280),
    pageBuilder: (ctx, _, __) => builder(ctx),
    transitionBuilder: (ctx, a, _, child) {
      final c = a.drive(CurveTween(curve: Curves.easeOutBack));
      return FadeTransition(opacity: a.drive(CurveTween(curve: Curves.easeOut)), child: ScaleTransition(scale: c.drive(Tween(begin: .92, end: 1.0)), child: child));
    },
  );
}

/// A rounded settings card: gradient icon chip, title, short line. Used by the settings hub.
class HubCard extends StatelessWidget {
  const HubCard({super.key, required this.icon, required this.title, required this.subtitle, required this.onTap, this.accent, this.badge});
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;
  final Color? accent;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final c = accent ?? cs.primary;
    return GlassBox(
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c.withOpacity(.16), cs.surfaceContainer]),
          border: Border.all(color: c.withOpacity(.18)),
        ),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(22),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(children: [
                Container(
                  width: 46,
                  height: 46,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(15), gradient: LinearGradient(colors: [c.withOpacity(.9), c.withOpacity(.55)]), boxShadow: glow(c, blur: 14, a: .25)),
                  child: Icon(icon, color: ThemeData.estimateBrightnessForColor(c) == Brightness.dark ? Colors.white : Colors.black87),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(title, style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 2),
                    Text(subtitle, maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                  ]),
                ),
                if (badge != null) Padding(padding: const EdgeInsets.only(right: 6), child: Badge(label: Text(badge!))),
                Icon(Icons.chevron_right, color: cs.onSurfaceVariant),
              ]),
            ),
          ),
        ),
      ),
    );
  }
}
