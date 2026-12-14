import 'dart:math';

import 'package:flutter/material.dart';

import 'core.dart';
import 'profile.dart';

// ------------------------------------------------------------------ profile themes

/// A ready-made pair of profile colours. Index = what is sent to friends. Never reorder, only append.
class PTheme {
  const PTheme(this.name, this.a, this.b);
  final String name;
  final int a, b;
}

const pThemes = <PTheme>[
  PTheme('Custom', 0, 0),
  PTheme('Sunrise', 0xFFFFB02E, 0xFFFF5E62),
  PTheme('Ocean', 0xFF0EA5C6, 0xFF3B5BDB),
  PTheme('Aurora', 0xFF3FA564, 0xFF4FC3F7),
  PTheme('Rose', 0xFFE5486E, 0xFFB388FF),
  PTheme('Violet night', 0xFF8B5CF6, 0xFF312E81),
  PTheme('Ember', 0xFFFF7A59, 0xFFB71C1C),
  PTheme('Mint', 0xFFA5D6A7, 0xFF0EA5C6),
  PTheme('Graphite', 0xFFF1F1F1, 0xFF6B7280),
  PTheme('Candy', 0xFFFF77C8, 0xFF77E4FF),
  PTheme('Gold', 0xFFFFD54F, 0xFF8D6E00),
];

/// Card styles: how a profile card is drawn.
const pCards = ['Solid', 'Glass', 'Outline'];

extension ProfStyle on Prof {
  /// Main colour of this profile: preset, custom, or the app's own.
  Color mainColor(ColorScheme cs) {
    if (ptheme > 0 && ptheme < pThemes.length) return Color(pThemes[ptheme].a);
    return color == 0 ? cs.primary : Color(color);
  }

  /// Second colour, used for gradients and glows.
  Color sideColor(ColorScheme cs) {
    if (ptheme > 0 && ptheme < pThemes.length) return Color(pThemes[ptheme].b);
    if (c2 != 0) return Color(c2);
    final h = HSLColor.fromColor(mainColor(cs));
    return h.withHue((h.hue + 42) % 360).toColor();
  }

  bool get themed => ptheme > 0 || color != 0 || c2 != 0;
}

// ------------------------------------------------------------------ avatar decorations

/// Names of the built-in decorations. Index = what is sent to friends. Never reorder, only append.
const pDecos = [
  'None', 'Gold ring', 'Neon pulse', 'Rainbow', 'Halo', 'Crown', 'Cat ears', 'Sparkles', 'Orbit', 'Aurora', //
  'Fire', 'Frost', 'Hearts', 'Lightning', 'Radar', 'Ripples', 'Sakura', 'Twinkle', 'Devil horns', 'Bunny ears', //
  'Laurel', 'Glitch', 'Vortex', 'Bubbles', 'Snowfall', 'Fireflies', 'Eclipse', 'Diamond spin', 'Heartbeat', //
  'Galaxy', 'Electric', 'Petals', 'Pixel', 'Plasma', 'Scanner', 'Embers', 'Comet', 'Moon', 'Wings', 'Rainbow arc', 'Thorns', 'Neon heart', 'Gems', 'Rain', 'Confetti',
];

