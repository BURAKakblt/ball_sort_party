import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import '../engine/ball_type.dart';

/// Draws glossy, shaded 2.5D sport balls procedurally (no image assets).
///
/// Pictures are cached per (type, radius) so the board can redraw cheaply
/// every frame.
abstract final class BallArt {
  static final Map<(BallType, int), (ui.Picture, ui.Picture)> _cache = {};

  /// Draws [type] centered at the canvas origin with radius [r].
  /// [rotation] spins the ball's pattern while lighting stays fixed.
  static void draw(Canvas canvas, BallType type, double r, {double rotation = 0}) {
    final key = (type, (r * 4).round());
    final (body, shade) = _cache.putIfAbsent(key, () {
      ui.Picture record(void Function(Canvas) paint) {
        final recorder = ui.PictureRecorder();
        paint(Canvas(recorder));
        return recorder.endRecording();
      }

      return (record((c) => _paintBody(c, type, r)), record((c) => _paintShade(c, type, r)));
    });
    if (type.isOval) {
      // An oval's lighting belongs to its silhouette: it turns as a whole.
      canvas.save();
      canvas.rotate(_ovalTilt + rotation);
      canvas.drawPicture(body);
      canvas.drawPicture(shade);
      canvas.restore();
      return;
    }
    if (rotation != 0) {
      canvas.save();
      canvas.rotate(rotation);
      canvas.drawPicture(body);
      canvas.restore();
    } else {
      canvas.drawPicture(body);
    }
    canvas.drawPicture(shade);
  }