class _DecoPainter extends CustomPainter {
  _DecoPainter(this.id, this.t, this.a, this.b);
  final int id;
  final double t;
  final Color a, b;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = size.width / 3; // the avatar fills the middle third
    final ring = Paint()..style = PaintingStyle.stroke;
    Shader sweep(List<Color> cols, double rot) => SweepGradient(colors: cols, transform: GradientRotation(rot)).createShader(Rect.fromCircle(center: c, radius: r * 1.1));
    switch (id) {
      case 1: // gold ring
        ring
          ..strokeWidth = r * .14
          ..shader = sweep([a, b, a], 0);
        canvas.drawCircle(c, r * 1.08, ring);
      case 2: // neon pulse
        final k = .5 + .5 * sin(2 * pi * t);
        _glowCircle(canvas, c, r * 1.1, r * .1, a, .55 + .45 * k, r * (.12 + .18 * k));
        ring
          ..strokeWidth = r * .06
          ..color = Color.lerp(a, Colors.white, .6)!;
        canvas.drawCircle(c, r * 1.1, ring);
      case 3: // rainbow
        ring
          ..strokeWidth = r * .14
          ..shader = sweep(const [Color(0xFFFF5252), Color(0xFFFFEB3B), Color(0xFF69F0AE), Color(0xFF40C4FF), Color(0xFFB388FF), Color(0xFFFF5252)], 2 * pi * t);
        canvas.drawCircle(c, r * 1.08, ring);
      case 4: // halo
        final bob = sin(2 * pi * t) * r * .05;
        final rect = Rect.fromCenter(center: c + Offset(0, -r * 1.22 + bob), width: r * 1.25, height: r * .36);
        for (var i = 3; i >= 1; i--) {
          canvas.drawOval(rect, Paint()..style = PaintingStyle.stroke..strokeWidth = r * (.08 + .06 * i)..color = const Color(0xFFFFE082).withOpacity(.16));
        }
        canvas.drawOval(rect, Paint()..style = PaintingStyle.stroke..strokeWidth = r * .08..color = const Color(0xFFFFE082));
      case 5: // crown
        final y = c.dy - r * .95;
        final w = r * .9;
        final path = Path()
          ..moveTo(c.dx - w / 2, y)
          ..lineTo(c.dx - w / 2, y - r * .38)
          ..lineTo(c.dx - w / 4, y - r * .2)
          ..lineTo(c.dx, y - r * .46)
          ..lineTo(c.dx + w / 4, y - r * .2)
          ..lineTo(c.dx + w / 2, y - r * .38)
          ..lineTo(c.dx + w / 2, y)
          ..close();
        canvas.drawPath(path, Paint()..color = const Color(0xFFFFC107));
        canvas.drawPath(path, Paint()..style = PaintingStyle.stroke..strokeWidth = r * .05..color = const Color(0xFFB8860B));
        canvas.drawCircle(Offset(c.dx, y - r * .12), r * .06, Paint()..color = const Color(0xFFE53935));
      case 6: // cat ears
        for (final s in [-1.0, 1.0]) {
          final base = c + Offset(s * r * .62, -r * .78);
          final ear = Path()
            ..moveTo(base.dx - s * r * .42, base.dy + r * .1)
            ..lineTo(base.dx + s * r * .02, base.dy - r * .55)
            ..lineTo(base.dx + s * r * .3, base.dy + r * .25)
            ..close();
          canvas.drawPath(ear, Paint()..color = a);
          canvas.drawPath(ear, Paint()..style = PaintingStyle.stroke..strokeWidth = r * .05..color = b);
          final inner = Path()
            ..moveTo(base.dx - s * r * .2, base.dy + r * .12)
            ..lineTo(base.dx + s * r * .02, base.dy - r * .3)
            ..lineTo(base.dx + s * r * .18, base.dy + r * .2)
            ..close();
          canvas.drawPath(inner, Paint()..color = b.withOpacity(.7));
        }
      case 7: // sparkles
        for (var i = 0; i < 6; i++) {
          final ang = 2 * pi * i / 6 + .4;
          final k = .5 + .5 * sin(2 * pi * (t + i / 6));
          final p = c + Offset(cos(ang), sin(ang)) * r * 1.3;
          _star(canvas, p, r * (.08 + .16 * k), (i.isEven ? a : b).withOpacity(.4 + .6 * k));
        }
      case 8: // orbit
        ring
          ..strokeWidth = r * .03
          ..color = a.withOpacity(.35);
        canvas.drawCircle(c, r * 1.2, ring);
        for (var i = 0; i < 3; i++) {
          final ang = 2 * pi * (t + i / 3);
          final p = c + Offset(cos(ang), sin(ang)) * r * 1.2;
          canvas.drawCircle(p, r * .16, Paint()..color = (i == 0 ? b : a).withOpacity(.25));
          canvas.drawCircle(p, r * .11, Paint()..color = (i == 0 ? b : a));
          canvas.drawCircle(p, r * .07, Paint()..color = Colors.white);
        }
      case 9: // aurora
        final sh = sweep([a, b, a.withOpacity(.2), b, a], -2 * pi * t * .5);
        for (final w in [.3, .2, .1]) {
          ring
            ..strokeWidth = r * w
            ..shader = sh;
          canvas.saveLayer(Offset.zero & size, Paint()..color = Colors.white.withOpacity(w < .15 ? .9 : .35));
          canvas.drawCircle(c, r * 1.1, ring);
          canvas.restore();
        }
      default:
        _more(canvas, size, c, r);
    }
  }

  /// Steady pseudo-random number in 0..1 for slot [i] (so shapes do not jump between frames).
  static double _rnd(int i, [int salt = 0]) {
    final v = sin((i + 1) * 12.9898 + salt * 78.233) * 43758.5453;
    return v - v.floor();
  }

  Path _heart(Offset p, double s) => Path()
    ..moveTo(p.dx, p.dy + s * .9)
    ..cubicTo(p.dx - s * 1.6, p.dy - s * .2, p.dx - s * .7, p.dy - s * 1.3, p.dx, p.dy - s * .5)
    ..cubicTo(p.dx + s * .7, p.dy - s * 1.3, p.dx + s * 1.6, p.dy - s * .2, p.dx, p.dy + s * .9)
    ..close();

  void _more(Canvas canvas, Size size, Offset c, double r) {
    final stroke = Paint()..style = PaintingStyle.stroke;
    final tau = 2 * pi;
    switch (id) {
      case 10: // fire
        for (var i = 0; i < 28; i++) {
          final ang = tau * i / 28;
          final fl = .5 + .5 * sin(tau * (t * 2 + _rnd(i)));
          final len = r * (.14 + .3 * fl);
          final w = tau / 28 * .5;
          final p0 = c + Offset(cos(ang - w), sin(ang - w)) * r * 1.04;
          final p1 = c + Offset(cos(ang + w), sin(ang + w)) * r * 1.04;
          final tip = c + Offset(cos(ang + .05 * sin(tau * (t + i * .1))), sin(ang + .05 * sin(tau * (t + i * .1)))) * (r * 1.04 + len);
          final path = Path()
            ..moveTo(p0.dx, p0.dy)
            ..quadraticBezierTo((p0.dx + tip.dx) / 2, (p0.dy + tip.dy) / 2, tip.dx, tip.dy)
            ..quadraticBezierTo((p1.dx + tip.dx) / 2, (p1.dy + tip.dy) / 2, p1.dx, p1.dy)
            ..close();
          canvas.drawPath(path, Paint()..color = Color.lerp(const Color(0xFFFFD54F), const Color(0xFFFF5722), fl)!.withOpacity(.9));
        }
        stroke
          ..strokeWidth = r * .08
          ..color = const Color(0xFFFF8A3D);
        canvas.drawCircle(c, r * 1.05, stroke);
      case 11: // frost
        stroke
          ..strokeWidth = r * .08
          ..color = const Color(0xFFB3E5FC).withOpacity(.85);
        canvas.drawCircle(c, r * 1.07, stroke);
        for (var i = 0; i < 10; i++) {
          final ang = tau * i / 10 + tau * t * .1;
          final p = c + Offset(cos(ang), sin(ang)) * r * 1.2;
          final k = .6 + .4 * sin(tau * (t + i / 10));
          canvas.save();
          canvas.translate(p.dx, p.dy);
          canvas.rotate(ang + pi / 4);
          final s = r * (.1 + .08 * k) * (i.isEven ? 1.4 : 1);
          final d = Path()
            ..moveTo(0, -s * 1.5)
            ..lineTo(s, 0)
            ..lineTo(0, s * 1.5)
            ..lineTo(-s, 0)
            ..close();
          canvas.drawPath(d, Paint()..color = Color.lerp(const Color(0xFFE1F5FE), a, .25)!.withOpacity(.5 + .5 * k));
          canvas.restore();
        }
      case 12: // hearts
        for (var i = 0; i < 7; i++) {
          final ph = (t + i / 7) % 1.0;
          final x = c.dx + (_rnd(i) * 2 - 1) * r * 1.25;
          final y = c.dy + r * 1.15 - ph * r * 2.5;
          final sz = r * (.1 + .08 * _rnd(i, 1));
          canvas.drawPath(_heart(Offset(x + sin(tau * ph * 2) * r * .08, y), sz), Paint()..color = (i.isEven ? a : b).withOpacity(sin(pi * ph).clamp(0.0, 1.0) * .95));
        }
      case 13: // lightning
        final flash = pow(max(0.0, sin(tau * t * 2)), 6).toDouble();
        stroke
          ..strokeWidth = r * .06
          ..color = Color.lerp(a, Colors.white, .5)!.withOpacity(.55 + .45 * flash);
        canvas.drawCircle(c, r * 1.08, stroke);
        for (var i = 0; i < 4; i++) {
          final base = tau * i / 4 + .5 + (t * 2).floor() * 1.1;
          final path = Path();
          var p = c + Offset(cos(base), sin(base)) * r * 1.08;
          path.moveTo(p.dx, p.dy);
          for (var k = 1; k <= 4; k++) {
            final ang = base + (_rnd(i * 5 + k, (t * 2).floor()) - .5) * .5;
            p = c + Offset(cos(ang), sin(ang)) * (r * (1.08 + .12 * k));
            path.lineTo(p.dx, p.dy);
          }
          canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = r * .07
              ..strokeJoin = StrokeJoin.round
              ..color = Color.lerp(a, Colors.white, .7)!.withOpacity(flash),
          );
        }
      case 14: // radar
        stroke
          ..strokeWidth = r * .03
          ..color = a.withOpacity(.5);
        canvas.drawCircle(c, r * 1.1, stroke);
        canvas.drawCircle(c, r * 1.3, stroke);
        stroke
          ..strokeWidth = r * .24
          ..shader = SweepGradient(colors: [a.withOpacity(0), a.withOpacity(.75)], stops: const [.6, 1], transform: GradientRotation(tau * t)).createShader(Rect.fromCircle(center: c, radius: r * 1.2));
        canvas.drawCircle(c, r * 1.2, stroke);
      case 15: // ripples
        for (var i = 0; i < 3; i++) {
          final ph = (t + i / 3) % 1.0;
          stroke
            ..strokeWidth = r * .07
            ..color = (i.isEven ? a : b).withOpacity((1 - ph) * .8);
          canvas.drawCircle(c, r * (1.05 + .45 * ph), stroke);
        }
      case 16: // sakura
        for (var i = 0; i < 9; i++) {
          final ph = (t + _rnd(i)) % 1.0;
          final x = c.dx + (_rnd(i, 2) * 2 - 1) * r * 1.3 + sin(tau * ph * 2 + i) * r * .15;
          final y = c.dy - r * 1.3 + ph * r * 2.7;
          canvas.save();
          canvas.translate(x, y);
          canvas.rotate(tau * (ph + _rnd(i, 3)));
          canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: r * .22, height: r * .13), Paint()..color = const Color(0xFFFFB7C5).withOpacity(sin(pi * ph).clamp(0.0, 1.0)));
          canvas.restore();
        }
        stroke
          ..strokeWidth = r * .05
          ..color = const Color(0xFFFFB7C5).withOpacity(.7);
        canvas.drawCircle(c, r * 1.06, stroke);
      case 17: // twinkle
        for (var i = 0; i < 10; i++) {
          final ang = tau * i / 10 + .2;
          final k = .5 + .5 * sin(tau * (t * 2 + i * .37));
          final p = c + Offset(cos(ang), sin(ang)) * r * (1.22 + .06 * (i % 3));
          _star(canvas, p, r * (.06 + .17 * k), (i % 3 == 0 ? Colors.white : (i.isEven ? a : b)).withOpacity(.25 + .75 * k));
        }
      case 18: // devil horns
        final sway = sin(tau * t) * .04;
        for (final sd in [-1.0, 1.0]) {
          canvas.save();
          canvas.translate(c.dx + sd * r * .55, c.dy - r * .85);
          canvas.rotate(sd * (.25 + sway));
          final h = Path()
            ..moveTo(-sd * r * .14, 0)
            ..quadraticBezierTo(-sd * r * .12, -r * .45, sd * r * .2, -r * .62)
            ..quadraticBezierTo(sd * r * .05, -r * .3, sd * r * .16, 0)
            ..close();
          canvas.drawPath(h, Paint()..shader = LinearGradient(begin: Alignment.bottomCenter, end: Alignment.topCenter, colors: [const Color(0xFF7F0000), const Color(0xFFFF1744)]).createShader(Rect.fromLTWH(-r * .3, -r * .65, r * .6, r * .65)));
          canvas.restore();
        }
      case 19: // bunny ears
        for (final sd in [-1.0, 1.0]) {
          canvas.save();
          canvas.translate(c.dx + sd * r * .38, c.dy - r * .88);
          canvas.rotate(sd * (.18 + .05 * sin(tau * t + (sd > 0 ? 1 : 0))));
          canvas.drawOval(Rect.fromCenter(center: Offset(0, -r * .5), width: r * .38, height: r * 1.1), Paint()..color = a);
          canvas.drawOval(Rect.fromCenter(center: Offset(0, -r * .5), width: r * .2, height: r * .82), Paint()..color = const Color(0xFFFFC1D6));
          canvas.restore();
        }
      case 20: // laurel
        for (final sd in [-1.0, 1.0]) {
          for (var i = 0; i < 8; i++) {
            final ang = pi / 2 + sd * (.25 + i * .3);
            final p = c + Offset(cos(ang), sin(ang)) * r * 1.13;
            canvas.save();
            canvas.translate(p.dx, p.dy);
            canvas.rotate(ang + pi / 2 + sd * (.5 + .05 * sin(tau * t + i)));
            canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: r * .13, height: r * .34), Paint()..color = (i.isEven ? a : b));
            canvas.restore();
          }
        }
      case 21: // glitch
        final jump = sin(tau * t * 3) > .75;
        final dx = r * (jump ? .09 : .025);
        for (final e in [(const Color(0xFFFF1744), dx), (const Color(0xFF00E5FF), -dx)]) {
          stroke
            ..strokeWidth = r * .07
            ..color = e.$1.withOpacity(.75);
          canvas.drawCircle(c + Offset(e.$2, 0), r * 1.08, stroke);
        }
        stroke
          ..strokeWidth = r * .05
          ..color = Colors.white.withOpacity(.9);
        canvas.drawCircle(c, r * 1.08, stroke);
        if (jump) {
          final y = c.dy + (_rnd((t * 30).floor()) * 2 - 1) * r;
          canvas.drawRect(Rect.fromLTWH(c.dx - r * 1.3, y, r * 2.6, r * .06), Paint()..color = a.withOpacity(.8));
        }
      case 22: // vortex
        for (var arm = 0; arm < 3; arm++) {
          stroke
            ..strokeWidth = r * .12
            ..strokeCap = StrokeCap.round
            ..color = a.withOpacity(.85);
          canvas.drawArc(Rect.fromCircle(center: c, radius: r * 1.15), tau * t + arm * tau / 3, .9, false, stroke);
          stroke
            ..strokeWidth = r * .07
            ..color = b.withOpacity(.8);
          canvas.drawArc(Rect.fromCircle(center: c, radius: r * 1.3), -tau * t * 1.4 + arm * tau / 3, .6, false, stroke);
        }
      case 23: // bubbles
        for (var i = 0; i < 8; i++) {
          final ph = (t + _rnd(i)) % 1.0;
          final x = c.dx + (_rnd(i, 4) * 2 - 1) * r * 1.2 + sin(tau * ph * 2 + i) * r * .1;
          final y = c.dy + r * 1.3 - ph * r * 2.7;
          final rad = r * (.07 + .1 * _rnd(i, 5));
          final op = sin(pi * ph).clamp(0.0, 1.0);
          canvas.drawCircle(Offset(x, y), rad, Paint()..color = a.withOpacity(.12 * op));
          canvas.drawCircle(Offset(x, y), rad, Paint()..style = PaintingStyle.stroke..strokeWidth = r * .03..color = Colors.white.withOpacity(.7 * op));
          canvas.drawCircle(Offset(x - rad * .35, y - rad * .35), rad * .18, Paint()..color = Colors.white.withOpacity(.8 * op));
        }
      case 24: // snowfall
        for (var i = 0; i < 18; i++) {
          final ph = (t + _rnd(i)) % 1.0;
          final x = size.width * _rnd(i, 6) + sin(tau * ph * 2 + i) * r * .1;
          final y = size.height * ph;
          canvas.drawCircle(Offset(x, y), r * (.03 + .05 * _rnd(i, 7)), Paint()..color = Colors.white.withOpacity(.85));
        }
        stroke
          ..strokeWidth = r * .05
          ..color = const Color(0xFFE1F5FE).withOpacity(.6);
        canvas.drawCircle(c, r * 1.06, stroke);
      case 25: // fireflies
        for (var i = 0; i < 9; i++) {
          final ang = tau * (t * (.3 + .2 * _rnd(i)) + _rnd(i, 8));
          final rad = r * (1.15 + .22 * sin(tau * (t * 2 + _rnd(i, 9))));
          final p = c + Offset(cos(ang), sin(ang)) * rad;
          final k = .4 + .6 * (.5 + .5 * sin(tau * (t * 3 + _rnd(i, 10))));
          for (var g = 3; g >= 1; g--) {
            canvas.drawCircle(p, r * .05 * g * 1.6, Paint()..color = const Color(0xFFFFF176).withOpacity(.12 * k));
          }
          canvas.drawCircle(p, r * .05, Paint()..color = const Color(0xFFFFF59D).withOpacity(k));
        }
      case 26: // eclipse
        stroke
          ..strokeWidth = r * .16
          ..color = const Color(0xFF0B0B10);
        canvas.drawCircle(c, r * 1.1, stroke);
        final k = .6 + .4 * sin(tau * t);
        _glowCircle(canvas, c, r * 1.19, r * .04, Color.lerp(a, Colors.white, .7)!, k, r * .3);
      case 27: // diamond spin
        for (var i = 0; i < 2; i++) {
          canvas.save();
          canvas.translate(c.dx, c.dy);
          canvas.rotate(tau * t * (i == 0 ? 1 : -1) + i * pi / 4);
          stroke
            ..strokeWidth = r * .05
            ..color = (i == 0 ? a : b).withOpacity(.9);
          final s = r * 1.12;
          canvas.drawRect(Rect.fromLTRB(-s, -s, s, s), stroke);
          canvas.restore();
        }
      case 28: // heartbeat
        final beat = pow(max(0.0, sin(tau * t * 2)), 4).toDouble();
        stroke
          ..strokeWidth = r * (.08 + .05 * beat)
          ..color = Color.lerp(a, const Color(0xFFFF1744), .5)!;
        canvas.drawCircle(c, r * (1.07 + .07 * beat), stroke);
        _glowCircle(canvas, c, r * (1.07 + .07 * beat), r * .03, const Color(0xFFFF5252), beat * .8, r * .3);
      default:
        _extra(canvas, c, r);
    }
  }

  /// Decorations 29 and up.
  void _extra(Canvas canvas, Offset c, double r) {
    final tau = 2 * pi;
    final st = Paint()..style = PaintingStyle.stroke;
    Offset at(double ang, double rad) => c + Offset(cos(ang), sin(ang)) * rad;
    switch (id) {
      case 29: // galaxy
        st
          ..strokeWidth = r * .03
          ..color = a.withOpacity(.35);
        canvas.drawCircle(c, r * 1.1, st);
        for (var k = 0; k < 2; k++) {
          for (var i = 0; i < 14; i++) {
            final ang = tau * (i / 14 + t * (k == 0 ? 1 : -1) * .5);
            final tw = .5 + .5 * sin(tau * (t * 2 + _rnd(i, k)));
            canvas.drawCircle(at(ang, r * (1.1 + .12 * k)), r * (.02 + .035 * tw), Paint()..color = (k == 0 ? a : b).withOpacity(.4 + .6 * tw));
          }
        }
      case 30: // electric
        final path = Path();
        const n = 36;
        for (var i = 0; i <= n; i++) {
          final jig = (i.isEven ? 1 : -1) * r * .05 * (.4 + .6 * _rnd(i, (t * 8).floor()));
          final p = at(tau * i / n, r * 1.1 + jig);
          if (i == 0) {
            path.moveTo(p.dx, p.dy);
          } else {
            path.lineTo(p.dx, p.dy);
          }
        }
        path.close();
        st
          ..strokeWidth = r * .05
          ..color = Color.lerp(a, Colors.white, .6)!.withOpacity(.9);
        canvas.drawPath(path, st);
      case 31: // petals
        for (var i = 0; i < 8; i++) {
          final ang = tau * (i / 8 + t * .2);
          canvas.save();
          canvas.translate(at(ang, r * 1.14).dx, at(ang, r * 1.14).dy);
          canvas.rotate(ang);
          canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: r * .3, height: r * .16), Paint()..color = Color.lerp(a, b, i / 8)!.withOpacity(.85));
          canvas.restore();
        }
      case 32: // pixel
        for (var i = 0; i < 24; i++) {
          final on = (i + (t * 8).floor()) % 3 == 0;
          canvas.drawRect(Rect.fromCenter(center: at(tau * i / 24, r * 1.12), width: r * .11, height: r * .11), Paint()..color = (i.isEven ? a : b).withOpacity(on ? 1 : .35));
        }
      case 33: // plasma
        for (var k = 0; k < 3; k++) {
          st
            ..strokeWidth = r * .07
            ..shader = SweepGradient(colors: [a, b, Colors.transparent, a], transform: GradientRotation(tau * t * (k.isEven ? 1 : -1) + k)).createShader(Rect.fromCircle(center: c, radius: r * 1.2));
          canvas.drawCircle(c, r * (1.04 + .07 * k), st);
        }
        st.shader = null;
      case 34: // scanner
        st
          ..strokeWidth = r * .03
          ..color = a.withOpacity(.3);
        canvas.drawCircle(c, r * 1.1, st);
        for (var i = 0; i < 20; i++) {
          st
            ..strokeWidth = r * .09
            ..color = a.withOpacity((1 - i / 20) * .9);
          canvas.drawArc(Rect.fromCircle(center: c, radius: r * 1.1), tau * t - i * .09, .1, false, st);
        }
      case 35: // embers
        for (var i = 0; i < 22; i++) {
          final life = (t * 1.5 + _rnd(i)) % 1.0;
          final p = Offset(c.dx + (_rnd(i, 3) - .5) * r * 2.2, c.dy + r * 1.1 - life * r * 2.4);
          canvas.drawCircle(p, r * .05 * (1 - life) + r * .01, Paint()..color = Color.lerp(const Color(0xFFFFD54F), const Color(0xFFFF5722), life)!.withOpacity(1 - life));
        }
      case 36: // comet
        final head = tau * t;
        for (var i = 0; i < 14; i++) {
          canvas.drawCircle(at(head - i * .12, r * 1.1), r * (.075 - .004 * i), Paint()..color = Color.lerp(Colors.white, a, i / 14)!.withOpacity(1 - i / 14));
        }
      case 37: // moon and stars
        final mp = c + Offset(r * .95, -r * .95);
        final moon = Path.combine(PathOperation.difference, Path()..addOval(Rect.fromCircle(center: mp, radius: r * .3)), Path()..addOval(Rect.fromCircle(center: mp + Offset(r * .12, -r * .06), radius: r * .26)));
        canvas.drawPath(moon, Paint()..color = const Color(0xFFFFE082));
        for (var i = 0; i < 4; i++) {
          final tw = .5 + .5 * sin(tau * (t * 2 + i * .25));
          _star(canvas, c + Offset(r * (.7 + .35 * i / 3) * (i.isEven ? 1 : -1), -r * (1.15 - .12 * i)), r * (.05 + .06 * tw), Colors.white.withOpacity(.4 + .6 * tw));
        }
      case 38: // wings
        final flap = sin(tau * t * 1.5) * .15;
        st
          ..strokeCap = StrokeCap.round
          ..strokeWidth = r * .13
          ..color = Colors.white.withOpacity(.9);
        for (final side in [-1.0, 1.0]) {
          for (var j = 0; j < 4; j++) {
            final ang = -.55 + j * .28 + flap * (1 + j * .3);
            final base = c + Offset(side * r * .98, -r * .1);
            final len = r * (.75 - j * .08);
            canvas.drawLine(base, base + Offset(side * cos(ang) * len, sin(ang) * len), st);
          }
        }
      case 39: // rainbow arc
        const cols = [Color(0xFFFF5252), Color(0xFFFF9800), Color(0xFFFFEB3B), Color(0xFF66BB6A), Color(0xFF42A5F5), Color(0xFFAB47BC)];
        for (var i = 0; i < 6; i++) {
          st
            ..strokeWidth = r * .07
            ..color = cols[i].withOpacity(.75 + .25 * sin(tau * (t + i / 6)));
          canvas.drawArc(Rect.fromCircle(center: c, radius: r * (1.05 + .075 * i)), pi * 1.05, pi * .9, false, st);
        }
      case 40: // thorns
        final vine = Path();
        const tn = 40;
        for (var i = 0; i <= tn; i++) {
          final q = at(tau * i / tn, r * (i.isEven ? 1.06 : 1.19));
          if (i == 0) {
            vine.moveTo(q.dx, q.dy);
          } else {
            vine.lineTo(q.dx, q.dy);
          }
        }
        st
          ..strokeWidth = r * .04
          ..color = const Color(0xFF43A047);
        canvas.drawPath(vine, st);
        for (var i = 0; i < 4; i++) {
          final k = .7 + .3 * sin(tau * (t + i * .25));
          canvas.drawCircle(at(tau * i / 4 + .4, r * 1.12), r * .08 * k, Paint()..color = const Color(0xFFE53935));
        }
      case 41: // neon heart
        final pulse = .8 + .2 * sin(tau * t * 2);
        final heart = _heart(c + Offset(0, -r * 1.3), r * .26 * pulse);
        canvas.drawPath(heart, Paint()..color = const Color(0xFFFF4081).withOpacity(.25));
        canvas.drawPath(heart, Paint()..color = const Color(0xFFFF80AB));
        st
          ..strokeWidth = r * .04
          ..color = const Color(0xFFFF4081).withOpacity(.6);
        canvas.drawCircle(c, r * 1.07, st);
      case 42: // gems
        for (var i = 0; i < 6; i++) {
          final p = at(tau * (i / 6 + t * .15), r * 1.12);
          final s = r * .12;
          final g = Path()
            ..moveTo(p.dx, p.dy - s)
            ..lineTo(p.dx + s * .8, p.dy)
            ..lineTo(p.dx, p.dy + s)
            ..lineTo(p.dx - s * .8, p.dy)
            ..close();
          canvas.drawPath(g, Paint()..color = Color.lerp(a, b, i / 6)!);
          if ((t * 6 + i).floor() % 6 == 0) _star(canvas, p, s * 1.1, Colors.white);
        }
      case 43: // rain
        for (var i = 0; i < 18; i++) {
          final life = (t * 1.2 + _rnd(i, 5)) % 1.0;
          final x = c.dx + (_rnd(i, 6) - .5) * r * 2.4;
          final y = c.dy - r * 1.3 + life * r * 2.6;
          canvas.drawLine(Offset(x, y), Offset(x - r * .03, y + r * .18), Paint()..color = const Color(0xFF81D4FA).withOpacity(.8 * (1 - (life - .5).abs())) ..strokeWidth = r * .03 ..strokeCap = StrokeCap.round);
        }
      case 44: // confetti
        const pal = [Color(0xFFFF5252), Color(0xFFFFD54F), Color(0xFF4FC3F7), Color(0xFF66BB6A), Color(0xFFAB47BC)];
        for (var i = 0; i < 26; i++) {
          final ang = tau * (_rnd(i) + t * .3 * (i.isEven ? 1 : -1));
          final p = at(ang, r * (1.08 + .18 * _rnd(i, 2)));
          canvas.save();
          canvas.translate(p.dx, p.dy);
          canvas.rotate(tau * (t * 2 + _rnd(i, 4)));
          canvas.drawRect(Rect.fromCenter(center: Offset.zero, width: r * .07, height: r * .12), Paint()..color = (i % 6 == 5 ? a : pal[i % 5]));
          canvas.restore();
        }
    }
  }

  /// A soft glow made of a few wider, fainter rings (no blur filter, so it draws the same everywhere).
  void _glowCircle(Canvas canvas, Offset c, double rad, double w, Color col, double op, double spread) {
    for (var i = 4; i >= 1; i--) {
      canvas.drawCircle(c, rad, Paint()..style = PaintingStyle.stroke..strokeWidth = w + spread * i / 2..color = col.withOpacity(op * .14));
    }
    canvas.drawCircle(c, rad, Paint()..style = PaintingStyle.stroke..strokeWidth = w..color = col.withOpacity(op));
  }

  void _star(Canvas canvas, Offset p, double s, Color col) {
    final path = Path()
      ..moveTo(p.dx, p.dy - s)
      ..quadraticBezierTo(p.dx, p.dy, p.dx + s, p.dy)
      ..quadraticBezierTo(p.dx, p.dy, p.dx, p.dy + s)
      ..quadraticBezierTo(p.dx, p.dy, p.dx - s, p.dy)
      ..quadraticBezierTo(p.dx, p.dy, p.dx, p.dy - s)
      ..close();
    canvas.drawPath(path, Paint()..color = col);
  }

  @override
  bool shouldRepaint(_DecoPainter old) => old.t != t || old.id != id || old.a != a || old.b != b;
}