  /// Soft contact shadow under a ball.
  static void drawShadow(Canvas canvas, double r, {double opacity = 0.35}) {
    canvas.drawOval(
      Rect.fromCenter(center: Offset(0, r * 0.92), width: r * 1.6, height: r * 0.42),
      Paint()
        ..color = const Color(0xFF000000).withValues(alpha: opacity)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.12),
    );
  }

  /// Base color and pattern (rotatable).
  /// Resting tilt of oval balls (radians), so they read as an oval.
  static const _ovalTilt = -0.55;

  /// Semi-axes of an oval ball, in radii. As large as the slot allows at
  /// the resting tilt: the tips stay inside the glass (half width and the
  /// rounded bottom are 1.24 r from the slot centre) and the height stays
  /// below r, so neighbours never overlap (see ball_painter_test).
  static const ovalRx = 1.15, ovalRy = 0.75;

  /// Resting tilt of oval balls (public for the fit test).
  static const ovalTilt = _ovalTilt;

  /// Outline of a ball.
  static Path _silhouette(BallType type, double r) => type.isOval
      ? (Path()..addOval(Rect.fromCenter(center: Offset.zero, width: r * ovalRx * 2, height: r * ovalRy * 2)))
      : (Path()..addOval(Rect.fromCircle(center: Offset.zero, radius: r)));

  /// Area to fill under the silhouette clip.
  static Rect _fillRect(BallType type, double r) =>
      Rect.fromCircle(center: Offset.zero, radius: type.isOval ? r * ovalRx : r);

  static void _paintBody(Canvas canvas, BallType type, double r) {
    final circle = _fillRect(type, r);
    final spec = _specs[type]!;

    canvas.save();
    canvas.clipPath(_silhouette(type, r));

    // Base body with an off-center light source.
    canvas.drawRect(
      circle,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(-r * 0.35, -r * 0.4),
          r * 1.45,
          [spec.light, spec.base, spec.dark],
          [0, 0.55, 1],
        ),
    );

    switch (type) {
      case BallType.basketball:
        _basketball(canvas, r);
      case BallType.football:
        _football(canvas, r);
      case BallType.baseball:
        _baseball(canvas, r);
      case BallType.tennis:
        _tennis(canvas, r);
      case BallType.volleyball:
        _volleyball(canvas, r);
      case BallType.bowling:
        _bowling(canvas, r);
      case BallType.golf:
        _golf(canvas, r);
      case BallType.billiards:
        _billiards(canvas, r);
      case BallType.americanFootball:
        _americanFootball(canvas, r);
    }
    canvas.restore();
  }

  /// Lighting: core shadow, rim light, highlights and outline (fixed).
  static void _paintShade(Canvas canvas, BallType type, double r) => _paintLighting(
    canvas,
    _specs[type]!,
    r,
    _silhouette(type, r),
    glossy: type == BallType.billiards || type == BallType.bowling,
    oval: type.isOval,
  );

  static void _paintLighting(
    Canvas canvas,
    _Spec spec,
    double r,
    Path silhouette, {
    bool glossy = false,
    bool oval = false,
  }) {
    final circle = oval ? silhouette.getBounds() : Rect.fromCircle(center: Offset.zero, radius: r);
    canvas.save();
    canvas.clipPath(silhouette);

    // Core shadow towards the bottom-right for volume.
    canvas.drawRect(
      circle,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(-r * 0.3, -r * 0.35),
          r * 1.55,
          [const Color(0x00000000), const Color(0x00000000), const Color(0x73000000)],
          [0, 0.55, 1],
        ),
    );
    // Rim light from the environment (an oval follows its own outline).
    final rimLight = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = r * 0.07
        ..shader = ui.Gradient.linear(
          Offset(0, r),
          Offset(0, -r),
          [const Color(0x55FFFFFF), const Color(0x00FFFFFF)],
          [0, 0.45],
        );
    if (oval) {
      canvas.drawPath(
        Path()..addOval(Rect.fromCenter(center: Offset.zero, width: r * (ovalRx * 2 - 0.06), height: r * (ovalRy * 2 - 0.06))),
        rimLight,
      );
    } else {
      canvas.drawCircle(Offset.zero, r * 0.97, rimLight);
    }
    canvas.restore();

    // Specular highlights (an oval keeps them inside its silhouette).
    if (oval) {
      canvas.save();
      canvas.clipPath(silhouette);
    }
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(-r * 0.32, -r * 0.45),
        width: r * 0.9,
        height: r * 0.55,
      ),
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(-r * 0.32, -r * 0.48),
          r * 0.48,
          [const Color(0xCCFFFFFF), const Color(0x00FFFFFF)],
        ),
    );
    canvas.drawCircle(
      Offset(-r * 0.42, -r * 0.5),
      r * 0.09,
      Paint()..color = const Color(0xE6FFFFFF),
    );
    if (glossy) {
      // Polished surfaces: a crisp window reflection and a bright rim
      // bounce on the shadow side, like lacquer or phenolic resin.
      canvas.save();
      canvas.clipPath(silhouette);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(-r * 0.3, -r * 0.52), width: r * 0.62, height: r * 0.22),
          Radius.circular(r * 0.11),
        ),
        Paint()..color = const Color(0xB3FFFFFF),
      );
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: r * 0.86),
        math.pi * 0.12,
        math.pi * 0.42,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round
          ..strokeWidth = r * 0.07
          ..color = const Color(0x55E6E0FF),
      );
      canvas.restore();
    }
    if (oval) canvas.restore();
    final edge = Paint()
      ..style = PaintingStyle.stroke
      // Crisp edge so light balls stand out against glass and background.
      ..strokeWidth = math.max(1.2, r * 0.055)
      ..color = spec.dark.withValues(alpha: 0.95);
    oval ? canvas.drawPath(silhouette, edge) : canvas.drawCircle(Offset.zero, r, edge);
  }

  static Paint _stroke(Color c, double w) => Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = w
    ..strokeCap = StrokeCap.round
    ..color = c;

  static void _basketball(Canvas canvas, double r) {
    final p = _stroke(const Color(0xFF3A1606), r * 0.075);
    canvas.drawPath(
      Path()
        ..moveTo(0, -r)
        ..quadraticBezierTo(r * 0.12, 0, 0, r),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(-r, r * 0.02)
        ..quadraticBezierTo(0, r * 0.14, r, r * 0.02),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(-r * 0.62, -r * 0.82)
        ..quadraticBezierTo(-r * 0.1, 0, -r * 0.62, r * 0.82),
      p,
    );
    canvas.drawPath(
      Path()
        ..moveTo(r * 0.62, -r * 0.82)
        ..quadraticBezierTo(r * 0.1, 0, r * 0.62, r * 0.82),
      p,
    );
  }

  static Path _polygon(Offset c, double radius, double rotation, int sides) {
    final path = Path();
    for (var i = 0; i < sides; i++) {
      final a = rotation + i * 2 * math.pi / sides;
      final pt = c + Offset(math.cos(a), math.sin(a)) * radius;
      i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    return path..close();
  }

  static void _football(Canvas canvas, double r) {
    const ink = Color(0xFF1D2235);
    final fill = Paint()..color = ink;
    final seam = _stroke(const Color(0xFF7A8098), r * 0.035);
    const up = -math.pi / 2;
    final center = Offset(r * 0.04, r * 0.06);
    final centerRadius = r * 0.33;
    canvas.drawPath(_polygon(center, centerRadius, up, 5), fill);
    for (var i = 0; i < 5; i++) {
      final a = up + i * 2 * math.pi / 5;
      final dir = Offset(math.cos(a), math.sin(a));
      final vertex = center + dir * centerRadius;
      final outer = center + dir * r * 0.98;
      canvas.drawLine(vertex, center + dir * r * 0.62, seam);
      canvas.drawPath(_polygon(outer, r * 0.32, a + math.pi, 5), fill);
      // Seams between neighbouring outer patches.
      final b = a + math.pi / 5;
      final mid = Offset(math.cos(b), math.sin(b));
      canvas.drawLine(center + mid * r * 0.5, center + mid * r * 1.1, seam);
    }
  }

  static void _stitchedSeam(Canvas canvas, double r, Path path, Color color, double width,
      {bool stitches = true}) {
    canvas.drawPath(path, _stroke(color, width));
    if (!stitches) return;
    final stitch = _stroke(color, width * 0.7);
    for (final metric in path.computeMetrics()) {
      for (var d = metric.length * 0.06; d < metric.length * 0.95; d += r * 0.16) {
        final t = metric.getTangentForOffset(d)!;
        final n = Offset(-t.vector.dy, t.vector.dx);
        final back = t.position - t.vector * r * 0.05;
        canvas.drawLine(back + n * r * 0.1, t.position, stitch);
        canvas.drawLine(back - n * r * 0.1, t.position, stitch);
      }
    }
  }

  static void _baseball(Canvas canvas, double r) {
    const red = Color(0xFFD7263D);
    final left = Path()
      ..moveTo(-r * 0.5, -r * 0.92)
      ..quadraticBezierTo(r * 0.05, 0, -r * 0.5, r * 0.92);
    final right = Path()
      ..moveTo(r * 0.5, -r * 0.92)
      ..quadraticBezierTo(-r * 0.05, 0, r * 0.5, r * 0.92);
    _stitchedSeam(canvas, r, left, red, r * 0.05);
    _stitchedSeam(canvas, r, right, red, r * 0.05);
  }

  static void _tennis(Canvas canvas, double r) {
    // Subtle felt texture.
    final rnd = math.Random(3);
    final felt = Paint()..color = const Color(0x22FFFFFF);
    for (var i = 0; i < 70; i++) {
      final a = rnd.nextDouble() * math.pi * 2;
      final d = math.sqrt(rnd.nextDouble()) * r;
      canvas.drawCircle(Offset(math.cos(a) * d, math.sin(a) * d), r * 0.03, felt);
    }
    final white = _stroke(const Color(0xFFF7FFE8), r * 0.11);
    canvas.drawPath(
      Path()
        ..moveTo(-r * 0.95, -r * 0.45)
        ..cubicTo(-r * 0.2, -r * 0.35, -r * 0.2, r * 0.35, -r * 0.95, r * 0.45),
      white,
    );
    canvas.drawPath(
      Path()
        ..moveTo(r * 0.95, -r * 0.45)
        ..cubicTo(r * 0.2, -r * 0.35, r * 0.2, r * 0.35, r * 0.95, r * 0.45),
      white,
    );
  }

  static void _volleyball(Canvas canvas, double r) {
    const colors = [Color(0xFF2F6BFF), Color(0xFFFFC83A), Color(0xFFF7F8FF)];
    final seam = _stroke(const Color(0xFF1B2D6B), r * 0.045);
    for (var k = 0; k < 3; k++) {
      final a = -math.pi / 2 + k * 2 * math.pi / 3;
      final b = a + 2 * math.pi / 3;
      Offset at(double ang, double d) => Offset(math.cos(ang), math.sin(ang)) * d;
      final panel = Path()
        ..moveTo(0, 0)
        ..quadraticBezierTo(at(a + 0.6, r * 0.55).dx, at(a + 0.6, r * 0.55).dy,
            at(a, r * 1.3).dx, at(a, r * 1.3).dy)
        ..lineTo(at((a + b) / 2, r * 1.6).dx, at((a + b) / 2, r * 1.6).dy)
        ..lineTo(at(b, r * 1.3).dx, at(b, r * 1.3).dy)
        ..quadraticBezierTo(at(b + 0.6, r * 0.55).dx, at(b + 0.6, r * 0.55).dy, 0, 0)
        ..close();
      canvas.drawPath(panel, Paint()..color = colors[k]);
      // Inner stripe lines that follow the panel curve.
      for (final s in [0.45, 0.75]) {
        canvas.drawPath(
          Path()
            ..moveTo(at(a + 0.25, r * s).dx, at(a + 0.25, r * s).dy)
            ..quadraticBezierTo(at(a + 0.9, r * (s + 0.25)).dx, at(a + 0.9, r * (s + 0.25)).dy,
                at(a + 0.2, r * 1.3).dx, at(a + 0.2, r * 1.3).dy),
          _stroke(const Color(0x661B2D6B), r * 0.035),
        );
      }
      canvas.drawPath(
        Path()
          ..moveTo(0, 0)
          ..quadraticBezierTo(at(a + 0.6, r * 0.55).dx, at(a + 0.6, r * 0.55).dy,
              at(a, r * 1.3).dx, at(a, r * 1.3).dy),
        seam,
      );
    }
  }

  static void _bowling(Canvas canvas, double r) {
    // Polished resin with soft marbled swirls.
    final rnd = math.Random(11);
    const veins = [Color(0x40D9B8FF), Color(0x2EFF8FD6), Color(0x33281050)];
    for (var i = 0; i < 6; i++) {
      final y0 = (rnd.nextDouble() * 2 - 1) * r;
      final y1 = (rnd.nextDouble() * 2 - 1) * r;
      canvas.drawPath(
        Path()
          ..moveTo(-r * 1.1, y0)
          ..cubicTo(-r * 0.3, y0 + (rnd.nextDouble() - 0.5) * r * 1.6, r * 0.3, y1 + (rnd.nextDouble() - 0.5) * r * 1.6, r * 1.1, y1),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = r * (0.06 + rnd.nextDouble() * 0.12)
          ..color = veins[i % veins.length]
          ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.05),
      );
    }
    // Two finger holes and a thumb hole, with depth.
    void hole(Offset at, double hr) {
      canvas.drawCircle(at, hr * 1.18, Paint()..color = const Color(0x40100326));
      canvas.drawCircle(
        at,
        hr,
        Paint()
          ..shader = ui.Gradient.radial(at + Offset(-hr * 0.35, -hr * 0.4), hr * 1.25, [
            const Color(0xFF020006),
            const Color(0xFF12052A),
            const Color(0xFF4A2590),
          ], [0, 0.55, 1]),
      );
      // The far inner wall catches the light; the near rim is bright.
      canvas.drawArc(
        Rect.fromCircle(center: at, radius: hr * 0.78),
        -0.1,
        math.pi * 0.62,
        false,
        _stroke(const Color(0x88B894FF), hr * 0.2),
      );
      canvas.drawArc(
        Rect.fromCircle(center: at, radius: hr * 1.06),
        math.pi * 1.05,
        math.pi * 0.5,
        false,
        _stroke(const Color(0x66FFFFFF), hr * 0.13),
      );
    }

    hole(Offset(-r * 0.22, -r * 0.36), r * 0.13);
    hole(Offset(r * 0.18, -r * 0.4), r * 0.13);
    hole(Offset(-r * 0.03, r * 0.1), r * 0.165);
  }

  static void _golf(Canvas canvas, double r) {
    // Dimples spread evenly over the sphere (Fibonacci lattice) and drawn
    // with perspective: round in the middle, thin ovals towards the edge.
    final n = r < 16 ? 90 : 190;
    const golden = 2.399963229728653; // π (3 − √5)
    final shadow = Paint()..color = const Color(0x3D4A5F80);
    final lit = Paint()..color = const Color(0x8CFFFFFF);
    final dimple = r * (n == 90 ? 0.12 : 0.085);
    for (var i = 0; i < n; i++) {
      final y = 1 - 2 * (i + 0.5) / n;
      final ring = math.sqrt(1 - y * y);
      final a = golden * i;
      final x = math.cos(a) * ring, z = math.sin(a) * ring;
      if (z < 0.12) continue; // back side
      canvas.save();
      canvas.translate(x * r, y * r);
      canvas.rotate(math.atan2(y, x));
      final squeeze = z.clamp(0.3, 1.0);
      final rect = Rect.fromCenter(center: Offset.zero, width: dimple * 2 * squeeze, height: dimple * 2);
      canvas.drawOval(rect, shadow);
      canvas.drawOval(rect.shift(Offset(dimple * 0.28 * squeeze, 0)).deflate(dimple * 0.3), lit);
      canvas.restore();
    }
  }

  static void _billiards(Canvas canvas, double r) {
    // White number disc facing the viewer with a readable 8.
    final c = Offset(r * 0.05, r * 0.03);
    canvas.drawCircle(c, r * 0.45, Paint()..color = const Color(0xFFFAFAFF));
    canvas.drawCircle(c, r * 0.45, _stroke(const Color(0x40000000), r * 0.025));
    final ink = _stroke(const Color(0xFF0C0C14), r * 0.085);
    canvas.drawOval(Rect.fromCenter(center: c + Offset(0, -r * 0.12), width: r * 0.24, height: r * 0.19), ink);
    canvas.drawOval(Rect.fromCenter(center: c + Offset(0, r * 0.11), width: r * 0.3, height: r * 0.24), ink);
  }

  static void _americanFootball(Canvas canvas, double r) {
    // Drawn in the oval's own frame: long axis horizontal (see _ovalTilt).
    final rx = r * ovalRx, ry = r * ovalRy;
    // Pebbled leather.
    final rnd = math.Random(5);
    final grain = Paint()..color = const Color(0x1F2A0F02);
    for (var i = 0; i < 90; i++) {
      canvas.drawCircle(
        Offset((rnd.nextDouble() * 2 - 1) * rx, (rnd.nextDouble() * 2 - 1) * ry),
        r * 0.022,
        grain,
      );
    }
    // Panel seams from tip to tip.
    final seam = _stroke(const Color(0x8C3A1806), r * 0.028);
    canvas.drawPath(Path()..moveTo(-rx, 0)..quadraticBezierTo(0, -ry * 0.62, rx, 0), seam);
    canvas.drawPath(Path()..moveTo(-rx, 0)..quadraticBezierTo(0, ry * 0.62, rx, 0), seam);
    // White stripes near both tips, curved with the surface.
    final stripe = _stroke(const Color(0xFFF6F1E8), r * 0.085)..strokeCap = StrokeCap.butt;
    for (final sx in [-0.64, 0.64]) {
      final x = rx * sx;
      final h = ry * math.sqrt(1 - sx * sx);
      canvas.drawPath(
        Path()
          ..moveTo(x, -h)
          ..quadraticBezierTo(x + (sx < 0 ? -1 : 1) * r * 0.1, 0, x, h),
        stripe,
      );
    }
    // Laces: a centre seam with cross stitches.
    final lace = _stroke(const Color(0xFFFFFFFF), r * 0.05);
    final y = -ry * 0.28;
    canvas.drawLine(Offset(-rx * 0.34, y), Offset(rx * 0.34, y), lace);
    for (var i = 0; i < 7; i++) {
      final x = -rx * 0.27 + i * rx * 0.09;
      canvas.drawLine(Offset(x, y - ry * 0.13), Offset(x, y + ry * 0.13), _stroke(const Color(0xFFFFFFFF), r * 0.038));
    }
  }

  // ------------------------------------------------------------------ mystery

  static final Map<int, ui.Picture> _mysteryCache = {};

  static const _mysterySpec = _Spec(Color(0xFF6A4BE0), Color(0xFF2B1D7E), Color(0xFF0C0830));

  /// A hidden ball: the same for every type, so nothing gives the real one
  /// away. Cached per radius like the sport balls.
  static void drawMystery(Canvas canvas, double r) {
    final key = (r * 4).round();
    final picture = _mysteryCache.putIfAbsent(key, () {
      final recorder = ui.PictureRecorder();
      _paintMystery(Canvas(recorder), r);
      return recorder.endRecording();
    });
    canvas.drawPicture(picture);
  }

  static void _paintMystery(Canvas canvas, double r) {
    final circle = Rect.fromCircle(center: Offset.zero, radius: r);
    final silhouette = Path()..addOval(circle);
    // Soft halo.
    canvas.drawCircle(
      Offset.zero,
      r * 1.08,
      Paint()
        ..color = const Color(0x557C5CFF)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.16),
    );
    canvas.save();
    canvas.clipPath(silhouette);
    canvas.drawRect(
      circle,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(-r * 0.35, -r * 0.4),
          r * 1.45,
          [_mysterySpec.light, _mysterySpec.base, _mysterySpec.dark],
          [0, 0.55, 1],
        ),
    );
    // Iridescent reflections: turquoise and violet sweeps.
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: r * 0.82),
      math.pi * 0.05,
      math.pi * 0.55,
      false,
      _stroke(const Color(0x992EE6D6), r * 0.12)..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.06),
    );
    canvas.drawArc(
      Rect.fromCircle(center: Offset.zero, radius: r * 0.7),
      math.pi * 1.1,
      math.pi * 0.45,
      false,
      _stroke(const Color(0x88C77DFF), r * 0.1)..maskFilter = MaskFilter.blur(BlurStyle.normal, r * 0.05),
    );
    // Tiny stars.
    final star = Paint()..color = const Color(0xD9FFFFFF);
    for (final (x, y, s) in [(0.52, -0.42, 0.09), (-0.58, 0.3, 0.07), (0.42, 0.55, 0.06)]) {
      canvas.drawPath(_sparkle(Offset(r * x, r * y), r * s), star);
    }
    canvas.restore();
    // Big golden question mark with a soft drop shadow.
    final q = _questionMark(r);
    canvas.save();
    canvas.translate(r * 0.03, r * 0.05);
    canvas.drawPath(q.hook, _stroke(const Color(0x66080420), r * 0.17));
    canvas.drawCircle(q.dot, r * 0.1, Paint()..color = const Color(0x66080420));
    canvas.restore();
    final gold = Paint()
      ..shader = ui.Gradient.linear(Offset(0, -r * 0.5), Offset(0, r * 0.5), [
        const Color(0xFFFFF4B8),
        const Color(0xFFFFC53D),
        const Color(0xFFF29A12),
      ], [0, 0.5, 1]);
    canvas.drawPath(q.hook, _stroke(const Color(0xFFFFC53D), r * 0.15)..shader = gold.shader);
    canvas.drawCircle(q.dot, r * 0.09, gold);
    _paintLighting(canvas, _mysterySpec, r, silhouette, glossy: true);
  }

  static ({Path hook, Offset dot}) _questionMark(double r) {
    final c = Offset(0, -r * 0.16);
    final hook = Path()
      ..addArc(Rect.fromCircle(center: c, radius: r * 0.24), math.pi * 1.05, math.pi * 1.3)
      ..quadraticBezierTo(0, c.dy + r * 0.24, 0, r * 0.16);
    return (hook: hook, dot: Offset(0, r * 0.38));
  }

  static Path _sparkle(Offset c, double s) => Path()
    ..moveTo(c.dx, c.dy - s)
    ..quadraticBezierTo(c.dx, c.dy, c.dx + s, c.dy)
    ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy + s)
    ..quadraticBezierTo(c.dx, c.dy, c.dx - s, c.dy)
    ..quadraticBezierTo(c.dx, c.dy, c.dx, c.dy - s)
    ..close();

  static const _specs = {
    BallType.basketball: _Spec(Color(0xFFFFB067), Color(0xFFF2711C), Color(0xFF9E3A06)),
    BallType.football: _Spec(Color(0xFFFFFFFF), Color(0xFFEDEFF6), Color(0xFF9DA3B8)),
    BallType.baseball: _Spec(Color(0xFFFFFEF8), Color(0xFFF4ECDD), Color(0xFFB3A48F)),
    BallType.tennis: _Spec(Color(0xFFF4FF8A), Color(0xFFCBEA2C), Color(0xFF6E9010)),
    BallType.volleyball: _Spec(Color(0xFFFFFFFF), Color(0xFFF0F2FF), Color(0xFF8E97C2)),
    BallType.bowling: _Spec(Color(0xFFB48CFF), Color(0xFF5B27AA), Color(0xFF1C0742)),
    BallType.golf: _Spec(Color(0xFFFFFFFF), Color(0xFFEFF3F9), Color(0xFF7F92B0)),
    BallType.billiards: _Spec(Color(0xFF6E6E86), Color(0xFF17171F), Color(0xFF020203)),
    BallType.americanFootball: _Spec(Color(0xFFD4935A), Color(0xFF8E4C1F), Color(0xFF44200A)),
  };
}

class _Spec {
  const _Spec(this.light, this.base, this.dark);
  final Color light;
  final Color base;
  final Color dark;
}

/// Flutter widget that renders a single ball (used in menus).
class BallView extends StatelessWidget {
  const BallView(this.type, {super.key, this.size = 48, this.shadow = true});

  final BallType type;
  final double size;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size * (shadow ? 1.12 : 1),
      child: CustomPaint(painter: _BallPainter(type, shadow)),
    );
  }
}

class _BallPainter extends CustomPainter {
  _BallPainter(this.type, this.shadow);

  final BallType type;
  final bool shadow;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    canvas.translate(r, r);
    if (shadow) {
      canvas.save();
      canvas.translate(0, r * 0.18);
      BallArt.drawShadow(canvas, r);
      canvas.restore();
    }
    BallArt.draw(canvas, type, r);
  }

  @override
  bool shouldRepaint(_BallPainter old) => old.type != type || old.shadow != shadow;
}