/// Draws a built-in decoration around [child] (an avatar of [size]).
class AvatarDeco extends StatefulWidget {
  const AvatarDeco({super.key, required this.size, required this.deco, required this.a, required this.b, required this.child});
  final double size;
  final int deco;
  final Color a, b;
  final Widget child;
  @override
  State<AvatarDeco> createState() => _AvatarDecoState();
}

class _AvatarDecoState extends State<AvatarDeco> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(seconds: 5));

  @override
  void initState() {
    super.initState();
    if (widget.deco > 0) _c.repeat();
  }

  @override
  void didUpdateWidget(AvatarDeco old) {
    super.didUpdateWidget(old);
    if (widget.deco > 0 && !_c.isAnimating) _c.repeat();
    if (widget.deco == 0 && _c.isAnimating) _c.stop();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.deco <= 0 || widget.deco >= pDecos.length) return widget.child;
    final s = widget.size, pad = s * .25, big = s * 1.5;
    return SizedBox.square(
      dimension: s,
      child: Stack(clipBehavior: Clip.none, children: [
        Positioned.fill(child: widget.child),
        if (widget.deco > 0)
          Positioned(
            left: -pad,
            top: -pad,
            width: big,
            height: big,
            child: IgnorePointer(
              child: RepaintBoundary(
                child: AnimatedBuilder(animation: _c, builder: (_, __) => CustomPaint(painter: _DecoPainter(widget.deco, _c.value, widget.a, widget.b))),
              ),
            ),
          ),
      ]),
    );
  }
}
